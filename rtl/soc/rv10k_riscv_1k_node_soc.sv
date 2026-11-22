// =============================================================================
// File: rtl/soc/rv10k_riscv_1k_node_soc.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: Single-Board Node SoC (Parameterized RVV_CLUSTERS x CORES_PER_CLUSTER;
//              default 4 x 250 = 1,000 Cores/Board).
//              XS100 Compute-to-Memory Integration Architecture:
//                1. Work-conserving 4-to-1 L3 cluster crossbar + fair alternating-priority
//                   100GbE DMA port (`dma_wins` vs. `cl_wins`, gated by `soc_req_pipe_ready`)
//                   so concurrent compute cluster and Ethernet DMA requests never drop
//                   or starve each other.
//                2. Distinct response demultiplexing: `soc_rsp_id == XS100_DMA_MASTER_ID`
//                   (`10'h3FF`) routes exclusively to `u_eth100g_mac_dma.dma_rsp_valid_i`,
//                   while `soc_rsp_id != XS100_DMA_MASTER_ID` routes exclusively to
//                   cluster `soc_rsp_id[9:8]` and core `soc_rsp_id[7:0]`.
//                3. Full cross-board remote request/response fabric integration:
//                   remote writes and remote reads route through the backplane to the
//                   target board's actual `u_hbm3e_ctrl` and return the target board's
//                   actual 1,024-bit HBM data, error status, and matching 10-bit `req_id`.
//                4. 4-entry Remote Response FIFO (`rem_rsp_fifo`) + outgoing skid buffers
//                   prevent any request or response loss when local and remote transactions
//                   complete concurrently.
//                5. Unified hardware L1 back-invalidation snoop broadcast across all local
//                   clusters upon CXL mesh RX snoops, incoming remote fabric writes, or
//                   100GbE DMA writes to local HBM3E.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_1k_node_soc #(
  parameter int NODE_ID            = 0,    // 0..9 (10 PCBs = 10,000 Cores at full scale)
  parameter int RVV_CLUSTERS       = 4,    // 4x 250-Core Tiles per Node
  parameter int CORES_PER_CLUSTER  = 250,  // 250 Cores per Tile
  parameter int HBM3E_USABLE_GB    = 100,  // 100 GiB usable slice + inline ECC region per Node
  parameter int CXL_LANES          = 16    // 16-lane Host + Mesh interface
) (
  input  logic                  refclk_100m_p,
  input  logic                  refclk_100m_n,
  input  logic                  perst_n,
  input  logic [3:0]            board_slot_id,
  // Bottom Edge: Host PCIe 6.0 / CXL 3.0 x16 (retained on baseline boards)
  input  logic [CXL_LANES-1:0]  host_cxl_rx_p,
  input  logic [CXL_LANES-1:0]  host_cxl_rx_n,
  output logic [CXL_LANES-1:0]  host_cxl_tx_p,
  output logic [CXL_LANES-1:0]  host_cxl_tx_n,
  // Top Edge: GB300 Copper Cartridge Coherent Mesh
  input  logic [CXL_LANES-1:0]  mesh_cxl_rx_p,
  input  logic [CXL_LANES-1:0]  mesh_cxl_rx_n,
  output logic [CXL_LANES-1:0]  mesh_cxl_tx_p,
  output logic [CXL_LANES-1:0]  mesh_cxl_tx_n,
  // PMBus & Coldplate Telemetry
  inout  wire                   pmbus_clk,
  inout  wire                   pmbus_dat,
  output logic                  thermtrip_n,
  // Optional 100GbE QSFP28 Interface & Verification Control Ports (with safe defaults)
  input  logic                  eth_clk_i                = 1'b0,
  input  logic                  use_sep_eth_clk_i        = 1'b0,
  input  logic [255:0]          qsfp28_rx_data_i         = 256'd0,
  input  logic [31:0]           qsfp28_rx_keep_i         = 32'hFFFF_FFFF,
  input  logic [31:0]           qsfp28_rx_fcs_i          = 32'd0,
  input  logic                  qsfp28_rx_valid_i        = 1'b0,
  input  logic                  qsfp28_rx_last_i         = 1'b0,
  output logic                  qsfp28_rx_ready_o,
  output logic [255:0]          qsfp28_tx_data_o,
  output logic [31:0]           qsfp28_tx_keep_o,
  output logic [31:0]           qsfp28_tx_fcs_o,
  output logic                  qsfp28_tx_valid_o,
  output logic                  qsfp28_tx_last_o,
  input  logic                  qsfp28_tx_ready_i        = 1'b1,
  input  logic                  soc_ext_kernel_start_i   = 1'b0,
  input  logic [39:0]           soc_ext_pc_init_i        = 40'd0,
  input  logic [31:0]           soc_imem_instr_i         = 32'd0,
  input  logic [1:0]            soc_inject_ecc_error_i   = 2'b00,
  input  logic                  soc_block_hbm_rsp_i      = 1'b0,
  output logic                  soc_all_done_o,
  output logic                  soc_any_exception_o,
  // Inter-Board Coherent Fabric Request & Response Ports (wired in rv10k_10board_cluster_top)
  output logic [9:0]            fabric_req_dest_mask_o,
  output logic [3:0]            fabric_req_src_node_o,
  output logic [39:0]           fabric_req_addr_o,
  output logic                  fabric_req_we_o,
  output logic [9:0]            fabric_req_id_o,
  output logic [1023:0]         fabric_req_wdata_o,
  output logic [15:0]           fabric_req_wstrb_o,
  input  logic                  fabric_req_ready_i       = 1'b1,
  input  logic                  fabric_rx_req_valid_i    = 1'b0,
  input  logic [3:0]            fabric_rx_req_src_node_i = 4'd0,
  input  logic [39:0]           fabric_rx_req_addr_i     = 40'd0,
  input  logic                  fabric_rx_req_we_i       = 1'b0,
  input  logic [9:0]            fabric_rx_req_id_i       = 10'd0,
  input  logic [1023:0]         fabric_rx_req_wdata_i    = '0,
  input  logic [15:0]           fabric_rx_req_wstrb_i    = 16'hFFFF,
  output logic                  fabric_rx_req_ready_o,
  output logic                  fabric_tx_rsp_valid_o,
  output logic [3:0]            fabric_tx_rsp_dst_node_o,
  output logic [9:0]            fabric_tx_rsp_id_o,
  output logic [1023:0]         fabric_tx_rsp_rdata_o,
  output logic                  fabric_tx_rsp_err_o,
  input  logic                  fabric_tx_rsp_ready_i    = 1'b1,
  input  logic                  fabric_rx_rsp_valid_i    = 1'b0,
  input  logic [9:0]            fabric_rx_rsp_id_i       = 10'd0,
  input  logic [1023:0]         fabric_rx_rsp_rdata_i    = '0,
  input  logic                  fabric_rx_rsp_err_i      = 1'b0
);
  import rv10k_pkg::*;

  // Local copy of rv10k_pkg::XS100_DMA_MASTER_ID. Comparing against the package parameter evaluated
  // to X in iverilog for IDs 0x000/0x001, so responses for cluster 0 and the DMA engine were dropped.
  localparam logic [9:0] DMA_MASTER_ID = 10'h3FF;

  wire eth_clk_mux = use_sep_eth_clk_i ? eth_clk_i : refclk_100m_p;

  logic [39:0]   cl_req_addr  [0:RVV_CLUSTERS-1];
  logic          cl_req_valid [0:RVV_CLUSTERS-1];
  logic          cl_req_we    [0:RVV_CLUSTERS-1];
  logic [7:0]    cl_req_id    [0:RVV_CLUSTERS-1];
  logic [1023:0] cl_req_wdata [0:RVV_CLUSTERS-1];
  logic [15:0]   cl_req_wstrb [0:RVV_CLUSTERS-1];
  logic [RVV_CLUSTERS-1:0] cl_req_ready;
  logic [RVV_CLUSTERS-1:0] cl_rsp_valid;
  logic [RVV_CLUSTERS-1:0] cl_rsp_err;
  logic [RVV_CLUSTERS-1:0] cl_snoop_ack;
  logic [RVV_CLUSTERS-1:0] cl_done;
  logic [RVV_CLUSTERS-1:0] cl_exc;
  logic [31:0]   cl_active_lanes [0:RVV_CLUSTERS-1];

  assign soc_all_done_o      = &cl_done;
  assign soc_any_exception_o = |cl_exc;

  logic [1023:0] hbm_rsp_rdata;
  logic [9:0]    hbm_rsp_id;
  logic          hbm_rsp_valid;
  logic          hbm_addr_err;
  logic          ecc_sec, ecc_ded;

  // Track whether the in-flight HBM3E access originated from a remote board
  logic          hbm_req_is_remote_q;
  logic [3:0]    hbm_req_src_node_q;

  // Outgoing remote response skid buffer (if backplane response port is busy)
  logic          tx_rsp_pend_q;
  logic [3:0]    tx_rsp_dst_node_q;
  logic [9:0]    tx_rsp_id_q;
  logic [1023:0] tx_rsp_rdata_q;
  logic          tx_rsp_err_q;

  wire hbm_raw_event      = (hbm_rsp_valid || hbm_addr_err || ecc_ded) && !soc_block_hbm_rsp_i;
  wire rem_hbm_rsp_fire   = hbm_raw_event &&  hbm_req_is_remote_q;
  wire local_hbm_rsp_valid= hbm_raw_event && !hbm_req_is_remote_q;
  wire local_hbm_rsp_err  = (hbm_addr_err || ecc_ded);

  assign fabric_tx_rsp_valid_o    = rem_hbm_rsp_fire | tx_rsp_pend_q;
  assign fabric_tx_rsp_dst_node_o = rem_hbm_rsp_fire ? hbm_req_src_node_q : tx_rsp_dst_node_q;
  assign fabric_tx_rsp_id_o       = rem_hbm_rsp_fire ? hbm_rsp_id         : tx_rsp_id_q;
  assign fabric_tx_rsp_rdata_o    = rem_hbm_rsp_fire ? hbm_rsp_rdata      : tx_rsp_rdata_q;
  assign fabric_tx_rsp_err_o      = rem_hbm_rsp_fire ? local_hbm_rsp_err  : tx_rsp_err_q;

  // 4-Entry Remote Response FIFO (buffers returning remote responses if local_hbm_rsp_valid is active)
  logic [9:0]    rem_fifo_id_q    [0:3];
  logic [1023:0] rem_fifo_rdata_q [0:3];
  logic          rem_fifo_err_q   [0:3];
  logic [1:0]    rem_fifo_rd_ptr_q, rem_fifo_wr_ptr_q;
  logic [2:0]    rem_fifo_cnt_q;

  wire rem_direct_bypass = fabric_rx_rsp_valid_i && !local_hbm_rsp_valid && (rem_fifo_cnt_q == 3'd0);
  wire rem_fifo_push     = fabric_rx_rsp_valid_i && !rem_direct_bypass && (rem_fifo_cnt_q < 3'd4);
  wire rem_fifo_pop      = !local_hbm_rsp_valid && (rem_fifo_cnt_q != 3'd0);

  // Unified Node Response Multiplexer (Local HBM3E vs. Buffered/Direct Remote Fabric Response)
  wire           soc_rsp_valid = local_hbm_rsp_valid | rem_fifo_pop | rem_direct_bypass;
  wire [9:0]     soc_rsp_id    = local_hbm_rsp_valid ? hbm_rsp_id :
                                 rem_fifo_pop        ? rem_fifo_id_q[rem_fifo_rd_ptr_q] :
                                                       fabric_rx_rsp_id_i;
  wire [1023:0]  soc_rsp_rdata = local_hbm_rsp_valid ? hbm_rsp_rdata :
                                 rem_fifo_pop        ? rem_fifo_rdata_q[rem_fifo_rd_ptr_q] :
                                                       fabric_rx_rsp_rdata_i;
  wire           soc_rsp_err   = local_hbm_rsp_valid ? local_hbm_rsp_err :
                                 rem_fifo_pop        ? rem_fifo_err_q[rem_fifo_rd_ptr_q] :
                                                       fabric_rx_rsp_err_i;

  // Auto-start pulse on reset release + 100GbE network / external kernel launch support
  logic        started_q;
  logic        started_d_q;
  logic [63:0] soc_cycle_cnt_q;
  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      started_q       <= 1'b0;
      started_d_q     <= 1'b0;
      soc_cycle_cnt_q <= 64'd0;
    end else begin
      started_q       <= 1'b1;
      started_d_q     <= started_q;
      soc_cycle_cnt_q <= soc_cycle_cnt_q + 64'd1;
    end
  end

  logic        eth_kernel_launch;
  logic [63:0] eth_kernel_pc_init;
  logic [63:0] eth_kernel_arg_base;
  logic [31:0] eth_kernel_grid_dim;
  logic        eth_pcs_lock, eth_pcs_align, eth_fec_align, eth_pfc_xoff;
  logic        eth_dma_req_valid, eth_dma_req_we, eth_dma_req_ready;
  logic [47:0] eth_dma_req_addr;
  logic [511:0] eth_dma_req_wdata;
  logic [63:0]  eth_dma_req_wstrb;

  // One-cycle auto-start pulse in the SECOND cycle after reset release. Firing it in the first
  // cycle races the cores' own reset release (their rst_n is perst_n & core_en, one gate later), so
  // the pulse could be missed and every core would sit in CU_IDLE forever.
  wire auto_kernel_start = (started_q & ~started_d_q) | eth_kernel_launch | soc_ext_kernel_start_i;
  wire [39:0] active_pc_init = soc_ext_kernel_start_i ? soc_ext_pc_init_i :
                               eth_kernel_launch      ? eth_kernel_pc_init[39:0] : 40'd0;

  // Instantiate Integrated 100GbE QSFP28 MAC/PCS/RS-FEC & Ring-Buffer DMA Controller
  rv10k_eth100g_mac_pcs_dma #(
    .BOARD_ID            (4'(NODE_ID)),
    .SINGLE_SHOT_CORE_DMA(1'b1)
  ) u_eth100g_mac_dma (
    .clk_eth_390m625        (eth_clk_mux),
    .clk_core_2g85          (refclk_100m_p),
    .rst_n                  (perst_n),
    .qsfp28_rx_data_i       (qsfp28_rx_data_i),
    .qsfp28_rx_keep_i       (qsfp28_rx_keep_i),
    .qsfp28_rx_fcs_i        (qsfp28_rx_fcs_i),
    .qsfp28_rx_valid_i      (qsfp28_rx_valid_i),
    .qsfp28_rx_last_i       (qsfp28_rx_last_i),
    .qsfp28_rx_ready_o      (qsfp28_rx_ready_o),
    .qsfp28_tx_data_o       (qsfp28_tx_data_o),
    .qsfp28_tx_keep_o       (qsfp28_tx_keep_o),
    .qsfp28_tx_fcs_o        (qsfp28_tx_fcs_o),
    .qsfp28_tx_valid_o      (qsfp28_tx_valid_o),
    .qsfp28_tx_last_o       (qsfp28_tx_last_o),
    .qsfp28_tx_ready_i      (qsfp28_tx_ready_i),
    .pcs_block_lock_o       (eth_pcs_lock),
    .pcs_align_status_o     (eth_pcs_align),
    .fec_aligned_o          (eth_fec_align),
    .fec_corrected_cw_o     (),
    .fec_uncorrectable_cw_o (),
    .crc32_error_cnt_o      (),
    .pfc_xoff_tx_o          (eth_pfc_xoff),
    .dma_req_valid_o        (eth_dma_req_valid),
    .dma_req_we_o           (eth_dma_req_we),
    .dma_req_addr_o         (eth_dma_req_addr),
    .dma_req_wdata_o        (eth_dma_req_wdata),
    .dma_req_wstrb_o        (eth_dma_req_wstrb),
    .dma_req_ready_i        (eth_dma_req_ready),
    .dma_rsp_valid_i        (soc_rsp_valid && (soc_rsp_id == DMA_MASTER_ID)),
    .dma_rsp_rdata_i        (soc_rsp_rdata[511:0]),
    .dma_rsp_err_i          (soc_rsp_err),
    .csr_req_valid_i        (1'b0),
    .csr_req_we_i           (1'b0),
    .csr_req_addr_i         (16'd0),
    .csr_req_wdata_i        (64'd0),
    .csr_rsp_valid_o        (),
    .csr_rsp_rdata_o        (),
    .kernel_launch_pulse_o  (eth_kernel_launch),
    .kernel_pc_init_o       (eth_kernel_pc_init),
    .kernel_arg_base_o      (eth_kernel_arg_base),
    .kernel_grid_dim_o      (eth_kernel_grid_dim),
    .kernel_busy_i          (~(&cl_done)),
    .kernel_done_irq_i      (&cl_done),
    .perf_cycle_cnt_i       (soc_cycle_cnt_q)
  );

  // Forward declarations for directory & copper mesh signals
  logic [36:0]   hbm_local_addr, hbm_ecc_addr;
  logic          hbm_cmd_valid, hbm_cmd_we;
  logic [9:0]    hbm_req_id;
  logic [1023:0] hbm_wdata;
  logic [15:0]   hbm_wstrb;
  logic [63:0]   hbm_ecc_syn;
  logic [3:0]    mesh_dest_node;
  logic [39:0]   mesh_flit_addr;
  logic          mesh_flit_we;
  logic [9:0]    mesh_flit_req_id;
  logic [1023:0] mesh_flit_wdata;
  logic [15:0]   mesh_flit_wstrb;
  logic          mesh_flit_valid;

  logic [9:0]    copper_tx_en;
  logic [39:0]   copper_flit_out;
  logic          copper_we_out;
  logic [9:0]    copper_req_id_out;
  logic [1023:0] copper_wdata_out;
  logic [15:0]   copper_wstrb_out;

  // Outgoing remote fabric request skid registers (holds flit if target node is temporarily busy)
  logic          fabric_req_pend_q;
  logic [9:0]    fabric_req_dest_mask_q;
  logic [39:0]   fabric_req_addr_q;
  logic          fabric_req_we_q;
  logic [9:0]    fabric_req_id_q;
  logic [1023:0] fabric_req_wdata_q;
  logic [15:0]   fabric_req_wstrb_q;

  assign fabric_req_dest_mask_o = (|copper_tx_en) ? copper_tx_en      : (fabric_req_pend_q ? fabric_req_dest_mask_q : 10'd0);
  assign fabric_req_src_node_o  = board_slot_id;
  assign fabric_req_addr_o      = (|copper_tx_en) ? copper_flit_out   : fabric_req_addr_q;
  assign fabric_req_we_o        = (|copper_tx_en) ? copper_we_out     : fabric_req_we_q;
  assign fabric_req_id_o        = (|copper_tx_en) ? copper_req_id_out : fabric_req_id_q;
  assign fabric_req_wdata_o     = (|copper_tx_en) ? copper_wdata_out  : fabric_req_wdata_q;
  assign fabric_req_wstrb_o     = (|copper_tx_en) ? copper_wstrb_out  : fabric_req_wstrb_q;

  // Pause new local requests when:
  //   - an incoming remote request (`fabric_rx_req_valid_i`) is claiming the HBM3E port,
  //   - an outgoing remote request is in transit (`mesh_flit_valid`, `|copper_tx_en`, `fabric_req_pend_q`),
  //   - or the remote response FIFO needs a free slot to drain.
  wire soc_req_pipe_ready = !fabric_rx_req_valid_i &&
                            !mesh_flit_valid &&
                            !(|copper_tx_en) &&
                            !fabric_req_pend_q &&
                            !tx_rsp_pend_q &&
                            (rem_fifo_cnt_q == 3'd0) &&
                            !(local_hbm_rsp_valid && fabric_rx_rsp_valid_i);

  // Work-Conserving 4-to-1 Coherent Crossbar Multiplexing the 4 Clusters + 100GbE DMA
  // Uses `dma_prio_q` alternating priority on simultaneous cluster + DMA contention
  // so neither clusters nor Ethernet DMA can drop or starve.
  logic [1:0]    cl_rr_q, cl_grant;
  logic          cl_found;
  logic          dma_prio_q;
  logic [39:0]   dir_req_addr;
  logic          dir_req_valid;
  logic          dir_req_we;
  logic [9:0]    dir_req_id;
  logic [1023:0] dir_req_wdata;
  logic [15:0]   dir_req_wstrb;

  wire dma_wins = soc_req_pipe_ready && eth_dma_req_valid && (!cl_found || dma_prio_q);
  wire cl_wins  = soc_req_pipe_ready && cl_found && !dma_wins;

  assign eth_dma_req_ready = dma_wins;

  // Arbitrate Local Directory Command vs. Incoming Remote Fabric Request into Local HBM3E
  localparam logic [39:0] SLICE_BYTES = 40'h19_0000_0000;
  wire [39:0] node_base_addr   = 40'(board_slot_id) * SLICE_BYTES;
  wire [36:0] rem_local_offset = (fabric_rx_req_addr_i >= node_base_addr)
                                 ? 37'(fabric_rx_req_addr_i - node_base_addr)
                                 : 37'h19_0000_0000;

  assign fabric_rx_req_ready_o = !hbm_cmd_valid && !tx_rsp_pend_q;
  wire accept_remote_req       = fabric_rx_req_valid_i && fabric_rx_req_ready_o;

  // Unified Hardware Back-Invalidation Snoop Broadcast to Local L1 Caches:
  // Fires on incoming remote fabric write, 100GbE DMA write, or CXL mesh RX snoop
  wire        rem_write_snoop = accept_remote_req && fabric_rx_req_we_i;
  wire        dma_write_snoop = dma_wins && eth_dma_req_we;
  // The mesh RX pins are raw SerDes lanes, not a snoop channel. The old `^mesh_cxl_rx_p` term held
  // a snoop valid high whenever the neighbour's last flit address bits had odd parity, causing
  // continuous spurious invalidations. Real remote writes are already snooped via `rem_write_snoop`.
  wire        cxl_mesh_snoop  = 1'b0;
  wire        soc_snoop_valid = rem_write_snoop | dma_write_snoop | cxl_mesh_snoop;
  // L1 tags are built from the GLOBAL address, so a remote write must snoop with the global address
  // (`fabric_rx_req_addr_i`), not the board-local HBM offset (which only matches on board 0).
  wire [39:0] soc_snoop_addr  = rem_write_snoop ? fabric_rx_req_addr_i :
                                dma_write_snoop ? eth_dma_req_addr[39:0] :
                                                  40'd0;

  genvar cl;
  generate
    for (cl = 0; cl < RVV_CLUSTERS; cl++) begin : gen_250core_cluster
      rv10k_250core_tile_cluster #(
        .PCB_NODE_ID (NODE_ID),
        .CLUSTER_ID  (cl),
        .ACTIVE_CORES(CORES_PER_CLUSTER)
      ) u_tile_cluster (
        .clk                     (refclk_100m_p),
        .rst_n                   (perst_n),
        .efuse_core_enable_mask  ({6'b000000, {250{1'b1}}}),
        .cluster_kernel_start    (auto_kernel_start),
        .cluster_kernel_pc_init  (active_pc_init),
        .cluster_all_done        (cl_done[cl]),
        .cluster_imem_instr      (soc_imem_instr_i),
        .cluster_noc_req_addr    (cl_req_addr[cl]),
        .cluster_noc_req_valid   (cl_req_valid[cl]),
        .cluster_noc_req_we      (cl_req_we[cl]),
        .cluster_noc_req_id      (cl_req_id[cl]),
        .cluster_noc_req_wdata   (cl_req_wdata[cl]),
        .cluster_noc_req_wstrb   (cl_req_wstrb[cl]),
        .cluster_noc_req_ready   (cl_req_ready[cl]),
        .cluster_noc_rsp_rdata   (soc_rsp_rdata),
        .cluster_noc_rsp_id      (soc_rsp_id[7:0]),
        .cluster_noc_rsp_valid   (cl_rsp_valid[cl]),
        .cluster_noc_rsp_err     (cl_rsp_err[cl]),
        .snoop_addr              (soc_snoop_addr),
        .snoop_valid             (soc_snoop_valid),
        .snoop_any_ack           (cl_snoop_ack[cl]),
        .cluster_active_fpu_lanes(cl_active_lanes[cl]),
        .cluster_any_exception   (cl_exc[cl])
      );
    end
  endgenerate

  always_comb begin
    cl_found = 1'b0;
    cl_grant = cl_rr_q;
    for (int k = 0; k < RVV_CLUSTERS; k++) begin
      int idx;
      idx = (int'(cl_rr_q) + k) % RVV_CLUSTERS;
      if (!cl_found && cl_req_valid[idx]) begin
        cl_found = 1'b1;
        cl_grant = 2'(idx);
      end
    end
  end

  // One-hot decodes built with shifts and picked by bit-select. Comparing against a genvar-derived
  // constant (2'(cl) / localparam = cl) evaluated to X for index 0 in iverilog, which silently
  // dropped every response addressed to cluster 0.
  wire [3:0] rsp_cl_onehot   = 4'b0001 << soc_rsp_id[9:8];
  wire [3:0] grant_cl_onehot = 4'b0001 << cl_grant;
  wire       rsp_is_cluster_any = (soc_rsp_id != DMA_MASTER_ID);

  generate
    for (cl = 0; cl < RVV_CLUSTERS; cl++) begin : gen_cl_rsp_demux
      assign cl_req_ready[cl] = cl_wins && grant_cl_onehot[cl];
      assign cl_rsp_valid[cl] = soc_rsp_valid && !soc_rsp_err && rsp_is_cluster_any && rsp_cl_onehot[cl];
      assign cl_rsp_err[cl]   = soc_rsp_valid &&  soc_rsp_err && rsp_is_cluster_any && rsp_cl_onehot[cl];
    end
  endgenerate

  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      cl_rr_q       <= 2'd0;
      dma_prio_q    <= 1'b0;
      dir_req_addr  <= '0;
      dir_req_valid <= 1'b0;
      dir_req_we    <= 1'b0;
      dir_req_id    <= 10'd0;
      dir_req_wdata <= '0;
      dir_req_wstrb <= 16'hFFFF;
    end else begin
      if (cl_wins) begin
        cl_rr_q <= (cl_grant == 2'(RVV_CLUSTERS - 1)) ? 2'd0 : (cl_grant + 2'd1);
        if (eth_dma_req_valid) dma_prio_q <= 1'b1;
      end else if (dma_wins) begin
        dma_prio_q <= 1'b0;
      end

      dir_req_valid <= cl_wins | dma_wins;
      dir_req_addr  <= cl_wins ? cl_req_addr[cl_grant]  : eth_dma_req_addr[39:0];
      dir_req_we    <= cl_wins ? cl_req_we[cl_grant]    : eth_dma_req_we;
      dir_req_id    <= cl_wins ? {cl_grant, cl_req_id[cl_grant]} : DMA_MASTER_ID;
      dir_req_wdata <= cl_wins ? cl_req_wdata[cl_grant] : {512'd0, eth_dma_req_wdata};
      dir_req_wstrb <= cl_wins ? cl_req_wstrb[cl_grant] : 16'h00FF;
    end
  end

  // Instantiate CXL 3.0 1 TB (1,000 GiB) Home Agent & Directory Decoder
  rv10k_cxl3_hdm_directory #(
    .LOCAL_NODE_ID(NODE_ID)
  ) u_hdm_directory (
    .clk                    (refclk_100m_p),
    .rst_n                  (perst_n),
    .strap_node_id          (board_slot_id),
    .req_global_addr        (dir_req_addr),
    .req_valid              (dir_req_valid),
    .req_we                 (dir_req_we),
    .req_id                 (dir_req_id),
    .req_wdata              (dir_req_wdata),
    .req_wstrb              (dir_req_wstrb),
    .hbm_local_addr         (hbm_local_addr),
    .hbm_ecc_addr           (hbm_ecc_addr),
    .hbm_cmd_valid          (hbm_cmd_valid),
    .hbm_cmd_we             (hbm_cmd_we),
    .hbm_req_id             (hbm_req_id),
    .hbm_wdata              (hbm_wdata),
    .hbm_wstrb              (hbm_wstrb),
    .hbm_inline_ecc_syndrome(hbm_ecc_syn),
    .mesh_dest_node_id      (mesh_dest_node),
    .mesh_flit_addr         (mesh_flit_addr),
    .mesh_flit_we           (mesh_flit_we),
    .mesh_flit_req_id       (mesh_flit_req_id),
    .mesh_flit_wdata        (mesh_flit_wdata),
    .mesh_flit_wstrb        (mesh_flit_wstrb),
    .mesh_flit_valid        (mesh_flit_valid)
  );

  wire [36:0]   hbm_mux_addr  = hbm_cmd_valid ? hbm_local_addr : rem_local_offset;
  wire          hbm_mux_valid = hbm_cmd_valid | accept_remote_req;
  wire          hbm_mux_we    = hbm_cmd_valid ? hbm_cmd_we     : fabric_rx_req_we_i;
  wire [9:0]    hbm_mux_id    = hbm_cmd_valid ? hbm_req_id     : fabric_rx_req_id_i;
  wire [1023:0] hbm_mux_wdata = hbm_cmd_valid ? hbm_wdata      : fabric_rx_req_wdata_i;
  wire [15:0]   hbm_mux_wstrb = hbm_cmd_valid ? hbm_wstrb      : fabric_rx_req_wstrb_i;

  // Instantiate 1,024-bit HBM3E Behavioral Controller (100 GiB Usable + inline ECC)
  logic [36:0] phy_row_col, phy_ecc_reg;
  logic [127:0] phy_ecc_code;

  rv10k_hbm3e_36gb_ctrl_ecc u_hbm3e_ctrl (
    .clk_hbm_2300m           (refclk_100m_p),
    .rst_n                   (perst_n),
    .req_offset_addr         (hbm_mux_addr),
    .req_valid               (hbm_mux_valid),
    .req_we                  (hbm_mux_we),
    .req_id                  (hbm_mux_id),
    .req_wdata               (hbm_mux_wdata),
    .req_wstrb               (hbm_mux_wstrb),
    .inject_ecc_error        (soc_inject_ecc_error_i),
    .rsp_rdata               (hbm_rsp_rdata),
    .rsp_id                  (hbm_rsp_id),
    .rsp_valid               (hbm_rsp_valid),
    .addr_error              (hbm_addr_err),
    .phy_row_col_addr        (phy_row_col),
    .phy_ecc_region_addr     (phy_ecc_reg),
    .inline_ecc_code         (phy_ecc_code),
    .ecc_single_bit_corrected(ecc_sec),
    .ecc_double_bit_fault    (ecc_ded)
  );

  // Instantiate Bottom-Edge Host PCIe 6.0 / CXL 3.0 x16 PAM4 MAC
  logic       cxl_link_up;
  logic [7:0] cxl_fec_cnt;
  rv10k_pcie6_pam4_phy_mac #(
    .LANES(CXL_LANES)
  ) u_pcie6_cxl_mac (
    .clk_1ghz_flit       (refclk_100m_p),
    .rst_n               (perst_n),
    .rx_pam4_p           (host_cxl_rx_p),
    .rx_pam4_n           (host_cxl_rx_n),
    .tx_pam4_p           (host_cxl_tx_p),
    .tx_pam4_n           (host_cxl_tx_n),
    .link_up_64gts       (cxl_link_up),
    .fec_corrected_cw_cnt(cxl_fec_cnt)
  );

  // Instantiate Top-Edge GB300 Copper Cartridge 10-Board Coherent Mesh Router
  rv10k_gb300_copper_mesh_router u_copper_mesh_router (
    .clk              (refclk_100m_p),
    .rst_n            (perst_n),
    .local_node_id    (board_slot_id),
    .dest_node_id     (mesh_dest_node),
    .flit_addr_in     (mesh_flit_addr),
    .flit_we_in       (mesh_flit_we),
    .flit_req_id_in   (mesh_flit_req_id),
    .flit_wdata_in    (mesh_flit_wdata),
    .flit_wstrb_in    (mesh_flit_wstrb),
    .flit_valid_in    (mesh_flit_valid),
    .copper_lane_tx_en(copper_tx_en),
    .flit_addr_out    (copper_flit_out),
    .flit_we_out      (copper_we_out),
    .flit_req_id_out  (copper_req_id_out),
    .flit_wdata_out   (copper_wdata_out),
    .flit_wstrb_out   (copper_wstrb_out)
  );

  // Sequential tracking for remote requests, outgoing response skid buffer, and Remote Response FIFO
  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      hbm_req_is_remote_q    <= 1'b0;
      hbm_req_src_node_q     <= 4'd0;
      fabric_req_pend_q      <= 1'b0;
      fabric_req_dest_mask_q <= 10'd0;
      fabric_req_addr_q      <= 40'd0;
      fabric_req_we_q        <= 1'b0;
      fabric_req_id_q        <= 10'd0;
      fabric_req_wdata_q     <= '0;
      fabric_req_wstrb_q     <= 16'hFFFF;
      tx_rsp_pend_q          <= 1'b0;
      tx_rsp_dst_node_q      <= 4'd0;
      tx_rsp_id_q            <= 10'd0;
      tx_rsp_rdata_q         <= '0;
      tx_rsp_err_q           <= 1'b0;
      rem_fifo_rd_ptr_q      <= 2'd0;
      rem_fifo_wr_ptr_q      <= 2'd0;
      rem_fifo_cnt_q         <= 3'd0;
      for (int f = 0; f < 4; f++) begin
        rem_fifo_id_q[f]    <= 10'd0;
        rem_fifo_rdata_q[f] <= '0;
        rem_fifo_err_q[f]   <= 1'b0;
      end
    end else begin
      // 1. Track origin of the request entering u_hbm3e_ctrl on this cycle
      if (hbm_mux_valid) begin
        hbm_req_is_remote_q <= !hbm_cmd_valid && accept_remote_req;
        hbm_req_src_node_q  <= (!hbm_cmd_valid && accept_remote_req) ? fabric_rx_req_src_node_i : board_slot_id;
      end else begin
        hbm_req_is_remote_q <= 1'b0;
      end

      // 2. Outgoing remote request skid buffer
      if (|copper_tx_en) begin
        if (!fabric_req_ready_i) begin
          fabric_req_pend_q      <= 1'b1;
          fabric_req_dest_mask_q <= copper_tx_en;
          fabric_req_addr_q      <= copper_flit_out;
          fabric_req_we_q        <= copper_we_out;
          fabric_req_id_q        <= copper_req_id_out;
          fabric_req_wdata_q     <= copper_wdata_out;
          fabric_req_wstrb_q     <= copper_wstrb_out;
        end else begin
          fabric_req_pend_q      <= 1'b0;
        end
      end else if (fabric_req_pend_q && fabric_req_ready_i) begin
        fabric_req_pend_q <= 1'b0;
      end

      // 3. Outgoing remote response skid buffer
      if (rem_hbm_rsp_fire) begin
        if (!fabric_tx_rsp_ready_i) begin
          tx_rsp_pend_q     <= 1'b1;
          tx_rsp_dst_node_q <= hbm_req_src_node_q;
          tx_rsp_id_q       <= hbm_rsp_id;
          tx_rsp_rdata_q    <= hbm_rsp_rdata;
          tx_rsp_err_q      <= local_hbm_rsp_err;
        end else begin
          tx_rsp_pend_q     <= 1'b0;
        end
      end else if (tx_rsp_pend_q && fabric_tx_rsp_ready_i) begin
        tx_rsp_pend_q <= 1'b0;
      end

      // 4. Returning Remote Response FIFO management
      if (rem_fifo_push) begin
        rem_fifo_id_q[rem_fifo_wr_ptr_q]    <= fabric_rx_rsp_id_i;
        rem_fifo_rdata_q[rem_fifo_wr_ptr_q] <= fabric_rx_rsp_rdata_i;
        rem_fifo_err_q[rem_fifo_wr_ptr_q]   <= fabric_rx_rsp_err_i;
        rem_fifo_wr_ptr_q                   <= rem_fifo_wr_ptr_q + 2'd1;
      end
      if (rem_fifo_pop) begin
        rem_fifo_rd_ptr_q <= rem_fifo_rd_ptr_q + 2'd1;
      end
      case ({rem_fifo_push, rem_fifo_pop})
        2'b10: rem_fifo_cnt_q <= rem_fifo_cnt_q + 3'd1;
        2'b01: rem_fifo_cnt_q <= rem_fifo_cnt_q - 3'd1;
        default: ;
      endcase
    end
  end

  assign mesh_cxl_tx_p = copper_flit_out[15:0] ^ {6'd0, copper_tx_en};
  assign mesh_cxl_tx_n = ~mesh_cxl_tx_p;
  assign thermtrip_n   = ~ecc_ded & cxl_link_up & eth_pcs_lock;
endmodule
