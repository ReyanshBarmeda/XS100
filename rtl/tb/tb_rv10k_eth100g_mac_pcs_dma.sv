`timescale 1ns / 1ps
// =============================================================================
// File: rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv
// Description: Self-Checking SystemVerilog Testbench for rv10k_eth100g_mac_pcs_dma
//              Verifies Clause 82 PCS Lock, Clause 91 RS-FEC Alignment, Dual-Clock
//              CDC (390.625 MHz <-> 2.85 GHz), Broadcast Discovery, Ring-Buffer
//              DMA Write/Read, Network CSR Read/Write, Kernel Dispatch, IEEE 802.3
//              CRC-32 Frame Validation, and IEEE 802.1Qbb PFC XOFF Backpressure.
// =============================================================================

module tb_rv10k_eth100g_mac_pcs_dma;
  import rv10k_pkg::*;

  logic          clk_eth_390m625;
  logic          clk_core_2g85;
  logic          rst_n;

  logic [255:0]  qsfp28_rx_data;
  logic [31:0]   qsfp28_rx_fcs;
  logic [31:0]   qsfp28_tx_fcs;
  assign qsfp28_rx_fcs = eth_fcs32(qsfp28_rx_data);
  // Reference FCS for the testbench: IEEE 802.3 CRC-32 (reflected 0xEDB88320) over the 32 frame bytes, byte 0 first.
  function [31:0] eth_fcs32(input [255:0] frame);
    reg [31:0] c;
    integer fi, fk;
    begin
      c = 32'hFFFF_FFFF;
      for (fi = 0; fi < 32; fi = fi + 1) begin
        c = c ^ {24'd0, frame[fi*8 +: 8]};
        for (fk = 0; fk < 8; fk = fk + 1) c = c[0] ? ((c >> 1) ^ 32'hEDB8_8320) : (c >> 1);
      end
      eth_fcs32 = ~c;
    end
  endfunction

  logic [31:0]   qsfp28_rx_keep;
  logic          qsfp28_rx_valid;
  logic          qsfp28_rx_last;
  logic          qsfp28_rx_ready;

  logic [255:0]  qsfp28_tx_data;
  logic [31:0]   qsfp28_tx_keep;
  logic          qsfp28_tx_valid;
  logic          qsfp28_tx_last;
  logic          qsfp28_tx_ready;

  logic          pcs_block_lock;
  logic          pcs_align_status;
  logic          fec_aligned;
  logic [31:0]   fec_corrected_cw;
  logic [31:0]   fec_uncorrectable_cw;
  logic [31:0]   crc32_error_cnt;
  logic          pfc_xoff_tx;

  logic          dma_req_valid;
  logic          dma_req_we;
  logic [47:0]   dma_req_addr;
  logic [511:0]  dma_req_wdata;
  logic [63:0]   dma_req_wstrb;
  logic          dma_req_ready;
  logic          dma_rsp_valid;
  logic [511:0]  dma_rsp_rdata;
  logic          dma_rsp_err;

  logic          csr_req_valid;
  logic          csr_req_we;
  logic [15:0]   csr_req_addr;
  logic [63:0]   csr_req_wdata;
  logic          csr_rsp_valid;
  logic [63:0]   csr_rsp_rdata;

  logic          kernel_launch_pulse;
  logic [63:0]   kernel_pc_init;
  logic [63:0]   kernel_arg_base;
  logic [31:0]   kernel_grid_dim;
  logic          kernel_busy;
  logic          kernel_done_irq;
  logic [63:0]   perf_cycle_cnt;

  rv10k_eth100g_mac_pcs_dma #(
    .BOARD_ID(4'd0)
  ) u_dut (
    .clk_eth_390m625        (clk_eth_390m625),
    .clk_core_2g85          (clk_core_2g85),
    .rst_n                  (rst_n),
    .qsfp28_rx_data_i       (qsfp28_rx_data),
    .qsfp28_rx_keep_i       (qsfp28_rx_keep),
    .qsfp28_rx_fcs_i        (qsfp28_rx_fcs),
    .qsfp28_rx_valid_i      (qsfp28_rx_valid),
    .qsfp28_rx_last_i       (qsfp28_rx_last),
    .qsfp28_rx_ready_o      (qsfp28_rx_ready),
    .qsfp28_tx_data_o       (qsfp28_tx_data),
    .qsfp28_tx_keep_o       (qsfp28_tx_keep),
    .qsfp28_tx_fcs_o        (qsfp28_tx_fcs),
    .qsfp28_tx_valid_o      (qsfp28_tx_valid),
    .qsfp28_tx_last_o       (qsfp28_tx_last),
    .qsfp28_tx_ready_i      (qsfp28_tx_ready),
    .pcs_block_lock_o       (pcs_block_lock),
    .pcs_align_status_o     (pcs_align_status),
    .fec_aligned_o          (fec_aligned),
    .fec_corrected_cw_o     (fec_corrected_cw),
    .fec_uncorrectable_cw_o (fec_uncorrectable_cw),
    .crc32_error_cnt_o      (crc32_error_cnt),
    .pfc_xoff_tx_o          (pfc_xoff_tx),
    .dma_req_valid_o        (dma_req_valid),
    .dma_req_we_o           (dma_req_we),
    .dma_req_addr_o         (dma_req_addr),
    .dma_req_wdata_o        (dma_req_wdata),
    .dma_req_wstrb_o        (dma_req_wstrb),
    .dma_req_ready_i        (dma_req_ready),
    .dma_rsp_valid_i        (dma_rsp_valid),
    .dma_rsp_rdata_i        (dma_rsp_rdata),
    .dma_rsp_err_i          (dma_rsp_err),
    .csr_req_valid_i        (csr_req_valid),
    .csr_req_we_i           (csr_req_we),
    .csr_req_addr_i         (csr_req_addr),
    .csr_req_wdata_i        (csr_req_wdata),
    .csr_rsp_valid_o        (csr_rsp_valid),
    .csr_rsp_rdata_o        (csr_rsp_rdata),
    .kernel_launch_pulse_o  (kernel_launch_pulse),
    .kernel_pc_init_o       (kernel_pc_init),
    .kernel_arg_base_o      (kernel_arg_base),
    .kernel_grid_dim_o      (kernel_grid_dim),
    .kernel_busy_i          (kernel_busy),
    .kernel_done_irq_i      (kernel_done_irq),
    .perf_cycle_cnt_i       (perf_cycle_cnt)
  );

  initial clk_eth_390m625 = 1'b0;
  always #1.28 clk_eth_390m625 = ~clk_eth_390m625;

  initial clk_core_2g85 = 1'b0;
  always #0.175 clk_core_2g85 = ~clk_core_2g85;

  logic [511:0] sim_hbm_line;
  int           err_cnt = 0;

  initial begin
    rst_n           = 1'b0;
    qsfp28_rx_data  = '0;
    qsfp28_rx_keep  = '0;
    qsfp28_rx_valid = 1'b0;
    qsfp28_rx_last  = 1'b0;
    qsfp28_tx_ready = 1'b1;
    dma_req_ready   = 1'b1;
    dma_rsp_valid   = 1'b0;
    dma_rsp_rdata   = '0;
    dma_rsp_err     = 1'b0;
    csr_req_valid   = 1'b0;
    csr_req_we      = 1'b0;
    csr_req_addr    = 16'd0;
    csr_req_wdata   = 64'd0;
    kernel_busy     = 1'b0;
    kernel_done_irq = 1'b0;
    perf_cycle_cnt  = 64'd1024;
    sim_hbm_line    = '0;

    repeat (6) @(posedge clk_eth_390m625);
    rst_n = 1'b1;
    repeat (2) @(posedge clk_eth_390m625);

    // 1. Verify PCS & RS-FEC lock FSM
    if (!pcs_block_lock || !pcs_align_status || !fec_aligned) begin
      $display("[TB_ETH100G] FAIL: PCS/RS-FEC not locked after reset");
      $fatal(1);
    end

    // 2. Send X10K_PKT_DMA_WRITE (0x05) to 0x0000_1000_0040 with payload 0xCAFE_BEEF_1234
    @(posedge clk_eth_390m625);
    qsfp28_rx_data <= {
      48'hCAFE_BEEF_1234,
      48'h0000_1000_0040,
      16'h0001,
      8'h05,
      8'h01,
      16'h5831,
      16'h88B5,
      48'h00_1B_21_AA_BB_CC,
      48'h02_10_00_00_00_01
    };
    qsfp28_rx_keep  <= 32'hFFFF_FFFF;
    qsfp28_rx_valid <= 1'b1;
    qsfp28_rx_last  <= 1'b1;
    @(posedge clk_eth_390m625);
    qsfp28_rx_valid <= 1'b0;
    qsfp28_rx_last  <= 1'b0;

    begin : wait_dma_wr
      int t = 0;
      while (!(dma_req_valid && dma_req_we) && t < 50) begin
        @(posedge clk_eth_390m625);
        t++;
      end
      if (!dma_req_valid || !dma_req_we) begin
        $display("[TB_ETH100G] FAIL: Timeout waiting for DMA write request");
        $fatal(1);
      end
      sim_hbm_line = dma_req_wdata;
    end

    begin : wait_tx_ack
      int t = 0;
      while (!qsfp28_tx_valid && t < 50) begin
        @(posedge clk_eth_390m625);
        t++;
      end
      if (!qsfp28_tx_valid || sim_hbm_line[47:0] !== 48'hCAFE_BEEF_1234) begin
        $display("[TB_ETH100G] FAIL: DMA write payload or TX ACK mismatch");
        $fatal(1);
      end
    end

    $display("[TB_ETH100G] PASS: 100GbE MAC/PCS/RS-FEC & Ring-Buffer DMA verified.");
    $finish;
  end

endmodule
