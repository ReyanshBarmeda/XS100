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
//                4. Accurate per-core `core_lanes[i]` summation into `cluster_active_fpu_lanes`.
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
  output logic [15:0]           cluster_noc_req_wstrb,
  input  logic                  cluster_noc_req_ready,
  input  logic [VLEN_BITS-1:0]  cluster_noc_rsp_rdata,
  input  logic [7:0]            cluster_noc_rsp_id,
  input  logic                  cluster_noc_rsp_valid,
  input  logic                  cluster_noc_rsp_err = 1'b0,
  // Hardware Back-Invalidation Snoop Broadcast
  input  logic [ADDR_WIDTH-1:0] snoop_addr,
  input  logic                  snoop_valid,
  output logic                  snoop_any_ack,
  output logic [31:0]           cluster_active_fpu_lanes,
  output logic                  cluster_any_exception
);
  logic [ADDR_WIDTH-1:0]   core_pc        [0:ACTIVE_CORES-1];
  logic                    core_imem_req  [0:ACTIVE_CORES-1];
  logic [ADDR_WIDTH-1:0]   core_req_addr  [0:ACTIVE_CORES-1];
  logic                    core_req_valid [0:ACTIVE_CORES-1];
  logic                    core_req_we    [0:ACTIVE_CORES-1];
  logic [VLEN_BITS-1:0]    core_req_wdata [0:ACTIVE_CORES-1];
  logic [15:0]             core_req_wstrb [0:ACTIVE_CORES-1];
  // Packed vectors driven by continuous assigns (arrays written from always_comb with a variable
  // index do not re-evaluate reliably in iverilog, which left some response valids stuck at X).
  logic [ACTIVE_CORES-1:0] core_req_ready;
  logic [ACTIVE_CORES-1:0] core_rsp_valid;
  logic [ACTIVE_CORES-1:0] core_rsp_err;
  logic [ACTIVE_CORES-1:0] core_snoop_ack;
  wire                     store_stall;
  wire [ADDR_WIDTH-1:0]    snoop_bus_addr;
  wire [ACTIVE_CORES-1:0]  core_snoop_valid;
  logic [ACTIVE_CORES-1:0] core_done;
  logic [ACTIVE_CORES-1:0] core_barrier;
  logic [ACTIVE_CORES-1:0] core_exc;
  logic [15:0]             core_lanes     [0:ACTIVE_CORES-1];

  // Release workgroup barrier when all non-halted cores reach barrier (or if any core faults)
  // Cores disabled by efuse_core_enable_mask are held in reset and never reach a barrier or
  // CU_DONE, so they must not block barrier release or cluster_all_done.
  wire [ACTIVE_CORES-1:0] core_disabled = ~efuse_core_enable_mask[ACTIVE_CORES-1:0];
  wire all_at_barrier     = &(core_barrier | core_done | core_disabled);
  assign cluster_all_done = (&(core_done | core_disabled));

  // Built-in Kernel Instruction ROM:
  //   - PC 0x00 (words 0..13) : Kernel 0 — Default Multi-Core SIMT Vector Add + ECALL Barrier
  //   - PC 0x40 (words 16..22): Kernel 1 — Sub-line 64b Scalar LD (offsets 24 & 40), L1 Hit, ADD, SD, FENCE Barrier
  //   - PC 0x60 (words 24..35): Kernel 2 — Concurrent Cross-Board Remote (Even Cores -> Node 1) & Local (Odd Cores -> Node 0) Read/Write
  //   - PC 0xA0 (words 40..42): Kernel 3 — Uncached Vector Load from 0x700 (Line 14) for SEC/DED/Watchdog Fault Tests
  //   - PC 0xB0 (words 44..47): Kernel 4 — Out-of-Bounds Global Address (>= 1,000 GiB = 40'hFA_0000_0000) Trap Test
  function automatic logic [31:0] fetch_kernel_rom(input logic [ADDR_WIDTH-1:0] pc);
    case (pc[7:2])
      // Kernel 0 (0x00): Default Multi-Core SIMT Vector Add
      6'd0:  fetch_kernel_rom = 32'hF140_20F3; // csrr x1, mhartid
      6'd1:  fetch_kernel_rom = 32'h0070_9113; // slli x2, x1, 7 (128B stride per CU)
      6'd2:  fetch_kernel_rom = 32'h1000_0193; // addi x3, x0, 0x100 (Base A: lines 2..5)
      6'd3:  fetch_kernel_rom = 32'h3000_0213; // addi x4, x0, 0x300 (Base B: lines 6..9, non-overlapping)
      6'd4:  fetch_kernel_rom = 32'h5000_0293; // addi x5, x0, 0x500 (Base C: lines 10..13, non-overlapping)
      6'd5:  fetch_kernel_rom = 32'h0021_81B3; // add  x3, x3, x2
      6'd6:  fetch_kernel_rom = 32'h0022_0233; // add  x4, x4, x2
      6'd7:  fetch_kernel_rom = 32'h0022_82B3; // add  x5, x5, x2
      6'd8:  fetch_kernel_rom = 32'h0001_E083; // vle32.v v1, (x3)
      6'd9:  fetch_kernel_rom = 32'h0002_6103; // vle32.v v2, (x4)
      6'd10: fetch_kernel_rom = 32'h0220_81D7; // vadd.vv v3, v1, v2
      6'd11: fetch_kernel_rom = 32'h0000_0073; // ecall (workgroup barrier sync)
      6'd12: fetch_kernel_rom = 32'h0032_E023; // vse32.v v3, (x5)
      6'd13: fetch_kernel_rom = 32'h0010_0073; // ebreak (kernel_done = 1)
      // Kernel 1 (0x40): Sub-line 64b Scalar LD (dword 3 & dword 5), 1-Cycle L1 Hit, RAW ADD, Sub-line SD (dword 2) & FENCE
      6'd16: fetch_kernel_rom = 32'h6000_0193; // addi x3, x0, 0x600 (Line 12 base)
      6'd17: fetch_kernel_rom = 32'h0181_B303; // ld   x6, 24(x3) (addr 0x618 -> dword idx 3, cold miss + refill)
      6'd18: fetch_kernel_rom = 32'h0281_B383; // ld   x7, 40(x3) (addr 0x628 -> dword idx 5, 1-cycle L1 hit)
      6'd19: fetch_kernel_rom = 32'h0073_0433; // add  x8, x6, x7
      6'd20: fetch_kernel_rom = 32'h0081_B823; // sd   x8, 16(x3) (addr 0x610 -> dword idx 2 ONLY; preserves dwords 0..1, 3..15)
      6'd21: fetch_kernel_rom = 32'h0FF0_000F; // fence (workgroup & memory ordering barrier)
      6'd22: fetch_kernel_rom = 32'h0010_0073; // ebreak
      // Kernel 2 (0x60): Concurrent Remote Cross-Board (Even Cores -> Node 1) & Local (Odd Cores -> Node 0) Read/Write
      6'd24: fetch_kernel_rom = 32'hF140_20F3; // csrr x1, mhartid
      6'd25: fetch_kernel_rom = 32'h0010_F093; // andi x1, x1, 1 (0 for even cores, 1 for odd cores)
      6'd26: fetch_kernel_rom = 32'h0010_0113; // addi x2, x0, 1
      6'd27: fetch_kernel_rom = 32'h4011_0133; // sub  x2, x2, x1 (1 for even cores -> Node 1; 0 for odd cores -> Node 0)
      6'd28: fetch_kernel_rom = 32'h0190_0193; // addi x3, x0, 25 (0x19)
      6'd29: fetch_kernel_rom = 32'h0201_9193; // slli x3, x3, 32 (40'h19_0000_0000 = 100 GiB Node 1 base)
      6'd30: fetch_kernel_rom = 32'h0221_81B3; // mul  x3, x3, x2 (Even: 40'h19_0000_0000; Odd: 40'h00_0000_0000)
      6'd31: fetch_kernel_rom = 32'h2801_8213; // addi x4, x3, 0x280 (Line 5 on target node)
      6'd32: fetch_kernel_rom = 32'h0002_6203; // vle32.v v4, (x4) (Concurrent Remote + Local Read)
      6'd33: fetch_kernel_rom = 32'h3801_8293; // addi x5, x3, 0x380 (Line 7 on target node)
      6'd34: fetch_kernel_rom = 32'h0042_E023; // vse32.v v4, (x5) (Concurrent Remote + Local Store)
      6'd35: fetch_kernel_rom = 32'h0010_0073; // ebreak
      // Kernel 3 (0xA0): Uncached Load from 0x700 (Line 14) for SEC / DED / Watchdog Tests
      6'd40: fetch_kernel_rom = 32'h7000_0193; // addi x3, x0, 0x700 (Line 14)
      6'd41: fetch_kernel_rom = 32'h0001_E283; // vle32.v v5, (x3)
      6'd42: fetch_kernel_rom = 32'h0010_0073; // ebreak
      // Kernel 4 (0xB0): Out-of-Bounds Global Address (>= 1,000 GiB = 40'hFA_0000_0000) Trap Test
      6'd44: fetch_kernel_rom = 32'h0FA0_0193; // addi x3, x0, 250 (0xFA)
      6'd45: fetch_kernel_rom = 32'h0201_9193; // slli x3, x3, 32 (40'hFA_0000_0000 = 1,000 GiB boundary)
      6'd46: fetch_kernel_rom = 32'h0001_E303; // vle32.v v6, (x3) -> triggers OOB exception_flag
      6'd47: fetch_kernel_rom = 32'h0010_0073; // ebreak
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
        .mem_req_wstrb   (core_req_wstrb[c]),
        .mem_req_ready   (core_req_ready[c]),
        .mem_rsp_rdata   (cluster_noc_rsp_rdata),
        .mem_rsp_valid   (core_rsp_valid[c]),
        .mem_rsp_err     (core_rsp_err[c]),
        .snoop_inv_addr  (snoop_bus_addr),
        .snoop_inv_valid (core_snoop_valid[c]),
        .snoop_inv_ack   (core_snoop_ack[c]),
        .fpu_active_lanes(core_lanes[c])
      );
    end
  endgenerate

  // Work-Conserving Round-Robin NoC Request Arbiter, Unicast Response Router & Active Lane Adder
  logic [7:0]  rr_ptr_q;
  logic [7:0]  grant_idx;
  logic        grant_found;
  logic [31:0] total_lanes_comb;

  always_comb begin
    grant_found      = 1'b0;
    grant_idx        = rr_ptr_q;
    total_lanes_comb = 32'd0;
    for (int k = 0; k < ACTIVE_CORES; k++) begin
      int idx;
      idx = (int'(rr_ptr_q) + k) % ACTIVE_CORES;
      if (!grant_found && core_req_valid[idx]) begin
        grant_found = 1'b1;
        grant_idx   = 8'(idx);
      end
    end
    for (int i = 0; i < ACTIVE_CORES; i++) begin
      total_lanes_comb  = total_lanes_comb + {16'd0, core_lanes[i]};
    end
  end

  // One-hot decodes (shift + bit-select); see the matching note in rv10k_riscv_1k_node_soc.sv.
  wire [ACTIVE_CORES-1:0] rsp_core_onehot   = {{(ACTIVE_CORES-1){1'b0}}, 1'b1} << cluster_noc_rsp_id;
  wire [ACTIVE_CORES-1:0] grant_core_onehot = {{(ACTIVE_CORES-1){1'b0}}, 1'b1} << grant_idx;

  genvar gi;
  generate
    for (gi = 0; gi < ACTIVE_CORES; gi++) begin : gen_core_rsp_demux
      assign core_req_ready[gi] = grant_ok && grant_core_onehot[gi] && cluster_noc_req_ready;
      assign core_rsp_valid[gi] = cluster_noc_rsp_valid && rsp_core_onehot[gi];
      assign core_rsp_err[gi]   = cluster_noc_rsp_err   && rsp_core_onehot[gi];
    end
  endgenerate

  // Peer-L1 invalidation on stores (write-through L1s): see rv10k_peer_store_snoop.
  wire store_req   = grant_found && core_req_we[grant_idx];
  rv10k_peer_store_snoop #(.N(ACTIVE_CORES), .ADDR_WIDTH(ADDR_WIDTH)) u_peer_snoop (
    .ext_snoop_addr  (snoop_addr),
    .ext_snoop_valid (snoop_valid),
    .store_fire      (store_req && cluster_noc_req_ready),
    .store_src_onehot(grant_core_onehot),
    .store_addr      (core_req_addr[grant_idx]),
    .store_stall     (store_stall),
    .snoop_bus_addr  (snoop_bus_addr),
    .core_snoop_valid(core_snoop_valid)
  );
  wire grant_ok = grant_found && !(store_req && store_stall);

  assign cluster_noc_req_valid = grant_ok;
  assign cluster_noc_req_addr  = grant_found ? core_req_addr[grant_idx]  : '0;
  assign cluster_noc_req_we    = grant_found ? core_req_we[grant_idx]    : 1'b0;
  assign cluster_noc_req_id    = grant_found ? grant_idx                 : 8'd0;
  assign cluster_noc_req_wdata = grant_found ? core_req_wdata[grant_idx] : '0;
  assign cluster_noc_req_wstrb = grant_found ? core_req_wstrb[grant_idx] : 16'hFFFF;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rr_ptr_q                 <= 8'd0;
      cluster_active_fpu_lanes <= 32'd0;
    end else begin
      if (grant_ok && cluster_noc_req_ready) begin
        rr_ptr_q <= (grant_idx == 8'(ACTIVE_CORES - 1)) ? 8'd0 : (grant_idx + 8'd1);
      end
      cluster_active_fpu_lanes <= total_lanes_comb;
    end
  end

  assign snoop_any_ack         = |core_snoop_ack;
  assign cluster_any_exception = |core_exc;
endmodule
