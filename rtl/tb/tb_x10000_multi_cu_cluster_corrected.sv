// =============================================================================
// File: rtl/tb/tb_x10000_multi_cu_cluster.sv
// Description: Self-Checking Multi-Unit Cluster Testbench (4 Compute Units =
//              128 Parallel SIMT Lanes) executing independent workgroup slices
//              concurrently through the work-conserving NoC arbiter and HBM3E ECC
//              memory controller.
//              Repaired (DEFECT-P5-02 & DEFECT-TB-02):
//                - Uses non-overlapping cacheline offsets: A at [2+cu], B at [6+cu],
//                  and C at [10+cu] matching repaired rv10k_250core_tile_cluster ROM.
//                - Replaces unbounded `wait(cluster_done)` with a 2,000-cycle timeout.
// =============================================================================
`timescale 1ns / 1ps
module tb_x10000_multi_cu_cluster_corrected;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          cluster_start = 1'b0;
  logic          cluster_done;
  logic [39:0]   noc_req_addr;
  logic          noc_req_valid;
  logic          noc_req_we;
  logic [7:0]    noc_req_id;
  logic [1023:0] noc_req_wdata;
  logic [1023:0] hbm_rsp_rdata;
  logic [9:0]    hbm_rsp_id;
  logic          hbm_rsp_valid;

  always #0.208 clk = ~clk;

  rv10k_250core_tile_cluster #(
    .PCB_NODE_ID (0),
    .CLUSTER_ID  (0),
    .ACTIVE_CORES(4)
  ) dut_cluster (
    .clk                     (clk),
    .rst_n                   (rst_n),
    .efuse_core_enable_mask  (256'hFFFF_FFFF),
    .cluster_kernel_start    (cluster_start),
    .cluster_kernel_pc_init  (40'd0),
    .cluster_all_done        (cluster_done),
    .cluster_imem_instr      (32'd0), // Uses built-in per-core PC-indexed kernel ROM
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

  rv10k_hbm3e_36gb_ctrl_ecc dut_hbm (
    .clk_hbm_2300m           (clk),
    .rst_n                   (rst_n),
    .req_offset_addr         (noc_req_addr[35:0]),
    .req_valid               (noc_req_valid),
    .req_we                  (noc_req_we),
    .req_id                  ({2'b00, noc_req_id}),
    .req_wdata               (noc_req_wdata),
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

  initial begin
    for (int cu = 0; cu < 4; cu++) begin
      for (int lane = 0; lane < 32; lane++) begin
        dut_hbm.mem_array[2 + cu][lane*32 +: 32] = 32'(cu * 100 + lane);
        dut_hbm.mem_array[6 + cu][lane*32 +: 32] = 32'(cu * 10 + lane * 3);
      end
    end
    #5 rst_n = 1'b1;
    @(posedge clk);
    cluster_start = 1'b1;
    @(posedge clk);
    cluster_start = 1'b0;
    begin : wait_done
      int timeout;
      timeout = 0;
      while (!cluster_done && timeout < 2000) begin
        @(posedge clk);
        timeout++;
      end
      if (!cluster_done) $fatal(1, "[FAIL] tb_x10000_multi_cu_cluster timed out waiting for cluster_done");
    end
    for (int cu = 0; cu < 4; cu++) begin
      for (int lane = 0; lane < 32; lane++) begin : tb_blk_1
        logic [31:0] exp;
        logic [31:0] got;
        exp = 32'(cu * 100 + lane) + 32'(cu * 10 + lane * 3);
        got = dut_hbm.mem_array[10 + cu][lane*32 +: 32];
        if (got !== exp) $fatal(1, "[FAIL] CU %0d Lane %0d mismatch: got %0d, expected %0d", cu, lane, got, exp);
      end
    end
    $display("[PASS] tb_x10000_multi_cu_cluster_corrected: 4 CUs (128 SIMT lanes) verified!");
    $finish;
  end
endmodule
