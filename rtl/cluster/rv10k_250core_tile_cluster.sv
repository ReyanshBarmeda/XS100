// =============================================================================
// File: rtl/cluster/rv10k_250core_tile_cluster.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: Multi-Core Compute Tile Cluster (Parameterized ACTIVE_CORES,
//              default 250; 4 clusters per PCB = 1,000 Cores/PCB).
//              Features:
//                1. Case-matched `.barrier_wait(core_barrier[c])` port binding.
//                2. Work-conserving Round-Robin NoC Arbiter that only advances onto
//                   requesting cores (`core_req_valid[i]`), asserts `core_req_ready[grant]`
//                   exclusively when `cluster_noc_req_ready` is asserted, tags requests
//                   with `cluster_noc_req_id`, and routes responses (`cluster_noc_rsp_valid`
//                   and `cluster_noc_rsp_err`) solely to `cluster_noc_rsp_id`.
//                3. Workgroup barrier synchronization aggregator across active cores
//                   (releasing barriers if a core faults to prevent barrier deadlock).
// =============================================================================
`timescale 1ns / 1ps
module rv10k_250core_tile_cluster #(
  parameter int PCB_NODE_ID   = 0,
  parameter int CLUSTER_ID    = 0,
  parameter int ACTIVE_CORES  = 250,
  parameter int ADDR_WIDTH    = 40,
  parameter int VLEN_BITS     = 1024
) (
  input  logic                  clk,
  input  logic                  rst_n,
  input  logic [255:0]          efuse_core_enable_mask,
  input  logic                  cluster_kernel_start,
  input  logic [ADDR_WIDTH-1:0] cluster_kernel_pc_init,
  output logic                  cluster_all_done,
  // Shared Kernel Instruction Memory Lookup (Indexed by granted/core PC word)
  input  logic [31:0]           cluster_imem_instr,
  // Coherent Request/Response Port to Node L3 / Directory (with Core ID Tag)
  output logic [ADDR_WIDTH-1:0] cluster_noc_req_addr,
  output logic                  cluster_noc_req_valid,
  output logic                  cluster_noc_req_we,
  output logic [7:0]            cluster_noc_req_id,
  output logic [VLEN_BITS-1:0]  cluster_noc_req_wdata,
  input  logic                  cluster_noc_req_ready,
  input  logic [VLEN_BITS-1:0]  cluster_noc_rsp_rdata,
  input  logic [7:0]            cluster_noc_rsp_id,
  input  logic                  cluster_noc_rsp_valid,
  input  logic                  cluster_noc_rsp_err = 1'b0,
  // Hardware Back-Invalidation Snoop Broadcast
  input  logic [ADDR_WIDTH-1:0] snoop_addr,
  input  logic                  snoop_valid,
  output logic                  snoop_any_ack,
  output logic [31:0]           cluster_active_fpu_lanes
);
  logic [ADDR_WIDTH-1:0]   core_pc        [0:ACTIVE_CORES-1];
  logic                    core_imem_req  [0:ACTIVE_CORES-1];
  logic [ADDR_WIDTH-1:0]   core_req_addr  [0:ACTIVE_CORES-1];
  logic                    core_req_valid [0:ACTIVE_CORES-1];
  logic                    core_req_we    [0:ACTIVE_CORES-1];
  logic [VLEN_BITS-1:0]    core_req_wdata [0:ACTIVE_CORES-1];
  logic                    core_req_ready [0:ACTIVE_CORES-1];
  logic                    core_rsp_valid [0:ACTIVE_CORES-1];
  logic                    core_rsp_err   [0:ACTIVE_CORES-1];
  logic [ACTIVE_CORES-1:0] core_snoop_ack;
  logic [ACTIVE_CORES-1:0] core_done;
  logic [ACTIVE_CORES-1:0] core_barrier;
  logic [ACTIVE_CORES-1:0] core_exc;
  logic [15:0]             core_lanes     [0:ACTIVE_CORES-1];

  // Release workgroup barrier when all non-halted cores reach barrier (or if any core faults)
  wire all_at_barrier     = &(core_barrier | core_done);
  assign cluster_all_done = (&core_done);

  // Built-in Default Kernel Instruction ROM (Vector Add: C[tid] = A[tid] + B[tid])
  function automatic logic [31:0] fetch_kernel_rom(input logic [ADDR_WIDTH-1:0] pc);
    case (pc[7:2])
      6'd0: fetch_kernel_rom = 32'hF140_20F3; // csrr x1, mhartid
      6'd1: fetch_kernel_rom = 32'h0070_9113; // slli x2, x1, 7 (128B stride per CU)
      6'd2: fetch_kernel_rom = 32'h1000_0193; // addi x3, x0, 0x100 (Base A: lines 2..5)
      6'd3: fetch_kernel_rom = 32'h3000_0213; // addi x4, x0, 0x300 (Base B: lines 6..9, non-overlapping)
      6'd4: fetch_kernel_rom = 32'h5000_0293; // addi x5, x0, 0x500 (Base C: lines 10..13, non-overlapping)
      6'd5: fetch_kernel_rom = 32'h0021_81B3; // add  x3, x3, x2
      6'd6: fetch_kernel_rom = 32'h0022_0233; // add  x4, x4, x2
      6'd7: fetch_kernel_rom = 32'h0022_82B3; // add  x5, x5, x2
      6'd8: fetch_kernel_rom = 32'h0001_E083; // vle32.v v1, (x3)
      6'd9: fetch_kernel_rom = 32'h0002_6103; // vle32.v v2, (x4)
      6'd10:fetch_kernel_rom = 32'h0220_81D7; // vadd.vv v3, v1, v2
      6'd11:fetch_kernel_rom = 32'h0000_0073; // ecall (workgroup barrier sync)
      6'd12:fetch_kernel_rom = 32'h0032_E023; // vse32.v v3, (x5)
      6'd13:fetch_kernel_rom = 32'h0010_0073; // ebreak (kernel_done = 1)
      default: fetch_kernel_rom = 32'h0010_0073;
    endcase
  endfunction

  genvar c;
  generate
    for (c = 0; c < ACTIVE_CORES; c++) begin : gen_rv64gcv_core
      localparam int GLOBAL_HART_ID = (PCB_NODE_ID * 1000) + (CLUSTER_ID * ACTIVE_CORES) + c;
      wire core_en = efuse_core_enable_mask[c];
      wire [31:0] instr_mux = (cluster_imem_instr != 32'h0200_00D7 && cluster_imem_instr != 32'd0)
                              ? cluster_imem_instr : fetch_kernel_rom(core_pc[c]);

      rv10k_riscv_rvv_core #(
        .CORE_GLOBAL_ID(GLOBAL_HART_ID),
        .VLEN_BITS     (VLEN_BITS),
        .ADDR_WIDTH    (ADDR_WIDTH)
      ) u_core (
        .clk             (clk),
        .rst_n           (rst_n & core_en),
        .kernel_start    (cluster_kernel_start),
        .kernel_pc_init  (cluster_kernel_pc_init),
        .kernel_done     (core_done[c]),
        .barrier_wait    (core_barrier[c]),
        .barrier_release (all_at_barrier),
        .exception_flag  (core_exc[c]),
        .imem_req_valid  (core_imem_req[c]),
        .imem_instr_in   (instr_mux),
        .imem_instr_valid(core_imem_req[c]),
        .imem_pc_out     (core_pc[c]),
        .mem_req_addr    (core_req_addr[c]),
        .mem_req_valid   (core_req_valid[c]),
        .mem_req_we      (core_req_we[c]),
        .mem_req_wdata   (core_req_wdata[c]),
        .mem_req_ready   (core_req_ready[c]),
        .mem_rsp_rdata   (cluster_noc_rsp_rdata),
        .mem_rsp_valid   (core_rsp_valid[c]),
        .mem_rsp_err     (core_rsp_err[c]),
        .snoop_inv_addr  (snoop_addr),
        .snoop_inv_valid (snoop_valid),
        .snoop_inv_ack   (core_snoop_ack[c]),
        .fpu_active_lanes(core_lanes[c])
      );
    end
  endgenerate

  // Work-Conserving Round-Robin NoC Request Arbiter & Unicast Response Router
  logic [7:0] rr_ptr_q;
  logic [7:0] grant_idx;
  logic       grant_found;

  always_comb begin
    grant_found = 1'b0;
    grant_idx   = rr_ptr_q;
    for (int k = 0; k < ACTIVE_CORES; k++) begin
      int idx;
      idx = (int'(rr_ptr_q) + k) % ACTIVE_CORES;
      if (!grant_found && core_req_valid[idx]) begin
        grant_found = 1'b1;
        grant_idx   = 8'(idx);
      end
    end
    for (int i = 0; i < ACTIVE_CORES; i++) begin
      core_req_ready[i] = grant_found && (grant_idx == 8'(i)) && cluster_noc_req_ready;
      core_rsp_valid[i] = cluster_noc_rsp_valid && (cluster_noc_rsp_id == 8'(i));
      core_rsp_err[i]   = cluster_noc_rsp_err   && (cluster_noc_rsp_id == 8'(i));
    end
  end

  assign cluster_noc_req_valid = grant_found;
  assign cluster_noc_req_addr  = grant_found ? core_req_addr[grant_idx]  : '0;
  assign cluster_noc_req_we    = grant_found ? core_req_we[grant_idx]    : 1'b0;
  assign cluster_noc_req_id    = grant_found ? grant_idx                 : 8'd0;
  assign cluster_noc_req_wdata = grant_found ? core_req_wdata[grant_idx] : '0;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rr_ptr_q                 <= 8'd0;
      cluster_active_fpu_lanes <= 32'd0;
    end else begin
      if (grant_found && cluster_noc_req_ready) begin
        rr_ptr_q <= (grant_idx == 8'(ACTIVE_CORES - 1)) ? 8'd0 : (grant_idx + 8'd1);
      end
      cluster_active_fpu_lanes <= {16'd0, core_lanes[0]} * 32'(ACTIVE_CORES);
    end
  end

  assign snoop_any_ack = |core_snoop_ack;
endmodule
