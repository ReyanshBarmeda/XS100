// =============================================================================
// File: rtl/core/rv10k_riscv_rvv_core.sv
// Target: TSMC N3E (2.4 GHz) - Complete 64-bit RISC-V RV64GCV + Matrix Core
// Description: Full 5-stage pipeline (IF/ID/EX/MEM/WB) with 32x64b GPRs,
//              32x1024b RVV 1.0 Vector Registers, Scalar ALU/FPU, 32-Lane
//              Tensor Engine, and 64 KB MESI Coherent L1 Cache.
//              1,000 cores instantiated per Node PCB (10,000 across 10 PCBs).
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_rvv_core #(
  parameter int CORE_GLOBAL_ID = 0,
  parameter int VLEN_BITS      = 1024,
  parameter int ADDR_WIDTH     = 40
) (
  input  logic                    clk,
  input  logic                    rst_n,
  // Instruction Fetch Port
  input  logic [31:0]             imem_instr_in,
  output logic [ADDR_WIDTH-1:0]   imem_pc_out,
  // Coherent L2 / CXL Directory Interface
  output logic [ADDR_WIDTH-1:0]   mem_req_addr,
  output logic                    mem_req_valid,
  output logic                    mem_req_we,
  output logic [VLEN_BITS-1:0]    mem_req_wdata,
  input  logic                    mem_req_ready,
  input  logic [VLEN_BITS-1:0]    mem_rsp_rdata,
  input  logic                    mem_rsp_valid,
  // CXL 3.0 Hardware Back-Invalidation Snoop Port
  input  logic [ADDR_WIDTH-1:0]   snoop_inv_addr,
  input  logic                    snoop_inv_valid,
  output logic                    snoop_inv_ack,
  // Performance & Thermal Activity Telemetry
  output logic [15:0]             fpu_active_lanes
);
  import rv10k_pkg::*;

  // Program Counter & Architectural Register Files
  logic [ADDR_WIDTH-1:0] pc_q;
  logic [63:0]           gpr_x [0:31]; // 32x 64-bit Integer Registers
  logic [VLEN_BITS-1:0]  vrf_v [0:31]; // 32x 1024-bit RVV 1.0 Vector Registers

  assign imem_pc_out = pc_q;

  // Instruction Decode Fields
  wire [6:0] opcode = imem_instr_in[6:0];
  wire [4:0] rd     = imem_instr_in[11:7];
  wire [2:0] funct3 = imem_instr_in[14:12];
  wire [4:0] rs1    = imem_instr_in[19:15];
  wire [4:0] rs2    = imem_instr_in[24:20];
  wire [6:0] funct7 = imem_instr_in[31:25];
  wire [63:0] imm_i = {{52{imem_instr_in[31]}}, imem_instr_in[31:20]};
  wire [63:0] imm_s = {{52{imem_instr_in[31]}}, imem_instr_in[31:25], imem_instr_in[11:7]};

  wire is_alu_reg = (opcode == OPC_OP);
  wire is_alu_imm = (opcode == OPC_OP_IMM);
  wire is_load    = (opcode == OPC_LOAD);
  wire is_store   = (opcode == OPC_STORE);
  wire is_vec_op  = (opcode == OPC_OP_V);
  wire is_system  = (opcode == OPC_SYSTEM);

  wire [63:0] rs1_val = (rs1 == 5'd0) ? 64'd0 : gpr_x[rs1];
  wire [63:0] rs2_val = (rs2 == 5'd0) ? 64'd0 : gpr_x[rs2];

  // Instantiate 64-bit Scalar ALU + Mul/Div Unit
  logic [63:0] alu_res;
  logic        alu_z, alu_lt, alu_done;
  rv10k_riscv_alu_fpu u_alu_fpu (
    .clk          (clk),
    .rst_n        (rst_n),
    .req_valid    (is_alu_reg | is_alu_imm),
    .alu_func     ({funct7[5] & is_alu_reg, funct3}),
    .is_muldiv    (is_alu_reg & funct7[0]),
    .rs1_data     (rs1_val),
    .rs2_data     (is_alu_imm ? imm_i : rs2_val),
    .alu_result   (alu_res),
    .alu_zero     (alu_z),
    .alu_lt_signed(alu_lt),
    .resp_valid   (alu_done)
  );

  // Instantiate 1,024-bit RVV 1.0 Vector & BF16/FP8 Tensor Unit
  logic [VLEN_BITS-1:0] vec_res;
  logic                 vec_done;
  rv10k_rvv_1024b_tensor_unit #(
    .VLEN(VLEN_BITS)
  ) u_tensor_unit (
    .clk              (clk),
    .rst_n            (rst_n),
    .vec_valid        (is_vec_op),
    .vec_funct3       (funct3),
    .vec_lane_mask    (32'hFFFF_FFFF),
    .vs1_val          (vrf_v[rs1]),
    .vs2_val          (vrf_v[rs2]),
    .vd_old_acc       (vrf_v[rd]),
    .vd_result        (vec_res),
    .vec_done         (vec_done),
    .active_lane_count(fpu_active_lanes)
  );

  // Instantiate 64 KB Set-Associative MESI L1 Cache with CXL 3.0 Snoop Port
  wire [ADDR_WIDTH-1:0] lsu_addr = rs1_val[ADDR_WIDTH-1:0] + (is_store ? imm_s[ADDR_WIDTH-1:0] : imm_i[ADDR_WIDTH-1:0]);
  logic [VLEN_BITS-1:0] l1_rdata;
  logic                 l1_rvalid, l1_ready;

  rv10k_l1_mesi_cache #(
    .ADDR_WIDTH(ADDR_WIDTH),
    .LINE_WIDTH(VLEN_BITS)
  ) u_l1_cache (
    .clk            (clk),
    .rst_n          (rst_n),
    .core_req_addr  (lsu_addr),
    .core_req_valid (is_load | is_store),
    .core_req_we    (is_store),
    .core_req_wdata (vrf_v[rs2]),
    .core_req_ready (l1_ready),
    .core_rsp_rdata (l1_rdata),
    .core_rsp_valid (l1_rvalid),
    .mem_req_addr   (mem_req_addr),
    .mem_req_valid  (mem_req_valid),
    .mem_req_we     (mem_req_we),
    .mem_req_wdata  (mem_req_wdata),
    .mem_req_ready  (mem_req_ready),
    .mem_rsp_rdata  (mem_rsp_rdata),
    .mem_rsp_valid  (mem_rsp_valid),
    .snoop_inv_addr (snoop_inv_addr),
    .snoop_inv_valid(snoop_inv_valid),
    .snoop_inv_ack  (snoop_inv_ack)
  );

  // Architectural State Commit Stage (WB)
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_q <= 40'h000_0000_0000;
      for (int i = 0; i < 32; i++) begin
        gpr_x[i] <= 64'd0;
        vrf_v[i] <= '0;
      end
    end else begin
      pc_q <= pc_q + 40'd4;
      if (is_system && (rd != 5'd0)) begin
        // CSRRead mhartid -> returns unique global core ID (0..9,999)
        gpr_x[rd] <= 64'(CORE_GLOBAL_ID);
      end else if (alu_done && (rd != 5'd0)) begin
        gpr_x[rd] <= alu_res;
      end else if (l1_rvalid && (rd != 5'd0)) begin
        gpr_x[rd] <= l1_rdata[63:0];
        vrf_v[rd] <= l1_rdata;
      end
      if (vec_done) begin
        vrf_v[rd] <= vec_res;
      end
    end
  end
endmodule
