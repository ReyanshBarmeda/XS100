// =============================================================================
// File: rtl/core/rv10k_riscv_rvv_core.sv (and alias x10000_gpu_cu.sv)
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description:
//   Platform-neutral 32-Lane SIMT / RV64IMV Compute Unit with:
//     - Workgroup/Kernel execution control (`kernel_start`, `kernel_pc_init`, `kernel_done`)
//     - Instruction Fetch handshake (`imem_req_valid`, `imem_pc_out`, `imem_instr_in`)
//     - Hardware Thread/Workgroup ID (`CORE_GLOBAL_ID`) & 32-Lane SIMT Vector IDs (0..31)
//     - 32x 64-bit Scalar Registers (`gpr_x`) + 32x 1,024-bit Vector Registers (`vrf_v`)
//     - 32-bit SIMT Predication Mask Register (`v0_mask_q`) for branch divergence
//     - Complete RV64I branch set (`BEQ`, `BNE`, `BLT`, `BGE`, `BLTU`, `BGEU`)
//     - Synchronous Dual-Port SRAM inference for `vrf_v` (no async reset loop on 32-Kbit VRF)
//     - Multi-cycle FSM (`CU_IDLE` -> `CU_FETCH` -> `CU_EXECUTE` -> `CU_WAIT_WB` /
//       `CU_WAIT_MEM` / `CU_BARRIER` -> `CU_DONE`) with:
//         1. Repaired `SRAI` shift-immediate decoding (`alu_sub_sra` + 6-bit `shamt` mask).
//         2. Explicit `CU_WAIT_WB` writeback state + combinational writeback bypass/forwarding
//            muxes eliminating Read-After-Write (RAW) hazards across scalar/vector ops.
//         3. Explicit `is_known_opcode` illegal-instruction trap (`exception_flag <= 1'b1`).
//         4. XS100 compute-to-memory fault & bounded-timeout protection (`mem_rsp_err`,
//            `l1_rsp_err`, and `mem_wait_cnt_q` watchdog) preventing core hangs on
//            unmapped/faulting memory transactions, plus sub-line 64-bit/sub-dword scalar load indexing.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_rvv_core #(
  parameter int CORE_GLOBAL_ID = 0,
  parameter int VLEN_BITS      = 1024,
  parameter int ADDR_WIDTH     = 40
) (
  input  logic                    clk,
  input  logic                    rst_n,
  // Kernel Execution Control
  input  logic                    kernel_start,
  input  logic [ADDR_WIDTH-1:0]   kernel_pc_init,
  output logic                    kernel_done,
  output logic                    barrier_wait,
  input  logic                    barrier_release,
  output logic                    exception_flag,
  // Instruction Fetch Port
  output logic                    imem_req_valid,
  input  logic [31:0]             imem_instr_in,
  input  logic                    imem_instr_valid,
  output logic [ADDR_WIDTH-1:0]   imem_pc_out,
  // Coherent L2 / Directory Interface
  output logic [ADDR_WIDTH-1:0]   mem_req_addr,
  output logic                    mem_req_valid,
  output logic                    mem_req_we,
  output logic [VLEN_BITS-1:0]    mem_req_wdata,
  output logic [15:0]             mem_req_wstrb,
  input  logic                    mem_req_ready,
  input  logic [VLEN_BITS-1:0]    mem_rsp_rdata,
  input  logic                    mem_rsp_valid,
  input  logic                    mem_rsp_err = 1'b0,
  // Hardware Back-Invalidation Snoop Port
  input  logic [ADDR_WIDTH-1:0]   snoop_inv_addr,
  input  logic                    snoop_inv_valid,
  output logic                    snoop_inv_ack,
  // Performance & Activity Telemetry
  output logic [15:0]             fpu_active_lanes
);
  import rv10k_pkg::*;

  typedef enum logic [2:0] {
    CU_IDLE     = 3'd0,
    CU_FETCH    = 3'd1,
    CU_EXECUTE  = 3'd2,
    CU_WAIT_MEM = 3'd3,
    CU_BARRIER  = 3'd4,
    CU_DONE     = 3'd5,
    CU_WAIT_WB  = 3'd6
  } cu_state_e;

  cu_state_e             state_q;
  logic [ADDR_WIDTH-1:0] pc_q;
  logic [31:0]           ir_q;
  logic [63:0]           gpr_x [0:31]; // 32x 64-bit Scalar Registers
  (* ram_style = "block" *) logic [VLEN_BITS-1:0] vrf_v [0:31]; // 32x 1024-bit SIMT Vector Registers (SRAM macro)
  logic [31:0]           vrf_valid_q;  // 1-bit per-register initialization tracker for zero-reset SRAM semantics
  logic [31:0]           v0_mask_q;    // 32-lane SIMT predication mask
  logic [8:0]            mem_wait_cnt_q; // Bounded watchdog counter for CU_WAIT_MEM

  // Back-to-back issue: straight-line scalar-ALU / vector ops prefetch the next instruction while
  // they execute, so the core sustains 1 such instruction per cycle (results are forwarded).
  // Loads/stores/branches/MULDIV keep the FETCH -> EXECUTE -> wait path.
  logic fast_seq;
  assign imem_pc_out    = (state_q == CU_EXECUTE) ? (pc_q + 40'd4) : pc_q;
  assign imem_req_valid = (state_q == CU_FETCH) || (state_q == CU_EXECUTE && fast_seq);
  assign kernel_done    = (state_q == CU_DONE);
  assign barrier_wait   = (state_q == CU_BARRIER);

  // Decode latched instruction `ir_q`
  wire [6:0] opcode = ir_q[6:0];
  wire [4:0] rd     = ir_q[11:7];
  wire [2:0] funct3 = ir_q[14:12];
  wire [4:0] rs1    = ir_q[19:15];
  wire [4:0] rs2    = ir_q[24:20];
  wire [6:0] funct7 = ir_q[31:25];
  wire       vm_bit = ir_q[25]; // RVV mask enable (0 = masked by v0.t, 1 = unmasked)

  wire [63:0] imm_i = {{52{ir_q[31]}}, ir_q[31:20]};
  wire [63:0] imm_s = {{52{ir_q[31]}}, ir_q[31:25], ir_q[11:7]};
  wire [63:0] imm_b = {{51{ir_q[31]}}, ir_q[31], ir_q[7], ir_q[30:25], ir_q[11:8], 1'b0};
  wire [63:0] imm_j = {{43{ir_q[31]}}, ir_q[31], ir_q[19:12], ir_q[20], ir_q[30:21], 1'b0};
  wire [63:0] imm_u = {{32{ir_q[31]}}, ir_q[31:12], 12'd0};

  wire is_known_opcode = (opcode == OPC_LOAD)     || (opcode == OPC_STORE)  ||
                         (opcode == OPC_MISC_MEM) || (opcode == OPC_OP_IMM) ||
                         (opcode == OPC_OP)       || (opcode == OPC_AUIPC)  ||
                         (opcode == OPC_LUI)      || (opcode == OPC_BRANCH) ||
                         (opcode == OPC_JALR)     || (opcode == OPC_JAL)    ||
                         (opcode == OPC_OP_V)     || (opcode == OPC_SYSTEM);

  wire execute_fire = (state_q == CU_EXECUTE);
  wire is_alu_reg = execute_fire && (opcode == OPC_OP);
  wire is_alu_imm = execute_fire && (opcode == OPC_OP_IMM);
  wire is_lui     = execute_fire && (opcode == OPC_LUI);
  wire is_auipc   = execute_fire && (opcode == OPC_AUIPC);
  wire is_branch  = execute_fire && (opcode == OPC_BRANCH);
  wire is_jal     = execute_fire && (opcode == OPC_JAL);
  wire is_jalr    = execute_fire && (opcode == OPC_JALR);
  wire is_load    = execute_fire && (opcode == OPC_LOAD);
  wire is_store   = execute_fire && (opcode == OPC_STORE);
  wire is_vec_op  = execute_fire && (opcode == OPC_OP_V);
  wire is_fence   = execute_fire && (opcode == OPC_MISC_MEM);
  wire is_system  = execute_fire && (opcode == OPC_SYSTEM);

  assign fast_seq = (is_alu_reg & ~funct7[0]) | is_alu_imm | is_vec_op;

  // Forward declarations for writeback bypass muxes
  logic [63:0]          alu_res;
  logic [4:0]           alu_rd_out;
  logic                 alu_z, alu_lt, alu_done;
  logic [VLEN_BITS-1:0] vec_res;
  logic [4:0]           vec_rd_out;
  logic [31:0]          pred_mask_new;
  logic                 pred_mask_we;
  logic                 vec_done;

  // Combinational writeback bypass/forwarding muxes (prevents RAW hazard on back-to-back ops)
  wire [63:0] rs1_val = (rs1 == 5'd0) ? 64'd0 :
                        (alu_done && (alu_rd_out == rs1)) ? alu_res : gpr_x[rs1];
  wire [63:0] rs2_val = (rs2 == 5'd0) ? 64'd0 :
                        (alu_done && (alu_rd_out == rs2)) ? alu_res : gpr_x[rs2];

  wire [VLEN_BITS-1:0] vrf_rs1_raw   = vrf_valid_q[rs1] ? vrf_v[rs1] : '0;
  wire [VLEN_BITS-1:0] vrf_rs2_raw   = vrf_valid_q[rs2] ? vrf_v[rs2] : '0;
  wire [VLEN_BITS-1:0] vrf_rd_raw    = vrf_valid_q[rd]  ? vrf_v[rd]  : '0;

  wire [VLEN_BITS-1:0] vs1_forwarded = (vec_done && (vec_rd_out == rs1)) ? vec_res : vrf_rs1_raw;
  wire [VLEN_BITS-1:0] vs2_forwarded = (vec_done && (vec_rd_out == rs2)) ? vec_res : vrf_rs2_raw;
  wire [VLEN_BITS-1:0] vd_forwarded  = (vec_done && (vec_rd_out == rd))  ? vec_res : vrf_rd_raw;
  wire [31:0]          v0_mask_fwd   = pred_mask_we ? pred_mask_new : v0_mask_q;

  // Repaired RV64I shift-immediate decoding (SLLI / SRLI / SRAI)
  wire is_shift_imm = is_alu_imm && ((funct3 == 3'b001) || (funct3 == 3'b101));
  wire alu_sub_sra  = (is_alu_reg && funct7[5]) || (is_alu_imm && (funct3 == 3'b101) && funct7[5]);
  wire [63:0] alu_imm_operand = is_shift_imm ? {58'd0, ir_q[25:20]} : imm_i;

  // Instantiate 64-bit Scalar ALU + Mul/Div Unit
  rv10k_riscv_alu_fpu u_alu_fpu (
    .clk          (clk),
    .rst_n        (rst_n),
    .req_valid    (is_alu_reg | is_alu_imm),
    .rd_in        (rd),
    .alu_func     ({alu_sub_sra, funct3}),
    .is_muldiv    (is_alu_reg & funct7[0]),
    .rs1_data     (rs1_val),
    .rs2_data     (is_alu_imm ? alu_imm_operand : rs2_val),
    .alu_result   (alu_res),
    .rd_out       (alu_rd_out),
    .alu_zero     (alu_z),
    .alu_lt_signed(alu_lt),
    .resp_valid   (alu_done)
  );

  // Instantiate 32-Lane (1,024-bit) SIMT Vector & BF16/FP32 Tensor Unit
  rv10k_rvv_1024b_tensor_unit #(
    .VLEN(VLEN_BITS)
  ) u_tensor_unit (
    .clk              (clk),
    .rst_n            (rst_n),
    .vec_valid        (is_vec_op),
    .rd_in            (rd),
    .vec_funct3       (funct3),
    .vec_bf16         (ir_q[31]),
    .vec_masked       (~vm_bit),
    .vec_lane_mask    (v0_mask_fwd),
    .vs1_val          (vs1_forwarded),
    .vs2_val          (vs2_forwarded),
    .vd_old_acc       (vd_forwarded),
    .vd_result        (vec_res),
    .rd_out           (vec_rd_out),
    .pred_mask_out    (pred_mask_new),
    .pred_mask_we     (pred_mask_we),
    .vec_done         (vec_done),
    .active_lane_count(fpu_active_lanes)
  );

  // Instantiate 64 KB Direct-Mapped L1 Cache with Snoop & Error Propagation
  wire [ADDR_WIDTH-1:0] lsu_addr = rs1_val[ADDR_WIDTH-1:0] + (is_store ? imm_s[ADDR_WIDTH-1:0] : imm_i[ADDR_WIDTH-1:0]);
  // The write path only has 64-bit (doubleword) strobes. Only aligned SD (funct3=011) and the
  // vector store (funct3=110) can be performed exactly; SB/SH/SW and misaligned SD would overwrite
  // the whole doubleword with the full rs2 value, so they are trapped instead of corrupting memory.
  wire store_supported = !is_store || (funct3 == 3'b110) || ((funct3 == 3'b011) && (lsu_addr[2:0] == 3'd0));
  logic [VLEN_BITS-1:0] l1_rdata;
  logic [4:0]           l1_rd_out;
  logic                 l1_rvalid, l1_store_done, l1_ready, l1_rsp_err;
  wire                  mem_timeout_fault = (state_q == CU_WAIT_MEM) && !l1_rsp_err && !l1_rvalid && !l1_store_done && (mem_wait_cnt_q == 9'(XS100_MEM_TIMEOUT_CYCLES - 1));
  logic                 latched_load_is_vec;
  logic [3:0]           latched_load_word_idx;
  logic [2:0]           latched_load_funct3;
  logic [2:0]           latched_load_byte_ofs;

  rv10k_l1_mesi_cache #(
    .ADDR_WIDTH(ADDR_WIDTH),
    .LINE_WIDTH(VLEN_BITS)
  ) u_l1_cache (
    .clk            (clk),
    .rst_n          (rst_n),
    .core_req_addr  (lsu_addr),
    .core_req_valid ((is_load | is_store) & l1_ready & store_supported & (lsu_addr < 40'h0FA_0000_0000)),
    .core_req_we    (is_store),
    .core_req_rd    (rd),
    .core_req_wdata ((funct3 == 3'b110) ? vs2_forwarded : {16{rs2_val}}),
    .core_req_wstrb ((funct3 == 3'b110) ? 16'hFFFF : (16'h0001 << lsu_addr[6:3])),
    .core_req_abort (mem_timeout_fault),
    .core_req_ready (l1_ready),
    .core_rsp_rdata (l1_rdata),
    .core_rsp_rd    (l1_rd_out),
    .core_rsp_valid (l1_rvalid),
    .core_store_done(l1_store_done),
    .core_rsp_err   (l1_rsp_err),
    .mem_req_addr   (mem_req_addr),
    .mem_req_valid  (mem_req_valid),
    .mem_req_we     (mem_req_we),
    .mem_req_wdata  (mem_req_wdata),
    .mem_req_wstrb  (mem_req_wstrb),
    .mem_req_ready  (mem_req_ready),
    .mem_rsp_rdata  (mem_rsp_rdata),
    .mem_rsp_valid  (mem_rsp_valid),
    .mem_rsp_err    (mem_rsp_err),
    .snoop_inv_addr (snoop_inv_addr),
    .snoop_inv_valid(snoop_inv_valid),
    .snoop_inv_ack  (snoop_inv_ack)
  );

  // Extract 64-bit doubleword and sub-dword scalar load value (LB, LH, LW, LD, LBU, LHU)
  wire [63:0] load_dword = l1_rdata[latched_load_word_idx * 64 +: 64];
  wire [63:0] load_shifted = load_dword >> ({3'd0, latched_load_byte_ofs} * 6'd8);
  logic [63:0] scalar_load_ext;
  always_comb begin
    case (latched_load_funct3)
      3'b000: scalar_load_ext = {{56{load_shifted[7]}},  load_shifted[7:0]};  // LB
      3'b001: scalar_load_ext = {{48{load_shifted[15]}}, load_shifted[15:0]}; // LH
      3'b010: scalar_load_ext = {{32{load_shifted[31]}}, load_shifted[31:0]}; // LW
      3'b011: scalar_load_ext = load_dword;                                   // LD
      3'b100: scalar_load_ext = {56'd0, load_shifted[7:0]};                   // LBU
      3'b101: scalar_load_ext = {48'd0, load_shifted[15:0]};                  // LHU
      default: scalar_load_ext = load_dword;
    endcase
  end

  // Branch resolution (complete RV64I branch set: BEQ, BNE, BLT, BGE, BLTU, BGEU)
  logic branch_taken;
  always_comb begin
    branch_taken = 1'b0;
    if (is_branch) begin
      case (funct3)
        3'b000: branch_taken = (rs1_val == rs2_val);                   // BEQ
        3'b001: branch_taken = (rs1_val != rs2_val);                   // BNE
        3'b100: branch_taken = ($signed(rs1_val) < $signed(rs2_val));  // BLT
        3'b101: branch_taken = ($signed(rs1_val) >= $signed(rs2_val)); // BGE
        3'b110: branch_taken = (rs1_val < rs2_val);                    // BLTU
        3'b111: branch_taken = (rs1_val >= rs2_val);                   // BGEU
        default: branch_taken = 1'b0;
      endcase
    end
  end

  // Synchronous Vector Register File (VRF) SRAM write port (no async reset -> clean SRAM macro inference)
  always_ff @(posedge clk) begin
    if (vec_done) begin
      vrf_v[vec_rd_out] <= vec_res;
    end else if (state_q == CU_WAIT_MEM && l1_rvalid && latched_load_is_vec) begin
      vrf_v[l1_rd_out] <= l1_rdata;
    end
  end

  // Main SIMT Compute Unit Control & Writeback FSM
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q               <= CU_IDLE;
      pc_q                  <= 40'h000_0000_0000;
      ir_q                  <= 32'h0000_0013; // NOP
      vrf_valid_q           <= 32'd0;
      v0_mask_q             <= 32'hFFFF_FFFF;
      latched_load_is_vec   <= 1'b1;
      latched_load_word_idx <= 4'd0;
      latched_load_funct3   <= 3'b011;
      latched_load_byte_ofs <= 3'd0;
      mem_wait_cnt_q        <= 9'd0;
      exception_flag        <= 1'b0;
      for (int i = 0; i < 32; i++) begin
        gpr_x[i] <= 64'd0;
      end
    end else begin
      // Commit pipelined ALU & Vector results
      if (alu_done && (alu_rd_out != 5'd0)) begin
        gpr_x[alu_rd_out] <= alu_res;
      end
      if (vec_done) begin
        vrf_valid_q[vec_rd_out] <= 1'b1;
      end
      if (pred_mask_we) begin
        v0_mask_q <= pred_mask_new;
      end

      case (state_q)
        CU_IDLE: begin
          mem_wait_cnt_q <= 9'd0;
          if (kernel_start) begin
            pc_q           <= kernel_pc_init;
            exception_flag <= 1'b0;
            state_q        <= CU_FETCH;
          end
        end

        CU_FETCH: begin
          if (imem_instr_valid) begin
            ir_q    <= imem_instr_in;
            state_q <= CU_EXECUTE;
          end
        end

        CU_EXECUTE: begin
          if (!is_known_opcode) begin
            // Unrecognized / illegal opcode trap
            exception_flag <= 1'b1;
            state_q        <= CU_DONE;
          end else if (is_lui) begin
            if (rd != 5'd0) gpr_x[rd] <= imm_u;
            pc_q    <= pc_q + 40'd4;
            state_q <= CU_FETCH;
          end else if (is_auipc) begin
            if (rd != 5'd0) gpr_x[rd] <= {24'd0, pc_q} + imm_u;
            pc_q    <= pc_q + 40'd4;
            state_q <= CU_FETCH;
          end else if (is_jal) begin
            if (rd != 5'd0) gpr_x[rd] <= {24'd0, pc_q + 40'd4};
            pc_q    <= pc_q + imm_j[ADDR_WIDTH-1:0];
            state_q <= CU_FETCH;
          end else if (is_jalr) begin
            if (rd != 5'd0) gpr_x[rd] <= {24'd0, pc_q + 40'd4};
            pc_q    <= (rs1_val[ADDR_WIDTH-1:0] + imm_i[ADDR_WIDTH-1:0]) & ~40'd1;
            state_q <= CU_FETCH;
          end else if (is_branch) begin
            pc_q    <= branch_taken ? (pc_q + imm_b[ADDR_WIDTH-1:0]) : (pc_q + 40'd4);
            state_q <= CU_FETCH;
          end else if (is_load || is_store) begin
            if (!store_supported) begin
              // Unsupported store width/alignment (SB/SH/SW or misaligned SD) -> trap, no memory write
              exception_flag <= 1'b1;
              state_q        <= CU_DONE;
            end else if (lsu_addr >= 40'h0FA_0000_0000) begin
              // Out of 1,000 GiB global address range -> raise exception
              exception_flag <= 1'b1;
              state_q        <= CU_DONE;
            end else if (l1_ready) begin
              latched_load_is_vec   <= (funct3 == 3'b110);
              latched_load_word_idx <= lsu_addr[6:3];
              latched_load_funct3   <= funct3;
              latched_load_byte_ofs <= lsu_addr[2:0];
              mem_wait_cnt_q        <= 9'd0;
              state_q               <= CU_WAIT_MEM;
            end
          end else if (is_fence) begin
            // RISC-V FENCE instruction triggers workgroup barrier handshake
            state_q <= CU_BARRIER;
          end else if (is_system) begin
            if (funct3 == 3'b000) begin
              if (ir_q[20]) begin
                // EBREAK -> Kernel Execution Complete
                state_q <= CU_DONE;
              end else begin
                // ECALL / Workgroup Barrier Sync
                state_q <= CU_BARRIER;
              end
            end else begin
              // Zicsr read: only mhartid (CSR 0xF14) is implemented; every other CSR address reads 0
              if (rd != 5'd0) gpr_x[rd] <= (ir_q[31:20] == 12'hF14) ? 64'(CORE_GLOBAL_ID) : 64'd0;
              pc_q    <= pc_q + 40'd4;
              state_q <= CU_FETCH;
            end
          end else begin
            if (fast_seq) begin
              // Scalar ALU / Vector op: issue the next sequential instruction right away; the registered
              // alu_done/vec_done commits next cycle and is forwarded to the following instruction.
              pc_q <= pc_q + 40'd4;
              if (imem_instr_valid) ir_q <= imem_instr_in;
              else                  state_q <= CU_FETCH;
            end else begin
              // MULDIV (multi-cycle capable): wait in `CU_WAIT_WB` until `alu_done`
              state_q <= CU_WAIT_WB;
            end
          end
        end

        CU_WAIT_WB: begin
          if (alu_done || vec_done || pred_mask_we) begin
            pc_q    <= pc_q + 40'd4;
            state_q <= CU_FETCH;
          end
        end

        CU_WAIT_MEM: begin
          if (l1_rsp_err) begin
            // Downstream memory fault (OOB slice, ECC DED, or unroutable target)
            exception_flag <= 1'b1;
            state_q        <= CU_DONE;
          end else if (l1_rvalid) begin
            if (latched_load_is_vec) begin
              vrf_valid_q[l1_rd_out] <= 1'b1;
            end else if (l1_rd_out != 5'd0) begin
              gpr_x[l1_rd_out] <= scalar_load_ext;
            end
            pc_q    <= pc_q + 40'd4;
            state_q <= CU_FETCH;
          end else if (l1_store_done) begin
            pc_q    <= pc_q + 40'd4;
            state_q <= CU_FETCH;
          end else if (mem_wait_cnt_q == 9'(XS100_MEM_TIMEOUT_CYCLES - 1)) begin
            // Bounded memory watchdog expired -> abort transaction and assert exception_flag
            exception_flag <= 1'b1;
            state_q        <= CU_DONE;
          end else begin
            mem_wait_cnt_q <= mem_wait_cnt_q + 9'd1;
          end
        end

        CU_BARRIER: begin
          if (barrier_release) begin
            pc_q    <= pc_q + 40'd4;
            state_q <= CU_FETCH;
          end
        end

        CU_DONE: begin
          mem_wait_cnt_q <= 9'd0;
          if (kernel_start) begin
            pc_q           <= kernel_pc_init;
            exception_flag <= 1'b0;
            state_q        <= CU_FETCH;
          end
        end

        default: state_q <= CU_IDLE;
      endcase
    end
  end
endmodule
