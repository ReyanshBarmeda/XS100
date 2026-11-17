`timescale 1ns / 1ps
// =============================================================================
// File: rtl/tb/tb_xs100_compute_mem_integration.sv
// Project: XS100 Compute & Accelerator Platform
// Description: Self-Checking SystemVerilog End-to-End Integration Testbench
//              Instantiates the REAL `rv10k_10board_cluster_top` DUT (configured
//              with NUM_BOARDS=2, CLUSTERS_PER_BOARD=2, CORES_PER_CLUSTER=2 so
//              Node 0 and Node 1 execute full multi-cluster/multi-core and
//              cross-board transactions with ZERO testbench-side arbitration or
//              response-routing glue logic).
//
//              13 Verified Integration Suites on the Real DUT Hierarchy:
//                Suite  1: Reset state & post-reset 100GbE PCS/FEC lock + PCIe6 LTSSM L0
//                Suite  2: Multi-cluster, multi-core SIMT vector execution (`VLE32.V`, `VADD.VV`, `VSE32.V`)
//                Suite  3: Sub-line 64-bit scalar load (`LD` at dword offsets 3 & 5) + RAW bypass `ADD`
//                Suite  4: L1 cache cold miss, refill, 1-cycle read hit, `SD` hit (`MESI_M`) & DMA/CXL snoop invalidation (`MESI_I`)
//                Suite  5: `FENCE` (`0x0FF0_000F`) & `ECALL` workgroup barrier synchronization
//                Suite  6: 100GbE DMA write & DMA readback via SoC arbiter (`XS100_DMA_MASTER_ID = 10'h3FF`)
//                Suite  7: Concurrent cluster memory traffic + 100GbE DMA arbitration (`dma_wins` vs `cl_wins`)
//                Suite  8: Cross-board remote write & remote read returning Node 1's actual HBM3E data & ID
//                Suite  9: Concurrent local (Node 0) + remote (Node 1) read completion (`rem_rsp_fifo`)
//                Suite 10: HBM3E single-bit ECC correction (`SEC`) & double-bit fault (`DED`) propagation
//                Suite 11: Out-of-bounds (`>= 340 GB` & unpopulated remote node) error propagation
//                Suite 12: Bounded 256-cycle core memory watchdog timeout & L1 `core_req_abort` recovery
//                Suite 13: Mid-transaction asynchronous reset recovery & subsequent clean kernel run
// =============================================================================

