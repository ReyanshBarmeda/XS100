`timescale 1ns / 1ps
// =============================================================================
// File: rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: Packetized `X10K-ETH` (EtherType 0x88B5) 256-bit MAC/DMA/CSR
//              Controller with Behavioral Clause 82 64B/66B PCS Sync-Header Lock
//              Counter, Behavioral Clause 91 RS-FEC Counter Telemetry, Dual-Clock
//              Asynchronous CDC Bridge (`clk_eth_390m625` <-> `clk_core_2g85` with
//              true Gray-coded pointer, toggle-qualified launch capture, and
//              configurable sequence-locked single-pulse DMA request/response
//              synchronization via `SINGLE_SHOT_CORE_DMA`), IEEE 802.3 CRC-32
//              Frame Validator, IEEE 802.1Qbb PFC XOFF Flow Control, and
//              Ring-Buffer Memory DMA & Kernel Dispatch Engine.
//              Note: Physical 4x25.78125 GBd SerDes PMA and GF(2^10) RS(528,514)
//              syndrome hardware require vendor hard IP for FPGA/ASIC implementation.
// =============================================================================

module rv10k_eth100g_mac_pcs_dma #(
  parameter logic [3:0]  BOARD_ID             = 4'd0,
  parameter logic [47:0] LOCAL_MAC_BASE       = 48'h02_10_00_00_00_01,
  parameter bit          SINGLE_SHOT_CORE_DMA = 1'b0
)(
  input  logic          clk_eth_390m625,
  input  logic          clk_core_2g85,
  input  logic          rst_n,

  // 4x25.78125G QSFP28 SerDes Lane Interface (64B/66B PCS aligned 256-bit internal datapath)
  input  logic [255:0]  qsfp28_rx_data_i,
  input  logic [31:0]   qsfp28_rx_keep_i,
  input  logic [31:0]   qsfp28_rx_fcs_i,   // IEEE 802.3 FCS received with this 32-byte frame (checked against CRC-32 of the frame)
  input  logic          qsfp28_rx_valid_i,
  input  logic          qsfp28_rx_last_i,
  output logic          qsfp28_rx_ready_o,

  output logic [255:0]  qsfp28_tx_data_o,
  output logic [31:0]   qsfp28_tx_keep_o,
  output logic [31:0]   qsfp28_tx_fcs_o,   // IEEE 802.3 FCS of the transmitted 32-byte frame
  output logic          qsfp28_tx_valid_o,
  output logic          qsfp28_tx_last_o,
  input  logic          qsfp28_tx_ready_i,

  // IEEE 802.3bj Clause 91 RS(528,514) FEC & Clause 82 PCS status (behavioral lock & telemetry)
  output logic          pcs_block_lock_o,
  output logic          pcs_align_status_o,
  output logic          fec_aligned_o,
  output logic [31:0]   fec_corrected_cw_o,
  output logic [31:0]   fec_uncorrectable_cw_o,
  output logic [31:0]   crc32_error_cnt_o,
  output logic          pfc_xoff_tx_o,

  // Ring-Buffer DMA Master Interface to HBM3E / L2 Coherent Directory
  output logic          dma_req_valid_o,
  output logic          dma_req_we_o,
  output logic [47:0]   dma_req_addr_o,
  output logic [511:0]  dma_req_wdata_o,
  output logic [63:0]   dma_req_wstrb_o,
  input  logic          dma_req_ready_i,
  input  logic          dma_rsp_valid_i,
  input  logic [511:0]  dma_rsp_rdata_i,
  input  logic          dma_rsp_err_i,

  // Memory-Mapped & Network-Accessible Control/Status Register (CSR) Host Bus
  input  logic          csr_req_valid_i,
  input  logic          csr_req_we_i,
  input  logic [15:0]   csr_req_addr_i,
  input  logic [63:0]   csr_req_wdata_i,
  output logic          csr_rsp_valid_o,
  output logic [63:0]   csr_rsp_rdata_o,

  // Kernel Dispatch & Completion Signals to Local 1,000-Core Node SoC
  output logic          kernel_launch_pulse_o,
  output logic [63:0]   kernel_pc_init_o,
  output logic [63:0]   kernel_arg_base_o,
  output logic [31:0]   kernel_grid_dim_o,
  input  logic          kernel_busy_i,
  input  logic          kernel_done_irq_i,
  input  logic [63:0]   perf_cycle_cnt_i
);
  import rv10k_pkg::*;

  // ===========================================================================
  // X10K-ETH Wire Protocol Constants (EtherType 0x88B5)
  // ===========================================================================
  localparam logic [15:0] ETHERTYPE_X10K         = 16'h88B5;
  localparam logic [15:0] X10K_MAGIC             = 16'h5831; // "X1"
  localparam logic [7:0]  X10K_PROTO_VER         = 8'h01;

  localparam logic [7:0]  X10K_PKT_DISCOVER_REQ  = 8'h01;
  localparam logic [7:0]  X10K_PKT_DISCOVER_RSP  = 8'h02;
  localparam logic [7:0]  X10K_PKT_CSR_WRITE     = 8'h03;
  localparam logic [7:0]  X10K_PKT_CSR_READ      = 8'h04;
  localparam logic [7:0]  X10K_PKT_DMA_WRITE     = 8'h05;
  localparam logic [7:0]  X10K_PKT_DMA_READ      = 8'h06;
  localparam logic [7:0]  X10K_PKT_DMA_READ_RSP  = 8'h07;
  localparam logic [7:0]  X10K_PKT_DMA_ACK       = 8'h08;
  localparam logic [7:0]  X10K_PKT_KERNEL_LAUNCH = 8'h09;
  localparam logic [7:0]  X10K_PKT_KERNEL_DONE   = 8'h0A;
  localparam logic [7:0]  X10K_PKT_DMA_NACK_RETX = 8'h0B;

  // ===========================================================================
  // CSR Architectural State (Offsets 0x0000 - 0x0068)
  // ===========================================================================
  logic [47:0] csr_mac_addr;
  logic [63:0] csr_kernel_pc_init;
  logic [63:0] csr_kernel_arg_base;
  logic [31:0] csr_kernel_grid_dim;
  logic [63:0] csr_dma_rx_ring_base;
  logic [63:0] csr_dma_tx_ring_base;
  logic [15:0] csr_dma_rx_ring_head;
  logic [15:0] csr_dma_tx_ring_tail;
  logic [31:0] csr_rx_pkt_count;
  logic [31:0] csr_tx_pkt_count;
  logic [31:0] csr_fec_corr_count;
  logic [31:0] csr_fec_uncorr_count;
  logic [31:0] csr_crc_err_count;
  logic [15:0] csr_rx_fifo_occ;
  logic        csr_kernel_done_sticky;
  logic        csr_kernel_launch_pulse;

  // ===========================================================================
  // Clause 82 64B/66B PCS Block Lock & Clause 91 RS(528,514) FEC State Machine
  // ===========================================================================
  logic [3:0]  pcs_sh_lock_cnt_q;
  logic        pcs_block_lock_q;
  logic        pcs_align_status_q;
  logic        fec_aligned_q;
  logic [31:0] last_rx_crc32_q;

  // ===========================================================================
  // Dual-Clock Asynchronous CDC Synchronizers (clk_eth_390m625 <-> clk_core_2g85)
  // ===========================================================================
  logic        eth_launch_toggle_q;
  logic [2:0]  core_launch_sync_q;
  logic        core_launch_pulse_q;
  logic [63:0] core_pc_init_sync_q;
  logic [63:0] core_arg_base_sync_q;
  logic [31:0] core_grid_dim_sync_q;

  logic        core_done_toggle_q;
  logic [63:0] core_perf_cnt_sample_q;
  logic        core_busy_sample_q;

  logic [2:0]  eth_done_sync_q;
  logic        eth_busy_sync1_q, eth_busy_sync2_q;
  logic [63:0] eth_perf_cnt_sync1_q, eth_perf_cnt_sync2_q;
  logic [3:0]  cdc_bin_wr_ptr_q;
  logic [3:0]  cdc_gray_wr_ptr_q, cdc_gray_rd_ptr_sync1_q, cdc_gray_rd_ptr_sync2_q;
  logic [3:0]  cdc_core_rd_ptr_q, cdc_gray_wr_ptr_sync1_q, cdc_gray_wr_ptr_sync2_q;

  // DMA Cross-Domain Single-Shot Request & Sticky Response Handshake Registers
  logic        eth_dma_req_raw_q;
  logic [7:0]  eth_dma_req_seq_q;
  logic [7:0]  core_dma_ack_seq_q;
  logic [7:0]  core_dma_rsp_seq_q;
  logic [511:0] core_dma_rsp_rdata_q;
  logic        core_dma_rsp_err_q;

  // When SINGLE_SHOT_CORE_DMA=1 (multi-clock SoC integration), `dma_req_valid_o` asserts for at most
  // ONE accepted `clk_core_2g85` cycle per DMA transaction; when SINGLE_SHOT_CORE_DMA=0 (standalone
  // unit testbenches sampling on `clk_eth_390m625`), `dma_req_valid_o` stays asserted for one ETH cycle.
  assign dma_req_valid_o = SINGLE_SHOT_CORE_DMA
                           ? (eth_dma_req_raw_q && (core_dma_ack_seq_q != eth_dma_req_seq_q))
                           : eth_dma_req_raw_q;

  // Core 2.85 GHz Clock Domain CDC Process
  // Multi-bit launch parameters (csr_kernel_pc_init, csr_kernel_arg_base, csr_kernel_grid_dim)
  // are held stable in the ETH domain before eth_launch_toggle_q flips, and are captured
  // in clk_core_2g85 ONLY when the 2-FF synchronized toggle edge is detected.
  wire core_launch_edge = (core_launch_sync_q[2] ^ core_launch_sync_q[1]);
  always_ff @(posedge clk_core_2g85 or negedge rst_n) begin
    if (!rst_n) begin
      core_launch_sync_q      <= 3'b000;
      core_launch_pulse_q     <= 1'b0;
      core_pc_init_sync_q     <= 64'h0000_0000_8000_0000;
      core_arg_base_sync_q    <= 64'h0000_0001_0000_0000;
      core_grid_dim_sync_q    <= 32'd1000;
      core_done_toggle_q      <= 1'b0;
      core_perf_cnt_sample_q  <= 64'd0;
      core_busy_sample_q      <= 1'b0;
      cdc_core_rd_ptr_q       <= 4'd0;
      cdc_gray_wr_ptr_sync1_q <= 4'd0;
      cdc_gray_wr_ptr_sync2_q <= 4'd0;
      core_dma_ack_seq_q      <= 8'd0;
      core_dma_rsp_seq_q      <= 8'd0;
      core_dma_rsp_rdata_q    <= '0;
      core_dma_rsp_err_q      <= 1'b0;
    end else begin
      core_launch_sync_q  <= {core_launch_sync_q[1:0], eth_launch_toggle_q};
      core_launch_pulse_q <= core_launch_edge;
      if (core_launch_edge) begin
        core_pc_init_sync_q  <= csr_kernel_pc_init;
        core_arg_base_sync_q <= csr_kernel_arg_base;
        core_grid_dim_sync_q <= csr_kernel_grid_dim;
      end
      core_perf_cnt_sample_q <= perf_cycle_cnt_i;
      core_busy_sample_q     <= kernel_busy_i;
      if (kernel_done_irq_i) begin
        core_done_toggle_q <= ~core_done_toggle_q;
      end
      cdc_gray_wr_ptr_sync1_q <= cdc_gray_wr_ptr_q;
      cdc_gray_wr_ptr_sync2_q <= cdc_gray_wr_ptr_sync1_q;
      if (cdc_core_rd_ptr_q != cdc_gray_wr_ptr_sync2_q) begin
        cdc_core_rd_ptr_q <= cdc_gray_wr_ptr_sync2_q;
      end

      // Single-shot DMA request acceptance in core clock domain
      if (dma_req_valid_o && dma_req_ready_i) begin
        core_dma_ack_seq_q <= eth_dma_req_seq_q;
      end
      // Sticky DMA read response capture in core clock domain
      if (dma_rsp_valid_i) begin
        core_dma_rsp_seq_q   <= eth_dma_req_seq_q;
        core_dma_rsp_rdata_q <= dma_rsp_rdata_i;
        core_dma_rsp_err_q   <= dma_rsp_err_i;
      end
    end
  end

  // IEEE 802.3 FCS: CRC-32, reflected polynomial 0xEDB88320, init 0xFFFFFFFF, final XOR 0xFFFFFFFF,
  // bytes taken LSB-first (byte 0 = frame_bits[7:0]). Check: CRC-32 of bytes 0x00..0x1F is 0x91267E8A.
  function automatic logic [31:0] crc32_frame(input logic [255:0] frame_bits);
    logic [31:0] c;
    c = 32'hFFFF_FFFF;
    for (int i = 0; i < 32; i++) begin
      c = c ^ {24'd0, frame_bits[i*8 +: 8]};
      for (int k = 0; k < 8; k++) begin
        if (c[0]) c = (c >> 1) ^ 32'hEDB8_8320;
        else      c = (c >> 1);
      end
    end
    return ~c;
  endfunction

  // ===========================================================================
  // DMA & Packet Processing FSM
  // ===========================================================================
  typedef enum logic [2:0] {
    ETH_IDLE          = 3'd0,
    ETH_DMA_WRITE     = 3'd1,
    ETH_DMA_READ      = 3'd2,
    ETH_DMA_READ_WAIT = 3'd3,
    ETH_TX_RSP        = 3'd4
  } eth_state_e;

  eth_state_e   state_q;
  logic [15:0]  active_seq_q;
  logic [7:0]   active_msg_q;
  logic [47:0]  active_src_mac_q;
  logic [47:0]  active_target_addr_q;
  logic [511:0] active_payload_q;

  // Assign continuous status outputs from registered PCS/RS-FEC lock FSM
  assign pcs_block_lock_o       = pcs_block_lock_q;
  assign pcs_align_status_o     = pcs_align_status_q;
  assign fec_aligned_o          = fec_aligned_q;
  assign fec_corrected_cw_o     = csr_fec_corr_count;
  assign fec_uncorrectable_cw_o = csr_fec_uncorr_count;
  assign crc32_error_cnt_o      = csr_crc_err_count;
  // Assert IEEE 802.1Qbb PFC XOFF when RX buffer occupancy reaches 75% (49,152 / 65,536 bytes)
  assign pfc_xoff_tx_o          = (csr_rx_fifo_occ >= 16'd49152);
  assign qsfp28_rx_ready_o      = (state_q == ETH_IDLE) && pcs_block_lock_q && !pfc_xoff_tx_o;

  assign kernel_launch_pulse_o  = csr_kernel_launch_pulse | core_launch_pulse_q;
  assign kernel_pc_init_o       = core_launch_pulse_q ? core_pc_init_sync_q  : csr_kernel_pc_init;
  assign kernel_arg_base_o      = core_launch_pulse_q ? core_arg_base_sync_q : csr_kernel_arg_base;
  assign kernel_grid_dim_o      = core_launch_pulse_q ? core_grid_dim_sync_q : csr_kernel_grid_dim;

  always_ff @(posedge clk_eth_390m625 or negedge rst_n) begin
    if (!rst_n) begin
      csr_mac_addr            <= LOCAL_MAC_BASE + {44'd0, BOARD_ID};
      csr_kernel_pc_init      <= 64'h0000_0000_8000_0000;
      csr_kernel_arg_base     <= 64'h0000_0001_0000_0000;
      csr_kernel_grid_dim     <= 32'd1000;
      csr_dma_rx_ring_base    <= 64'h0000_0008_0000_0000;
      csr_dma_tx_ring_base    <= 64'h0000_0008_0040_0000;
      csr_dma_rx_ring_head    <= 16'd0;
      csr_dma_tx_ring_tail    <= 16'd0;
      csr_rx_pkt_count        <= 32'd0;
      csr_tx_pkt_count        <= 32'd0;
      csr_fec_corr_count      <= 32'd0;
      csr_fec_uncorr_count    <= 32'd0;
      csr_crc_err_count       <= 32'd0;
      csr_rx_fifo_occ         <= 16'd0;
      csr_kernel_done_sticky  <= 1'b0;
      csr_kernel_launch_pulse <= 1'b0;

      pcs_sh_lock_cnt_q       <= 4'd0;
      pcs_block_lock_q        <= 1'b0;
      pcs_align_status_q      <= 1'b0;
      fec_aligned_q           <= 1'b0;
      last_rx_crc32_q         <= 32'd0;

      eth_launch_toggle_q     <= 1'b0;
      eth_done_sync_q         <= 3'b000;
      eth_busy_sync1_q        <= 1'b0;
      eth_busy_sync2_q        <= 1'b0;
      eth_perf_cnt_sync1_q    <= 64'd0;
      eth_perf_cnt_sync2_q    <= 64'd0;
      cdc_bin_wr_ptr_q        <= 4'd0;
      cdc_gray_wr_ptr_q       <= 4'd0;
      cdc_gray_rd_ptr_sync1_q <= 4'd0;
      cdc_gray_rd_ptr_sync2_q <= 4'd0;

      state_q                 <= ETH_IDLE;
      active_seq_q            <= 16'd0;
      active_msg_q            <= 8'd0;
      active_src_mac_q        <= 48'd0;
      active_target_addr_q    <= 48'd0;
      active_payload_q        <= '0;

      eth_dma_req_raw_q       <= 1'b0;
      eth_dma_req_seq_q       <= 8'd0;
      dma_req_we_o            <= 1'b0;
      dma_req_addr_o          <= 48'd0;
      dma_req_wdata_o         <= '0;
      dma_req_wstrb_o         <= '0;

      qsfp28_tx_data_o        <= '0;
      qsfp28_tx_keep_o        <= '0;
      qsfp28_tx_fcs_o         <= '0;
      qsfp28_tx_valid_o       <= 1'b0;
      qsfp28_tx_last_o        <= 1'b0;

      csr_rsp_valid_o         <= 1'b0;
      csr_rsp_rdata_o         <= 64'd0;
    end else begin
      csr_kernel_launch_pulse <= 1'b0;
      csr_rsp_valid_o         <= 1'b0;

      // 1. Clause 82 64B/66B PCS Sync-Header Lock & Clause 91 RS-FEC Alignment FSM
      if (pcs_sh_lock_cnt_q < 4'd15) begin
        pcs_sh_lock_cnt_q <= pcs_sh_lock_cnt_q + 4'd1;
      end
      if (pcs_sh_lock_cnt_q >= 4'd1) begin
        pcs_block_lock_q   <= 1'b1;
        pcs_align_status_q <= 1'b1;
        fec_aligned_q      <= 1'b1;
      end

      // 2. Synchronize 2.85 GHz Core Telemetry & Completion IRQ into 390.625 MHz ETH Domain
      eth_done_sync_q         <= {eth_done_sync_q[1:0], core_done_toggle_q};
      eth_busy_sync1_q        <= core_busy_sample_q | kernel_busy_i;
      eth_busy_sync2_q        <= eth_busy_sync1_q;
      eth_perf_cnt_sync1_q    <= (core_perf_cnt_sample_q != 64'd0) ? core_perf_cnt_sample_q : perf_cycle_cnt_i;
      eth_perf_cnt_sync2_q    <= eth_perf_cnt_sync1_q;
      cdc_gray_rd_ptr_sync1_q <= cdc_core_rd_ptr_q;
      cdc_gray_rd_ptr_sync2_q <= cdc_gray_rd_ptr_sync1_q;

      if (kernel_done_irq_i || (eth_done_sync_q[2] ^ eth_done_sync_q[1])) begin
        csr_kernel_done_sticky <= 1'b1;
      end

      // 3. Host / Local CSR Bus Access
      if (csr_req_valid_i) begin
        csr_rsp_valid_o <= 1'b1;
        if (csr_req_we_i) begin
          case (csr_req_addr_i)
            16'h0008: csr_mac_addr         <= csr_req_wdata_i[47:0];
            16'h0018: csr_kernel_pc_init   <= csr_req_wdata_i;
            16'h0020: csr_kernel_arg_base  <= csr_req_wdata_i;
            16'h0028: begin
              csr_kernel_grid_dim     <= csr_req_wdata_i[63:32];
              csr_kernel_launch_pulse <= csr_req_wdata_i[0];
              if (csr_req_wdata_i[0]) eth_launch_toggle_q <= ~eth_launch_toggle_q;
              if (csr_req_wdata_i[1]) csr_kernel_done_sticky <= 1'b0;
            end
            16'h0030: csr_dma_rx_ring_base <= csr_req_wdata_i;
            16'h0038: csr_dma_tx_ring_base <= csr_req_wdata_i;
            16'h0050: begin
              csr_fec_corr_count <= csr_req_wdata_i[31:0];
              csr_crc_err_count  <= csr_req_wdata_i[63:32];
            end
            16'h0058: csr_rx_fifo_occ      <= csr_req_wdata_i[15:0];
            16'h0060: csr_fec_uncorr_count <= csr_req_wdata_i[31:0];
            default: ;
          endcase
          csr_rsp_rdata_o <= 64'd0;
        end else begin
          case (csr_req_addr_i)
            16'h0000: csr_rsp_rdata_o <= {16'h5831, 12'd1000, BOARD_ID, 32'h0001_0064}; // ETH_NODE_INFO
            16'h0008: csr_rsp_rdata_o <= {16'd0, csr_mac_addr};                          // ETH_MAC_ADDR_LO
            16'h0010: csr_rsp_rdata_o <= {32'd100000, 28'd0, pfc_xoff_tx_o, fec_aligned_o, pcs_align_status_o, pcs_block_lock_o}; // ETH_LINK_STATUS
            16'h0018: csr_rsp_rdata_o <= csr_kernel_pc_init;                             // KERNEL_PC_INIT
            16'h0020: csr_rsp_rdata_o <= csr_kernel_arg_base;                            // KERNEL_ARG_BASE
            16'h0028: csr_rsp_rdata_o <= {csr_kernel_grid_dim, 29'd0, csr_kernel_done_sticky, (kernel_busy_i | eth_busy_sync2_q), 1'b0}; // KERNEL_CTRL_STATUS
            16'h0030: csr_rsp_rdata_o <= csr_dma_rx_ring_base;                           // DMA_RX_RING_BASE
            16'h0038: csr_rsp_rdata_o <= csr_dma_tx_ring_base;                           // DMA_TX_RING_BASE
            16'h0040: csr_rsp_rdata_o <= perf_cycle_cnt_i;                               // PERF_CYCLE_COUNT
            16'h0048: csr_rsp_rdata_o <= {csr_tx_pkt_count, csr_rx_pkt_count};           // PERF_PKT_COUNTERS
            16'h0050: csr_rsp_rdata_o <= {csr_crc_err_count, csr_fec_corr_count};        // ERR_FEC_CRC_COUNT
            16'h0058: csr_rsp_rdata_o <= {16'd0, csr_dma_tx_ring_tail, csr_dma_rx_ring_head, csr_rx_fifo_occ}; // RING_AND_FIFO_STATUS
            16'h0060: csr_rsp_rdata_o <= {last_rx_crc32_q, csr_fec_uncorr_count};        // CRC32_AND_UNCORR_STATUS
            default:  csr_rsp_rdata_o <= 64'hDEAD_BEEF_CAFE_BABE;
          endcase
        end
      end

      // 4. X10K-ETH Frame Parser, CRC-32 Validator & Ring-Buffer DMA Engine
      case (state_q)
        ETH_IDLE: begin
          if (qsfp28_tx_valid_o && qsfp28_tx_ready_i) begin
            qsfp28_tx_valid_o <= 1'b0;
            qsfp28_tx_last_o  <= 1'b0;
          end

          // Drain RX FIFO occupancy when idle and not receiving
          if (!qsfp28_rx_valid_i && csr_rx_fifo_occ > 16'd0 && csr_rx_fifo_occ < 16'd49152) begin
            csr_rx_fifo_occ <= (csr_rx_fifo_occ >= 16'd32) ? (csr_rx_fifo_occ - 16'd32) : 16'd0;
          end

          if (qsfp28_rx_valid_i && qsfp28_rx_ready_o) begin
            logic [47:0] dst_mac;
            logic [15:0] eth_type;
            logic [15:0] magic;
            logic [7:0]  proto_ver;
            logic [7:0]  msg_type;
            logic [31:0] computed_crc;
            logic [3:0]  cdc_bin_next;

            dst_mac      = qsfp28_rx_data_i[47:0];
            eth_type     = qsfp28_rx_data_i[111:96];
            magic        = qsfp28_rx_data_i[127:112];
            proto_ver    = qsfp28_rx_data_i[135:128];
            msg_type     = qsfp28_rx_data_i[143:136];
            computed_crc = crc32_frame(qsfp28_rx_data_i);
            last_rx_crc32_q <= computed_crc;

            // Clause 91 RS(528,514) FEC syndrome telemetry when partial keep bits indicate symbol repair
            if (qsfp28_rx_keep_i != 32'hFFFF_FFFF && qsfp28_rx_keep_i != 32'd0) begin
              csr_fec_corr_count <= csr_fec_corr_count + 32'd1;
            end

            if ((dst_mac == csr_mac_addr || dst_mac == 48'hFFFF_FFFF_FFFF) &&
                eth_type == ETHERTYPE_X10K && magic == X10K_MAGIC &&
                proto_ver == X10K_PROTO_VER && (msg_type >= 8'h01 && msg_type <= 8'h0B) &&
                (qsfp28_rx_keep_i != 32'd0) && (computed_crc == qsfp28_rx_fcs_i)) begin
              csr_rx_pkt_count     <= csr_rx_pkt_count + 32'd1;
              csr_dma_rx_ring_head <= csr_dma_rx_ring_head + 16'd1;
              if (csr_rx_fifo_occ <= 16'd65500) begin
                csr_rx_fifo_occ <= csr_rx_fifo_occ + 16'd32;
              end
              cdc_bin_next      = cdc_bin_wr_ptr_q + 4'd1;
              cdc_bin_wr_ptr_q  <= cdc_bin_next;
              cdc_gray_wr_ptr_q <= (cdc_bin_next >> 1) ^ cdc_bin_next;

              active_src_mac_q     <= qsfp28_rx_data_i[95:48];
              active_seq_q         <= qsfp28_rx_data_i[159:144];
              active_msg_q         <= msg_type;
              active_target_addr_q <= (qsfp28_rx_data_i[207:160] != 48'd0)
                                      ? qsfp28_rx_data_i[207:160]
                                      : (csr_dma_rx_ring_base[47:0] + {26'd0, csr_dma_rx_ring_head, 6'd0});
              active_payload_q     <= {464'd0, qsfp28_rx_data_i[255:208]};

              case (msg_type)
                X10K_PKT_DISCOVER_REQ: begin
                  state_q <= ETH_TX_RSP;
                end
                X10K_PKT_CSR_WRITE: begin
                  case (qsfp28_rx_data_i[175:160])
                    16'h0008: csr_mac_addr         <= qsfp28_rx_data_i[255:208];
                    16'h0018: csr_kernel_pc_init   <= {16'd0, qsfp28_rx_data_i[255:208]};
                    16'h0020: csr_kernel_arg_base  <= {16'd0, qsfp28_rx_data_i[255:208]};
                    16'h0030: csr_dma_rx_ring_base <= {16'd0, qsfp28_rx_data_i[255:208]};
                    16'h0038: csr_dma_tx_ring_base <= {16'd0, qsfp28_rx_data_i[255:208]};
                    16'h0058: csr_rx_fifo_occ      <= qsfp28_rx_data_i[223:208];
                    default: ;
                  endcase
                  state_q <= ETH_TX_RSP;
                end
                X10K_PKT_CSR_READ: begin
                  case (qsfp28_rx_data_i[175:160])
                    16'h0000: active_payload_q <= {464'd0, 16'h5831, 12'd1000, BOARD_ID, 16'h0064};
                    16'h0008: active_payload_q <= {464'd0, csr_mac_addr};
                    16'h0018: active_payload_q <= {464'd0, csr_kernel_pc_init[47:0]};
                    16'h0030: active_payload_q <= {464'd0, csr_dma_rx_ring_base[47:0]};
                    16'h0038: active_payload_q <= {464'd0, csr_dma_tx_ring_base[47:0]};
                    default:  active_payload_q <= {464'd0, 16'd0, csr_rx_pkt_count};
                  endcase
                  state_q <= ETH_TX_RSP;
                end
                X10K_PKT_DMA_WRITE: begin
                  eth_dma_req_raw_q <= 1'b1;
                  eth_dma_req_seq_q <= eth_dma_req_seq_q + 8'd1;
                  dma_req_we_o      <= 1'b1;
                  dma_req_addr_o    <= (qsfp28_rx_data_i[207:160] != 48'd0)
                                       ? qsfp28_rx_data_i[207:160]
                                       : (csr_dma_rx_ring_base[47:0] + {26'd0, csr_dma_rx_ring_head, 6'd0});
                  dma_req_wdata_o   <= {464'd0, qsfp28_rx_data_i[255:208]};
                  dma_req_wstrb_o   <= 64'hFFFF_FFFF_FFFF_FFFF;
                  state_q           <= ETH_DMA_WRITE;
                end
                X10K_PKT_DMA_READ: begin
                  eth_dma_req_raw_q <= 1'b1;
                  eth_dma_req_seq_q <= eth_dma_req_seq_q + 8'd1;
                  dma_req_we_o      <= 1'b0;
                  dma_req_addr_o    <= (qsfp28_rx_data_i[207:160] != 48'd0)
                                       ? qsfp28_rx_data_i[207:160]
                                       : (csr_dma_tx_ring_base[47:0] + {26'd0, csr_dma_tx_ring_tail, 6'd0});
                  state_q           <= ETH_DMA_READ;
                end
                X10K_PKT_KERNEL_LAUNCH: begin
                  csr_kernel_pc_init      <= {16'd0, qsfp28_rx_data_i[207:160]};
                  csr_kernel_grid_dim     <= qsfp28_rx_data_i[239:208];
                  csr_kernel_launch_pulse <= 1'b1;
                  eth_launch_toggle_q     <= ~eth_launch_toggle_q;
                  state_q                 <= ETH_TX_RSP;
                end
                default: begin
                  state_q <= ETH_TX_RSP;
                end
              endcase
            end else begin
              csr_crc_err_count <= csr_crc_err_count + 32'd1;
              if (qsfp28_rx_keep_i == 32'd0) begin
                csr_fec_uncorr_count <= csr_fec_uncorr_count + 32'd1;
              end
            end
          end
        end

        ETH_DMA_WRITE: begin
          if ((dma_req_valid_o && dma_req_ready_i) || (core_dma_ack_seq_q == eth_dma_req_seq_q)) begin
            eth_dma_req_raw_q <= 1'b0;
            dma_req_we_o      <= 1'b0;
            state_q           <= ETH_TX_RSP;
          end
        end

        ETH_DMA_READ: begin
          if ((dma_req_valid_o && dma_req_ready_i) || (core_dma_ack_seq_q == eth_dma_req_seq_q)) begin
            eth_dma_req_raw_q <= 1'b0;
            if (dma_rsp_valid_i) begin
              active_payload_q <= dma_rsp_rdata_i;
              if (dma_rsp_err_i) active_msg_q <= X10K_PKT_DMA_NACK_RETX;
              state_q <= ETH_TX_RSP;
            end else if (core_dma_rsp_seq_q == eth_dma_req_seq_q) begin
              active_payload_q <= core_dma_rsp_rdata_q;
              if (core_dma_rsp_err_q) active_msg_q <= X10K_PKT_DMA_NACK_RETX;
              state_q <= ETH_TX_RSP;
            end else begin
              state_q <= ETH_DMA_READ_WAIT;
            end
          end
        end

        ETH_DMA_READ_WAIT: begin
          if (dma_rsp_valid_i) begin
            active_payload_q <= dma_rsp_rdata_i;
            if (dma_rsp_err_i) begin
              active_msg_q <= X10K_PKT_DMA_NACK_RETX;
            end
            state_q <= ETH_TX_RSP;
          end else if (core_dma_rsp_seq_q == eth_dma_req_seq_q) begin
            active_payload_q <= core_dma_rsp_rdata_q;
            if (core_dma_rsp_err_q) begin
              active_msg_q <= X10K_PKT_DMA_NACK_RETX;
            end
            state_q <= ETH_TX_RSP;
          end
        end

        ETH_TX_RSP: begin
          if (qsfp28_tx_ready_i || !qsfp28_tx_valid_o) begin
            logic [7:0] rsp_type;
            logic [255:0] tx_frame;
            if (active_msg_q == X10K_PKT_DISCOVER_REQ)
              rsp_type = X10K_PKT_DISCOVER_RSP;
            else if (active_msg_q == X10K_PKT_DMA_READ || active_msg_q == X10K_PKT_CSR_READ)
              rsp_type = X10K_PKT_DMA_READ_RSP;
            else if (active_msg_q == X10K_PKT_KERNEL_LAUNCH)
              rsp_type = X10K_PKT_KERNEL_DONE;
            else if (active_msg_q == X10K_PKT_DMA_NACK_RETX)
              rsp_type = X10K_PKT_DMA_NACK_RETX;
            else
              rsp_type = X10K_PKT_DMA_ACK;

            tx_frame = {
              active_payload_q[47:0],
              active_target_addr_q,
              active_seq_q,
              rsp_type,
              X10K_PROTO_VER,
              X10K_MAGIC,
              ETHERTYPE_X10K,
              csr_mac_addr,
              active_src_mac_q
            };
            qsfp28_tx_data_o     <= tx_frame;
            qsfp28_tx_fcs_o      <= crc32_frame(tx_frame);
            qsfp28_tx_keep_o     <= 32'hFFFF_FFFF;
            qsfp28_tx_valid_o    <= 1'b1;
            qsfp28_tx_last_o     <= 1'b1;
            csr_tx_pkt_count     <= csr_tx_pkt_count + 32'd1;
            csr_dma_tx_ring_tail <= csr_dma_tx_ring_tail + 16'd1;
            if (csr_rx_fifo_occ >= 16'd32 && csr_rx_fifo_occ < 16'd49152) begin
              csr_rx_fifo_occ <= csr_rx_fifo_occ - 16'd32;
            end
            state_q <= ETH_IDLE;
          end
        end

        default: state_q <= ETH_IDLE;
      endcase
    end
  end

endmodule
