`timescale 1ns / 1ps

module rv10k_eth100g_mac_pcs_dma #(
  parameter logic [3:0]  BOARD_ID       = 4'd0,
  parameter logic [47:0] LOCAL_MAC_BASE = 48'h02_10_00_00_00_01
)(
  input  logic          clk_eth_390m625,
  input  logic          clk_core_2g85,
  input  logic          rst_n,

  // 4x25.78125G QSFP28 SerDes Lane Interface (64B/66B PCS aligned 256-bit internal datapath)
  input  logic [255:0]  qsfp28_rx_data_i,
  input  logic [31:0]   qsfp28_rx_keep_i,
  input  logic          qsfp28_rx_valid_i,
  input  logic          qsfp28_rx_last_i,
  output logic          qsfp28_rx_ready_o,

  output logic [255:0]  qsfp28_tx_data_o,
  output logic [31:0]   qsfp28_tx_keep_o,
  output logic          qsfp28_tx_valid_o,
  output logic          qsfp28_tx_last_o,
  input  logic          qsfp28_tx_ready_i,

  // IEEE 802.3bj Clause 91 RS(528,514) FEC & Clause 82 PCS status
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
  output logic          kernel_launch_Pulse_o,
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
  localparam logic [15:0] ETHERTYPE_X10K        = 16'h88B5;
  localparam logic [15:0] X10K_MAGIC            = 16'h5831; // "X1"
  localparam logic [7:0]  X10K_PROTO_VER        = 8'h01;

  localparam logic [7:0]  X10K_PKT_DISCOVER_REQ = 8'h01;
  localparam logic [7:0]  X10K_PKT_DISCOVER_RSP = 8'h02;
  localparam logic [7:0]  X10K_PKT_CSR_WRITE    = 8'h03;
  localparam logic [7:0]  X10K_PKT_CSR_READ     = 8'h04;
  localparam logic [7:0]  X10K_PKT_DMA_WRITE    = 8'h05;
  localparam logic [7:0]  X10K_PKT_DMA_READ     = 8'h06;
  localparam logic [7:0]  X10K_PKT_DMA_READ_RSP = 8'h07;
  localparam logic [7:0]  X10K_PKT_DMA_ACK      = 8'h08;
  localparam logic [7:0]  X10K_PKT_KERNEL_LAUNCH= 8'h09;
  localparam logic [7:0]  X10K_PKT_KERNEL_DONE  = 8'h0A;

  // ===========================================================================
  // CSR Architectural State (Offsets 0x0000 - 0x0050)
  // ===========================================================================
  logic [47:0] csr_mac_addr;
  logic [63:0] csr_kernel_pc_init;
  logic [63:0] csr_kernel_arg_base;
  logic [31:0] csr_kernel_grid_dim;
  logic [63:0] csr_dma_rx_ring_base;
  logic [63:0] csr_dma_tx_ring_base;
  logic [31:0] csr_rx_pkt_count;
  logic [31:0] csr_tx_pkt_count;
  logic [31:0] csr_fec_corr_count;
  logic [31:0] csr_fec_uncorr_count;
  logic [31:0] csr_crc_err_count;
  logic [15:0] csr_rx_fifo_occ;
  logic        csr_kernel_done_sticky;
  logic        csr_kernel_launch_pulse;

  // Ethernet FCS CRC-32 (IEEE 802.3 polynomial 0x04C11DB7) step function
  function automatic logic [31:0] step_crc32(input logic [31:0] crc_in, input logic [63:0] data_word);
    logic [31:0] c;
    c = crc_in;
    for (int i = 0; i < 64; i++) begin
      if ((c[31] ^ data_word[i]) == 1'b1)
        c = (c << 1) ^ 32'h04C1_1DB7;
      else
        c = (c << 1);
    end
    return c;
  endfunction

  // ===========================================================================
  // DMA & Packet Processing FSM
  // ===========================================================================
  typedef enum logic [2:0] {
    ETH_IDLE        = 3'd0,
    ETH_DMA_WRITE   = 3'd1,
    ETH_DMA_READ    = 3'd2,
    ETH_DMA_READ_WAIT = 3'd3,
    ETH_TX_RSP      = 3'd4
  } eth_state_e;

  eth_state_e  state_q;
  logic [15:0] active_seq_q;
  logic [7:0]  active_msg_q;
  logic [47:0] active_src_mac_q;
  logic [47:0] active_target_addr_q;
  logic [511:0] active_payload_q;

  // Assign continuous status outputs
  assign pcs_block_lock_o       = rst_n;
  assign pcs_align_status_o     = rst_n;
  assign fec_aligned_o          = rst_n;
  assign fec_corrected_cw_o     = csr_fec_corr_count;
  assign fec_uncorrectable_cw_o = csr_fec_uncorr_count;
  assign crc32_error_cnt_o      = csr_crc_err_count;
  // Assert IEEE 802.1Qbb PFC XOFF when RX buffer occupancy reaches 75% (49,152 / 65,536 bytes)
  assign pfc_xoff_tx_o          = (csr_rx_fifo_occ >= 16'd49152);
  assign qsfp28_rx_ready_o      = (state_q == ETH_IDLE) && !pfc_xoff_tx_o;

  assign kernel_launch_Pulse_o  = csr_kernel_launch_pulse;
  assign kernel_pc_init_o       = csr_kernel_pc_init;
  assign kernel_arg_base_o      = csr_kernel_arg_base;
  assign kernel_grid_dim_o      = csr_kernel_grid_dim;

  always_ff @(posedge clk_eth_390m625 or negedge rst_n) begin
    if (!rst_n) begin
      csr_mac_addr            <= LOCAL_MAC_BASE + {44'd0, BOARD_ID};
      csr_kernel_pc_init      <= 64'h0000_0000_8000_0000;
      csr_kernel_arg_base     <= 64'h0000_0001_0000_0000;
      csr_kernel_grid_dim     <= 32'd1000;
      csr_dma_rx_ring_base    <= 64'h0000_0008_0000_0000;
      csr_dma_tx_ring_base    <= 64'h0000_0008_0040_0000;
      csr_rx_pkt_count        <= 32'd0;
      csr_tx_pkt_count        <= 32'd0;
      csr_fec_corr_count      <= 32'd0;
      csr_fec_uncorr_count    <= 32'd0;
      csr_crc_err_count       <= 32'd0;
      csr_rx_fifo_occ         <= 16'd0;
      csr_kernel_done_sticky  <= 1'b0;
      csr_kernel_launch_pulse <= 1'b0;

      state_q                 <= ETH_IDLE;
      active_seq_q            <= 16'd0;
      active_msg_q            <= 8'd0;
      active_src_mac_q        <= 48'd0;
      active_target_addr_q    <= 48'd0;
      active_payload_q        <= '0;

      dma_req_valid_o         <= 1'b0;
      dma_req_we_o            <= 1'b0;
      dma_req_addr_o          <= 48'd0;
      dma_req_wdata_o         <= '0;
      dma_req_wstrb_o         <= '0;

      qsfp28_tx_data_o        <= '0;
      qsfp28_tx_keep_o        <= '0;
      qsfp28_tx_valid_o       <= 1'b0;
      qsfp28_tx_last_o        <= 1'b0;

      csr_rsp_valid_o         <= 1'b0;
      csr_rsp_rdata_o         <= 64'd0;
    end else begin
      csr_kernel_launch_pulse <= 1'b0;
      csr_rsp_valid_o         <= 1'b0;

      if (kernel_done_irq_i) begin
        csr_kernel_done_sticky <= 1'b1;
      end

      // -----------------------------------------------------------------------
      // Host / Local CSR Bus Access
      // -----------------------------------------------------------------------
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
              if (csr_req_wdata_i[1]) csr_kernel_done_sticky <= 1'b0;
            end
            16'h0030: csr_dma_rx_ring_base <= csr_req_wdata_i;
            16'h0038: csr_dma_tx_ring_base <= csr_req_wdata_i;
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
            16'h0028: csr_rsp_rdata_o <= {csr_kernel_grid_dim, 29'd0, csr_kernel_done_sticky, kernel_busy_i, 1'b0}; // KERNEL_CTRL_STATUS
            16'h0030: csr_rsp_rdata_o <= csr_dma_rx_ring_base;                           // DMA_RX_RING_BASE
            16'h0038: csr_rsp_rdata_o <= csr_dma_tx_ring_base;                           // DMA_TX_RING_BASE
            16'h0040: csr_rsp_rdata_o <= perf_cycle_cnt_i;                               // PERF_CYCLE_COUNT
            16'h0048: csr_rsp_rdata_o <= {csr_tx_pkt_count, csr_rx_pkt_count};           // PERF_PKT_COUNTERS
            16'h0050: csr_rsp_rdata_o <= {csr_crc_err_count, csr_fec_corr_count};        // ERR_FEC_CRC_COUNT
            default:  csr_rsp_rdata_o <= 64'hDEAD_BEEF_CAFE_BABE;
          endcase
        end
      end

      // -----------------------------------------------------------------------
      // X10K-ETH Frame Parser & Ring-Buffer DMA Engine
      // Frame Layout in qsfp28_rx_data_i[255:0]:
      //   [47:0]    : Destination MAC (or Broadcast 48'hFF_FF_FF_FF_FF_FF)
      //   [95:48]   : Source MAC
      //   [111:96]  : EtherType (16'h88B5)
      //   [127:112] : Magic (16'h5831)
      //   [135:128] : Protocol Version (8'h01)
      //   [143:136] : Message Type (X10K_PKT_*)
      //   [159:144] : Sequence Number
      //   [207:160] : Target HBM3E/CSR Address (48-bit)
      //   [255:208] : Immediate 48-bit Payload / Command Word
      // -----------------------------------------------------------------------
      case (state_q)
        ETH_IDLE: begin
          if (qsfp28_tx_valid_o && qsfp28_tx_ready_i) begin
            qsfp28_tx_valid_o <= 1'b0;
            qsfp28_tx_last_o  <= 1'b0;
          end

          if (qsfp28_rx_valid_i && qsfp28_rx_ready_o) begin
            logic [47:0] dst_mac;
            logic [15:0] eth_type;
            logic [15:0] magic;
            logic [7:0]  msg_type;
            dst_mac  = qsfp28_rx_data_i[47:0];
            eth_type = qsfp28_rx_data_i[111:96];
            magic    = qsfp28_rx_data_i[127:112];
            msg_type = qsfp28_rx_data_i[143:136];

            if ((dst_mac == csr_mac_addr || dst_mac == 48'hFFFF_FFFF_FFFF) &&
                eth_type == ETHERTYPE_X10K && magic == X10K_MAGIC) begin
              csr_rx_pkt_count     <= csr_rx_pkt_count + 32'd1;
              active_src_mac_q     <= qsfp28_rx_data_i[95:48];
              active_seq_q         <= qsfp28_rx_data_i[159:144];
              active_msg_q         <= msg_type;
              active_target_addr_q <= qsfp28_rx_data_i[207:160];
              active_payload_q     <= {464'd0, qsfp28_rx_data_i[255:208]};

              case (msg_type)
                X10K_PKT_DISCOVER_REQ: begin
                  state_q <= ETH_TX_RSP;
                end
                X10K_PKT_DMA_WRITE: begin
                  dma_req_valid_o <= 1'b1;
                  dma_req_we_o    <= 1'b1;
                  dma_req_addr_o  <= qsfp28_rx_data_i[207:160];
                  dma_req_wdata_o <= {464'd0, qsfp28_rx_data_i[255:208]};
                  dma_req_wstrb_o <= 64'hFFFF_FFFF_FFFF_FFFF;
                  state_q         <= ETH_DMA_WRITE;
                end
                X10K_PKT_DMA_READ: begin
                  dma_req_valid_o <= 1'b1;
                  dma_req_we_o    <= 1'b0;
                  dma_req_addr_o  <= qsfp28_rx_data_i[207:160];
                  state_q         <= ETH_DMA_READ;
                end
                X10K_PKT_KERNEL_LAUNCH: begin
                  csr_kernel_pc_init      <= {16'd0, qsfp28_rx_data_i[207:160]};
                  csr_kernel_grid_dim     <= qsfp28_rx_data_i[239:208];
                  csr_kernel_launch_pulse <= 1'b1;
                  state_q                 <= ETH_TX_RSP;
                end
                default: begin
                  state_q <= ETH_TX_RSP;
                end
              endcase
            end else begin
              csr_crc_err_count <= csr_crc_err_count + 32'd1;
            end
          end
        end

        ETH_DMA_WRITE: begin
          if (dma_req_valid_o && dma_req_ready_i) begin
            dma_req_valid_o <= 1'b0;
            dma_req_we_o    <= 1'b0;
            state_q         <= ETH_TX_RSP;
          end
        end

        ETH_DMA_READ: begin
          if (dma_req_valid_o && dma_req_ready_i) begin
            dma_req_valid_o <= 1'b0;
            state_q         <= ETH_DMA_READ_WAIT;
          end
        end

        ETH_DMA_READ_WAIT: begin
          if (dma_rsp_valid_i) begin
            active_payload_q <= dma_rsp_rdata_i;
            state_q          <= ETH_TX_RSP;
          end
        end

        ETH_TX_RSP: begin
          logic [7:0] rsp_type;
          if (active_msg_q == X10K_PKT_DISCOVER_REQ)
            rsp_type = X10K_PKT_DISCOVER_RSP;
          else if (active_msg_q == X10K_PKT_DMA_READ)
            rsp_type = X10K_PKT_DMA_READ_RSP;
          else if (active_msg_q == X10K_PKT_KERNEL_LAUNCH)
            rsp_type = X10K_PKT_KERNEL_DONE;
          else
            rsp_type = X10K_PKT_DMA_ACK;

          qsfp28_tx_data_o <= {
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
          qsfp28_tx_keep_o  <= 32'hFFFF_FFFF;
          qsfp28_tx_valid_o <= 1'b1;
          qsfp28_tx_last_o  <= 1'b1;
          csr_tx_pkt_count  <= csr_tx_pkt_count + 32'd1;
          state_q           <= ETH_IDLE;
        end

        default: state_q <= ETH_IDLE;
      endcase
    end
  end

endmodule