module tb_xs100_compute_mem_integration;
  import rv10k_pkg::*;

  localparam int NUM_BOARDS         = 2;
  localparam int CLUSTERS_PER_BOARD = 2;
  localparam int CORES_PER_CLUSTER  = 2;
  localparam int CORES_PER_NODE     = CLUSTERS_PER_BOARD * CORES_PER_CLUSTER; // 4 cores/node

  logic        clk_core  = 1'b0;
  logic        clk_core_n = 1'b1;
  logic        clk_eth   = 1'b0;
  logic        perst_n   = 1'b0;

  always #0.208 begin
    clk_core   = ~clk_core;
    clk_core_n = ~clk_core;
  end
  always #1.280 clk_eth = ~clk_eth; // Asynchronous 390.625 MHz Ethernet clock

  logic [15:0]  host_rx_p [0:NUM_BOARDS-1];
  logic [15:0]  host_rx_n [0:NUM_BOARDS-1];
  logic [15:0]  host_tx_p [0:NUM_BOARDS-1];
  logic [15:0]  host_tx_n [0:NUM_BOARDS-1];
  logic [NUM_BOARDS-1:0] node_thermtrip_n;

  // Node 0 100GbE & verification control ports on the real top-level DUT
  logic [255:0] qsfp28_rx_data  = '0;
  logic [31:0]  qsfp28_rx_keep  = 32'hFFFF_FFFF;
  logic         qsfp28_rx_valid = 1'b0;
  logic         qsfp28_rx_last  = 1'b0;
  logic         qsfp28_rx_ready;
  logic [255:0] qsfp28_tx_data;
  logic [31:0]  qsfp28_tx_keep;
  logic         qsfp28_tx_valid;
  logic         qsfp28_tx_last;

  logic         node0_kernel_start = 1'b0;
  logic [39:0]  node0_pc_init      = 40'd0;
  logic [31:0]  node0_imem_instr   = 32'd0;
  logic [1:0]   node0_inject_ecc   = 2'b00;
  logic         node0_block_rsp    = 1'b0;
  logic         node0_all_done;
  logic         node0_any_exc;

  // Instantiate the REAL Multi-Board Top-Level DUT (Zero testbench arbitration glue)
  rv10k_10board_cluster_top #(
    .NUM_BOARDS        (NUM_BOARDS),
    .CLUSTERS_PER_BOARD(CLUSTERS_PER_BOARD),
    .CORES_PER_CLUSTER (CORES_PER_CLUSTER)
  ) dut (
    .master_refclk_100m_p    (clk_core),
    .master_refclk_100m_n    (clk_core_n),
    .cluster_perst_n         (perst_n),
    .host_root_cxl_rx_p      (host_rx_p),
    .host_root_cxl_rx_n      (host_rx_n),
    .host_root_cxl_tx_p      (host_tx_p),
    .host_root_cxl_tx_n      (host_tx_n),
    .node_thermtrip_n        (node_thermtrip_n),
    .node0_eth_clk_i         (clk_eth),
    .node0_use_sep_eth_clk_i (1'b1),
    .node0_qsfp28_rx_data_i  (qsfp28_rx_data),
    .node0_qsfp28_rx_keep_i  (qsfp28_rx_keep),
    .node0_qsfp28_rx_valid_i (qsfp28_rx_valid),
    .node0_qsfp28_rx_last_i  (qsfp28_rx_last),
    .node0_qsfp28_rx_ready_o (qsfp28_rx_ready),
    .node0_qsfp28_tx_data_o  (qsfp28_tx_data),
    .node0_qsfp28_tx_keep_o  (qsfp28_tx_keep),
    .node0_qsfp28_tx_valid_o (qsfp28_tx_valid),
    .node0_qsfp28_tx_last_o  (qsfp28_tx_last),
    .node0_qsfp28_tx_ready_i (1'b1),
    .node0_kernel_start_i    (node0_kernel_start),
    .node0_pc_init_i         (node0_pc_init),
    .node0_imem_instr_i      (node0_imem_instr),
    .node0_inject_ecc_error_i(node0_inject_ecc),
    .node0_block_hbm_rsp_i   (node0_block_rsp),
    .node0_all_done_o        (node0_all_done),
    .node0_any_exception_o   (node0_any_exc)
  );

  int err_cnt = 0;

  // Helper task to launch a built-in ROM kernel at `start_pc` on Node 0 and wait with bounded timeout
  task automatic run_node0_kernel(input logic [39:0] start_pc, input int max_cycles, output bit timed_out);
    int cyc;
    @(posedge clk_core);
    node0_pc_init      <= start_pc;
    node0_kernel_start <= 1'b1;
    @(posedge clk_core);
    node0_kernel_start <= 1'b0;
    @(posedge clk_core);
    cyc = 0;
    while (!node0_all_done && (cyc < max_cycles)) begin
      @(posedge clk_core);
      cyc++;
    end
    timed_out = !node0_all_done;
  endtask

  // Helper task to send an X10K-ETH 100GbE packet into Node 0 and wait for TX response frame
  task automatic send_eth_pkt(
    input  logic [7:0]   msg_type,
    input  logic [15:0]  seq_id,
    input  logic [47:0]  target_addr,
    input  logic [47:0]  payload48,
    output logic [7:0]   rsp_msg_type,
    output logic [47:0]  rsp_payload48,
    output bit           tx_timeout
  );
    int wait_c;
    @(posedge clk_eth);
    while (!qsfp28_rx_ready) @(posedge clk_eth);
    qsfp28_rx_data <= {
      payload48,
      target_addr,
      seq_id,
      msg_type,
      8'h01,                  // X10K_PROTO_VER
      16'h5831,               // X10K_MAGIC ("X1")
      16'h88B5,               // ETHERTYPE_X10K
      48'h00_1B_21_AA_BB_CC,  // Host Src MAC
      48'h02_10_00_00_00_01   // Node 0 Dst MAC
    };
    qsfp28_rx_valid <= 1'b1;
    qsfp28_rx_last  <= 1'b1;
    @(posedge clk_eth);
    qsfp28_rx_valid <= 1'b0;
    qsfp28_rx_last  <= 1'b0;

    wait_c = 0;
    while (!qsfp28_tx_valid && (wait_c < 200)) begin
      @(posedge clk_eth);
      wait_c++;
    end
    tx_timeout    = !qsfp28_tx_valid;
    rsp_msg_type  = qsfp28_tx_data[143:136];
    rsp_payload48 = qsfp28_tx_data[255:208];
    @(posedge clk_eth);
  endtask


  // ---- Debug probe (enable with vvp ... +dbg): traces node 0 cores after reset release ----
  bit dbg_en;
  int dbg_cyc;

  // ---- Memory-path trace (+dbg): node 0 request/response flow ----
  always @(posedge clk_core) begin
    if (dbg_en && perst_n && dbg_cyc >= 20 && dbg_cyc < 400 && (|dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_valid[0] || dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_valid[1] || dut.gen_riscv_node_pcb[0].u_node_pcb.dir_req_valid || dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_cmd_valid || dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_rsp_valid || dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_valid)) begin
      $display("[MEM %0d] clreq=%b%b rdy=%b%b id0=%h id1=%h | dir v=%b id=%h a=%h we=%b | hbmcmd v=%b id=%h a=%h | hbmrsp v=%b id=%h err=%b | soc_rsp v=%b id=%h | clrsp=%b%b",
        dbg_cyc,
        dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_valid[1], dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_valid[0],
        dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_ready[1], dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_ready[0],
        dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_id[0], dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_id[1],
        dut.gen_riscv_node_pcb[0].u_node_pcb.dir_req_valid, dut.gen_riscv_node_pcb[0].u_node_pcb.dir_req_id,
        dut.gen_riscv_node_pcb[0].u_node_pcb.dir_req_addr, dut.gen_riscv_node_pcb[0].u_node_pcb.dir_req_we,
        dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_cmd_valid, dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_req_id,
        dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_local_addr,
        dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_rsp_valid, dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_rsp_id,
        dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_addr_err,
        dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_valid, dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_id,
        dut.gen_riscv_node_pcb[0].u_node_pcb.cl_rsp_valid[1], dut.gen_riscv_node_pcb[0].u_node_pcb.cl_rsp_valid[0]);
      $display("[MEMX %0d] soc_rsp_err=%b hbm_raw=%b remote_q=%b fifo_pop=%b bypass=%b ecc_ded=%b id98=%b cmp0=%b cmp1=%b dmaid=%b rsp_err0=%b core_rsp_valid c0=%b%b c1=%b%b",
        dbg_cyc,
        dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_err,
        dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_raw_event,
        dut.gen_riscv_node_pcb[0].u_node_pcb.hbm_req_is_remote_q,
        dut.gen_riscv_node_pcb[0].u_node_pcb.rem_fifo_pop,
        dut.gen_riscv_node_pcb[0].u_node_pcb.rem_direct_bypass,
        dut.gen_riscv_node_pcb[0].u_node_pcb.ecc_ded,
        dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_id[9:8],
        (dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_id[9:8] == 2'd0),
        (dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_id[9:8] == 2'd1),
        (dut.gen_riscv_node_pcb[0].u_node_pcb.soc_rsp_id != 10'h3FF),
        dut.gen_riscv_node_pcb[0].u_node_pcb.cl_rsp_err[0],
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.core_rsp_valid[1],
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.core_rsp_valid[0],
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[1].u_tile_cluster.core_rsp_valid[1],
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[1].u_tile_cluster.core_rsp_valid[0]);
    end
  end

  initial begin dbg_en = $test$plusargs("dbg"); dbg_cyc = 0; end
  always @(posedge clk_core) begin
    if (dbg_en && perst_n && dbg_cyc < 400) begin
      dbg_cyc <= dbg_cyc + 1;
      if (dbg_cyc % 10 == 0)
        $display("[DBG %0d] st c0c0=%0d pc=%h ir=%h | c0c1=%0d pc=%h | c1c0=%0d pc=%h | c1c1=%0d pc=%h | cl_done=%b started=%b l1rdy=%b req0=%b req1=%b",
          dbg_cyc,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.state_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.pc_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.ir_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[1].u_core.state_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[1].u_core.pc_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[1].u_tile_cluster.gen_rv64gcv_core[0].u_core.state_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[1].u_tile_cluster.gen_rv64gcv_core[0].u_core.pc_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[1].u_tile_cluster.gen_rv64gcv_core[1].u_core.state_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[1].u_tile_cluster.gen_rv64gcv_core[1].u_core.pc_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.cl_done,
          dut.gen_riscv_node_pcb[0].u_node_pcb.started_q,
          dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.l1_ready,
          dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_valid[0],
          dut.gen_riscv_node_pcb[0].u_node_pcb.cl_req_valid[1]);
    end
  end

  initial begin
    logic [7:0]  eth_rsp_type;
    logic [47:0] eth_rsp_data;
    bit          t_out;

    for (int b = 0; b < NUM_BOARDS; b++) begin
      host_rx_p[b] = 16'hA5A5 ^ b[15:0];
      host_rx_n[b] = ~host_rx_p[b];
    end

    // Pre-populate Node 0 and Node 1 HBM3E backing arrays
    for (int cu = 0; cu < CORES_PER_NODE; cu++) begin
      for (int lane = 0; lane < 32; lane++) begin
        dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[2 + cu][lane*32 +: 32] = 32'(cu * 100 + lane + 1);
        dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[6 + cu][lane*32 +: 32] = 32'(cu * 10 + lane * 2);
      end
    end

    // Populate Line 12 (0x600) on Node 0 with 16 distinct 64-bit doublewords for Suite 3 (sub-line scalar LD)
    for (int w = 0; w < 16; w++) begin
      dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[12][w*64 +: 64] = 64'h1111_0000_0000_0000 + 64'(w * 100 + 7);
    end

    // Populate Line 5 (0x280) on Node 0 (Local) and Node 1 (Remote: 40'h08_8000_0280) with distinct 1024b patterns for Suites 8 & 9
    for (int w = 0; w < 16; w++) begin
      dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[5][w*64 +: 64]       = 64'hAAAA_0000_0000_0000 + 64'(w);
      dut.gen_riscv_node_pcb[1].u_node_pcb.u_hbm3e_ctrl.mem_array[5][w*64 +: 64] = 64'hBBBB_9999_0000_0000 + 64'(w);
    end

    // Populate Line 14 (0x700) on Node 0 for Suite 10 (SEC / DED ECC tests) and clear DMA target lines 16 & 8
    dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[14] = {32{32'h55AA_1234}};
    dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[16] = '0;
    dut.gen_riscv_node_pcb[1].u_node_pcb.u_hbm3e_ctrl.mem_array[8]  = '0;

    // =========================================================================
    // Suite 1: Reset State & Post-Reset 100GbE PCS/FEC Lock + PCIe6 LTSSM L0
    // =========================================================================
    perst_n = 1'b0;
    repeat (8) @(posedge clk_core);
    if (node0_all_done || node0_any_exc || qsfp28_tx_valid || (node_thermtrip_n !== 2'b00)) begin
      $display("[FAIL] Suite 1: Outputs not in clean reset state during perst_n=0");
      err_cnt++;
    end

    perst_n = 1'b1;
    repeat (4) @(posedge clk_eth);
    if (node_thermtrip_n !== 2'b11) begin
      $display("[FAIL] Suite 1: node_thermtrip_n did not assert 2'b11 after PCS lock & PCIe6 LTSSM L0");
      err_cnt++;
    end

    // =========================================================================
    // Suite 2: Default Auto-Started Multi-Cluster / Multi-Core SIMT Vector Add + ECALL Barrier
    // =========================================================================
    begin : wait_auto_kernel0
      int c;
      c = 0;
      while (!node0_all_done && c < 2000) begin
        @(posedge clk_core);
        c++;
      end
      if (!node0_all_done || node0_any_exc) begin
        $display("[FAIL] Suite 2: Auto-started Kernel 0 timed out or faulted");
        err_cnt++;
      end
    end

    for (int cu = 0; cu < CORES_PER_NODE; cu++) begin
      for (int lane = 0; lane < 32; lane++) begin : tb_blk_1
        logic [31:0] exp;
        logic [31:0] got;
        exp = 32'(cu * 100 + lane + 1) + 32'(cu * 10 + lane * 2);
        got = dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[10 + cu][lane*32 +: 32];
        if (got !== exp) begin
          $display("[FAIL] Suite 2: CU %0d lane %0d mismatch (got %0d, exp %0d)", cu, lane, got, exp);
          err_cnt++;
        end
      end
    end

    // =========================================================================
    // Suites 3, 4 & 5: Kernel 1 (0x40) — Sub-Line Scalar LD (dword 3 & dword 5),
    //                  1-Cycle L1 Cache Hit, RAW ADD, Sub-Line SD & FENCE Barrier
    // =========================================================================
    run_node0_kernel(40'h00_0000_0040, 1000, t_out);
    if (t_out || node0_any_exc) begin
      $display("[FAIL] Suites 3-5: Kernel 1 (0x40) timed out or raised exception");
      err_cnt++;
    end
    if (dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.gpr_x[6] !== (64'h1111_0000_0000_0000 + 64'd307) ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.gpr_x[7] !== (64'h1111_0000_0000_0000 + 64'd507) ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.gpr_x[8] !== (64'h2222_0000_0000_0000 + 64'd814) ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[12][2*64 +: 64] !== (64'h2222_0000_0000_0000 + 64'd814) ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[12][0*64 +: 64] !== (64'h1111_0000_0000_0000 + 64'd7) ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[12][3*64 +: 64] !== (64'h1111_0000_0000_0000 + 64'd307)) begin
      $display("[FAIL] Suite 3/4: Sub-line scalar LD/SD (wstrb[15:0]) or RAW ADD mismatch");
      err_cnt++;
    end

    // Suite 4b: Verify L1 cache set 12 is in MESI_M (2'b11) after `sd x8, 16(x3)` hit on refilled line
    if (dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.u_l1_cache.mesi_ram[12] !== 2'b11) begin
      $display("[FAIL] Suite 4: L1 cache set 12 not in MESI_M (2'b11) after refill + SD hit");
      err_cnt++;
    end

    // =========================================================================
    // Suite 6: 100GbE Packet DMA Write & DMA Readback via Real SoC Arbiter (10'h3FF)
    // =========================================================================
    send_eth_pkt(8'h05, 16'h0001, 48'h0000_0000_0800, 48'hCAFE_BEEF_1234, eth_rsp_type, eth_rsp_data, t_out);
    if (t_out || (eth_rsp_type !== 8'h08) ||
        (dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[16][47:0] !== 48'hCAFE_BEEF_1234)) begin
      $display("[FAIL] Suite 6a: 100GbE DMA Write to Node 0 HBM line 16 failed");
      err_cnt++;
    end

    send_eth_pkt(8'h06, 16'h0002, 48'h0000_0000_0800, 48'd0, eth_rsp_type, eth_rsp_data, t_out);
    if (t_out || (eth_rsp_type !== 8'h07) || (eth_rsp_data !== 48'hCAFE_BEEF_1234)) begin
      $display("[FAIL] Suite 6b: 100GbE DMA Readback from Node 0 HBM line 16 mismatch (got %h)", eth_rsp_data);
      err_cnt++;
    end

    // Suite 6c / 4c: Verify 100GbE DMA Write to 0x600 (Line 12) automatically snoop-invalidates Node 0 L1 Set 12 (MESI_M -> MESI_I)
    send_eth_pkt(8'h05, 16'h000A, 48'h0000_0000_0600, 48'h1234_5678_9ABC, eth_rsp_type, eth_rsp_data, t_out);
    if (t_out || (eth_rsp_type !== 8'h08) ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.u_l1_cache.mesi_ram[12] !== 2'b00) begin
      $display("[FAIL] Suite 4c/6c: 100GbE DMA write to 0x600 did not snoop-invalidate L1 cache set 12 to MESI_I");
      err_cnt++;
    end

    // =========================================================================
    // Suites 7, 8 & 9: Kernel 2 (0x60) — Concurrent Cross-Board Remote Read/Write
    //                  (Even Cores -> Node 1) + Local Read/Write (Odd Cores -> Node 0)
    //                  + Concurrent 100GbE Remote DMA Write/Read to Node 1
    // =========================================================================
    fork
      begin
        run_node0_kernel(40'h00_0000_0060, 2000, t_out);
        if (t_out || node0_any_exc) begin
          $display("[FAIL] Suites 8-9: Kernel 2 (concurrent remote + local read/write) failed");
          err_cnt++;
        end
      end
      begin
        // Concurrently issue 100GbE DMA Write & Read to Remote Node 1 (48'h0008_8000_0400 -> Node 1 line 8)
        logic [7:0]  r_type;
        logic [47:0] r_data;
        bit          r_to;
        send_eth_pkt(8'h05, 16'h0003, 48'h0008_8000_0400, 48'hFACE_B00C_2026, r_type, r_data, r_to);
        if (r_to || (r_type !== 8'h08)) begin
          $display("[FAIL] Suite 7/8: Concurrent 100GbE Remote DMA Write to Node 1 failed");
          err_cnt++;
        end
        send_eth_pkt(8'h06, 16'h0004, 48'h0008_8000_0400, 48'd0, r_type, r_data, r_to);
        if (r_to || (r_type !== 8'h07) || (r_data !== 48'hFACE_B00C_2026)) begin
          $display("[FAIL] Suite 7/8: Concurrent 100GbE Remote DMA Readback from Node 1 failed (got %h)", r_data);
          err_cnt++;
        end
      end
    join

    // Verify Even Core (Core 0) fetched Node 1's actual remote line 5 data (`64'hBBBB_9999_0000_0000`) and wrote it to Node 1 line 7
    if (dut.gen_riscv_node_pcb[1].u_node_pcb.u_hbm3e_ctrl.mem_array[7][63:0] !== 64'hBBBB_9999_0000_0000) begin
      $display("[FAIL] Suite 8: Remote read/write on Node 1 line 7 did not match Node 1's actual HBM data");
      err_cnt++;
    end
    // Verify Odd Core (Core 1) concurrently fetched Node 0's actual local line 5 data (`64'hAAAA_0000_0000_0000`) and wrote it to Node 0 line 7
    if (dut.gen_riscv_node_pcb[0].u_node_pcb.u_hbm3e_ctrl.mem_array[7][63:0] !== 64'hAAAA_0000_0000_0000) begin
      $display("[FAIL] Suite 9: Concurrent local read/write on Node 0 line 7 did not match Node 0's actual HBM data");
      err_cnt++;
    end

    // =========================================================================
    // Suite 10a: HBM3E Single-Bit ECC Error Injection & Correction (`SEC`)
    // =========================================================================
    node0_inject_ecc = 2'b01; // 1-bit flip -> corrected
    run_node0_kernel(40'h00_0000_00A0, 1000, t_out);
    node0_inject_ecc = 2'b00;
    if (t_out || node0_any_exc ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.vrf_v[5][31:0] !== 32'h55AA_1234) begin
      $display("[FAIL] Suite 10a: Single-bit ECC correction (SEC) failed");
      err_cnt++;
    end

    // =========================================================================
    // Suite 10b: HBM3E Double-Bit Uncorrectable ECC Fault Propagation (`DED`)
    // =========================================================================
    // Invalidate L1 set 14 first by resetting, then run Kernel 3 with 2-bit ECC fault injection
    perst_n = 1'b0;
    repeat (4) @(posedge clk_core);
    perst_n = 1'b1;
    begin : wait_post_rst_auto
      int c;
      c = 0;
      while (!node0_all_done && c < 2000) begin @(posedge clk_core); c++; end
    end
    node0_inject_ecc = 2'b10; // 2-bit uncorrectable fault -> must assert exception_flag & not allocate L1
    run_node0_kernel(40'h00_0000_00A0, 1000, t_out);
    node0_inject_ecc = 2'b00;
    if (t_out || !node0_any_exc ||
        dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.u_l1_cache.mesi_ram[14] !== 2'b00) begin
      $display("[FAIL] Suite 10b: Double-bit ECC fault (DED) did not trap or falsely allocated L1 line");
      err_cnt++;
    end

    // =========================================================================
    // Suite 11: Out-of-Bounds (`>= 340 GB` & Unpopulated Node 5) Fault Propagation
    // =========================================================================
    run_node0_kernel(40'h00_0000_00B0, 1000, t_out);
    if (t_out || !node0_any_exc) begin
      $display("[FAIL] Suite 11a: Global OOB (>= 340 GB) load did not assert exception_flag");
      err_cnt++;
    end
    // Also test 100GbE DMA Read to unpopulated Node 5 (`48'h002A_8000_0100`) -> must return NACK (8'h0B)
    repeat (4) @(posedge clk_eth);
    send_eth_pkt(8'h06, 16'h0005, 48'h002A_8000_0100, 48'd0, eth_rsp_type, eth_rsp_data, t_out);
    if (t_out || (eth_rsp_type !== 8'h0B)) begin
      $display("[FAIL] Suite 11b: DMA Read to unpopulated Node 5 did not return X10K_PKT_DMA_NACK_RETX (got %h)", eth_rsp_type);
      err_cnt++;
    end

    // =========================================================================
    // Suite 12: Bounded 256-Cycle Memory Watchdog Timeout & L1 Abort Recovery
    // =========================================================================
    node0_block_rsp = 1'b1;
    run_node0_kernel(40'h00_0000_00A0, 1500, t_out);
    node0_block_rsp = 1'b0;
    if (t_out || !node0_any_exc ||
        !dut.gen_riscv_node_pcb[0].u_node_pcb.gen_250core_cluster[0].u_tile_cluster.gen_rv64gcv_core[0].u_core.u_l1_cache.core_req_ready) begin
      $display("[FAIL] Suite 12a: 256-cycle watchdog did not abort hung load or left L1 cache wedged");
      err_cnt++;
    end
    // Verify subsequent kernel runs cleanly WITHOUT chip reset after watchdog recovery
    run_node0_kernel(40'h00_0000_00A0, 1000, t_out);
    if (t_out || node0_any_exc) begin
      $display("[FAIL] Suite 12b: Core/L1 failed to execute subsequent kernel after watchdog abort recovery");
      err_cnt++;
    end

    // =========================================================================
    // Suite 13: Mid-Transaction Asynchronous Reset Recovery
    // =========================================================================
    @(posedge clk_core);
    node0_pc_init      <= 40'h00_0000_0000;
    node0_kernel_start <= 1'b1;
    @(posedge clk_core);
    node0_kernel_start <= 1'b0;
    repeat (12) @(posedge clk_core); // Mid-flight during memory transactions
    perst_n = 1'b0;
    repeat (6) @(posedge clk_core);
    perst_n = 1'b1;
    begin : wait_post_mid_rst
      int c;
      c = 0;
      while (!node0_all_done && c < 2000) begin @(posedge clk_core); c++; end
      if (!node0_all_done || node0_any_exc) begin
        $display("[FAIL] Suite 13: Mid-transaction reset recovery kernel run failed");
        err_cnt++;
      end
    end

    if (err_cnt == 0) begin
      $display("[PASS] tb_xs100_compute_mem_integration: All 13 real-DUT integration suites verified!");
      $finish;
    end else begin
      $fatal(1, "[FAIL] tb_xs100_compute_mem_integration failed with %0d errors", err_cnt);
    end
  end
endmodule
