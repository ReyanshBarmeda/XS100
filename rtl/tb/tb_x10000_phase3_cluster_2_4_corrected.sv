`timescale 1ns / 1ps
// =============================================================================
// X10000 Phase 3 — 2-to-4 Core Cluster SystemVerilog Verification Testbench
// Module: tb_x10000_phase3_cluster_2_4_corrected
// =============================================================================
// Genuine IEEE 1800-2017 SystemVerilog self-checking testbench for a 4-core
// parameterized instance of rv10k_250core_tile_cluster (ACTIVE_CORES = 4),
// rv10k_cxl3_hdm_directory, and rv10k_hbm3e_36gb_ctrl_ecc.
// =============================================================================

module tb_x10000_phase3_cluster_2_4_corrected;

  localparam int ACTIVE_CORES = 4;

  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          cluster_start = 1'b0;
  logic          cluster_done;
  logic [39:0]   noc_req_addr;
  logic          noc_req_valid;
  logic          noc_req_we;
  logic [7:0]    noc_req_id;
  logic [1023:0] noc_req_wdata;

  logic [35:0]   hbm_local_addr;
  logic [35:0]   hbm_ecc_addr;
  logic          hbm_cmd_valid;
  logic          hbm_cmd_we;
  logic [9:0]    hbm_req_id;
  logic [1023:0] hbm_wdata;
  logic [63:0]   hbm_inline_ecc_syndrome;
  logic [3:0]    mesh_dest_node_id;
  logic [39:0]   mesh_flit_addr;
  logic          mesh_flit_we;
  logic [9:0]    mesh_flit_req_id;
  logic [1023:0] mesh_flit_wdata;
  logic          mesh_flit_valid;

  logic [1023:0] hbm_rsp_rdata;
  logic [9:0]    hbm_rsp_id;
  logic          hbm_rsp_valid;

  always #0.208 clk = ~clk;

  rv10k_250core_tile_cluster #(
    .PCB_NODE_ID (0),
    .CLUSTER_ID  (0),
    .ACTIVE_CORES(ACTIVE_CORES),
    .ADDR_WIDTH  (40),
    .VLEN_BITS   (1024)
  ) dut_cluster_4core (
    .clk                     (clk),
    .rst_n                   (rst_n),
    .efuse_core_enable_mask  (256'h0000_000F),
    .cluster_kernel_start    (cluster_start),
    .cluster_kernel_pc_init  (40'd0),
    .cluster_all_done        (cluster_done),
    .cluster_imem_instr      (32'd0),
    .cluster_noc_req_addr    (noc_req_addr),
    .cluster_noc_req_valid   (noc_req_valid),
    .cluster_noc_req_we      (noc_req_we),
    .cluster_noc_req_id      (noc_req_id),
    .cluster_noc_req_wdata   (noc_req_wdata),
    .cluster_noc_req_ready   (1'b1),
    .cluster_noc_rsp_rdata   (hbm_rsp_rdata),
    .cluster_noc_rsp_id      (hbm_rsp_id[7:0]),
    .cluster_noc_rsp_valid   (hbm_rsp_valid),
    .snoop_addr              (40'd0),
    .snoop_valid             (1'b0),
    .snoop_any_ack           (),
    .cluster_active_fpu_lanes()
  );

  rv10k_cxl3_hdm_directory #(
    .LOCAL_NODE_ID(0),
    .ADDR_WIDTH   (40),
    .DATA_WIDTH   (1024)
  ) dut_cxl_dir (
    .clk                    (clk),
    .rst_n                  (rst_n),
    .strap_node_id          (4'd0),
    .req_global_addr        (noc_req_addr),
    .req_valid              (noc_req_valid),
    .req_we                 (noc_req_we),
    .req_id                 ({2'b00, noc_req_id}),
    .req_wdata              (noc_req_wdata),
    .hbm_local_addr         (hbm_local_addr),
    .hbm_ecc_addr           (hbm_ecc_addr),
    .hbm_cmd_valid          (hbm_cmd_valid),
    .hbm_cmd_we             (hbm_cmd_we),
    .hbm_req_id             (hbm_req_id),
    .hbm_wdata              (hbm_wdata),
    .hbm_inline_ecc_syndrome(hbm_inline_ecc_syndrome),
    .mesh_dest_node_id      (mesh_dest_node_id),
    .mesh_flit_addr         (mesh_flit_addr),
    .mesh_flit_we           (mesh_flit_we),
    .mesh_flit_req_id        (mesh_flit_req_id),
    .mesh_flit_wdata        (mesh_flit_wdata),
    .mesh_flit_valid        (mesh_flit_valid)
  );

  rv10k_hbm3e_36gb_ctrl_ecc dut_hbm (
    .clk_hbm_2300m           (clk),
    .rst_n                   (rst_n),
    .req_offset_addr         (hbm_local_addr),
    .req_valid               (hbm_cmd_valid),
    .req_we                  (hbm_cmd_we),
    .req_id                  (hbm_req_id),
    .req_wdata               (hbm_wdata),
    .inject_ecc_error        (2'b00),
    .rsp_rdata               (hbm_rsp_rdata),
    .rsp_id                  (hbm_rsp_id),
    .rsp_valid               (hbm_rsp_valid),
    .addr_error              (),
    .phy_row_col_addr        (),
    .phy_ecc_region_addr     (),
    .inline_ecc_code         (),
    .ecc_single_bit_corrected(),
    .ecc_double_bit_fault    ()
  );

  int err_cnt = 0;

  initial begin
    $dumpfile("sim_reports/tb_x10000_phase3_cluster_2_4_corrected.vcd");
    $dumpvars(0, tb_x10000_phase3_cluster_2_4_corrected);

    for (int cu = 0; cu < ACTIVE_CORES; cu++) begin
      for (int lane = 0; lane < 32; lane++) begin
        dut_hbm.mem_array[2 + cu][lane*32 +: 32] = 32'(cu * 100 + lane);
        dut_hbm.mem_array[6 + cu][lane*32 +: 32] = 32'(cu * 10 + lane * 3);
      end
    end

    rst_n         = 1'b0;
    cluster_start = 1'b0;
    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    cluster_start = 1'b1;
    @(posedge clk);
    cluster_start = 1'b0;

    begin : wait_cluster
      int timeout;
      timeout = 0;
      while (!cluster_done && timeout < 2000) begin
        @(posedge clk);
        timeout++;
      end
    end

    if (!cluster_done) begin
      $display("[FAIL] 4-core cluster did not assert cluster_all_done within timeout");
      err_cnt++;
    end

    for (int cu = 0; cu < ACTIVE_CORES; cu++) begin
      for (int lane = 0; lane < 32; lane++) begin : tb_blk_1
        logic [31:0] exp;
        logic [31:0] got;
        exp = 32'(cu * 100 + lane) + 32'(cu * 10 + lane * 3);
        got = dut_hbm.mem_array[10 + cu][lane*32 +: 32];
        if (got !== exp) begin
          $display("[FAIL] CU %0d Lane %0d mismatch: got %0d, expected %0d", cu, lane, got, exp);
          err_cnt++;
        end
      end
    end

    if (err_cnt == 0) begin
      $display("[TB_PHASE3_CLUSTER_2_4] ALL 4 CORES (128 SIMT LANES) & CXL DIRECTORY VERIFIED.");
      $finish;
    end else begin
      $fatal(1, "[TB_PHASE3_CLUSTER_2_4] FAILED WITH %0d ERRORS.", err_cnt);
    end
  end

endmodule
