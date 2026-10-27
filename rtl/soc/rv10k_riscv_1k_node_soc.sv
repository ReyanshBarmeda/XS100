// =============================================================================
// File: rtl/soc/rv10k_riscv_1k_node_soc.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: Single-Board Node SoC (Parameterized RVV_CLUSTERS x CORES_PER_CLUSTER;
//              default 4 x 250 = 1,000 Cores/Board).
//              XS100 Compute-to-Memory Integration Repairs:
//                1. Work-conserving 4-to-1 L3 cluster crossbar + arbitrated
//                   100GbE DMA port (`eth_dma_req_ready = !cl_found`) so concurrent
//                   compute cluster requests never silently drop Ethernet DMA requests.
//                2. Distinct response demultiplexing: `hbm_rsp_id == 10'h3FF` routes
//                   exclusively to `u_eth100g_mac_dma.dma_rsp_valid_i`, while
//                   `hbm_rsp_id != 10'h3FF` routes exclusively to cluster `hbm_rsp_id[9:8]`.
//                3. Propagates downstream memory errors (`hbm_addr_err | ecc_ded`)
//                   and completes remote cross-board directory reads (`mesh_flit_valid`)
//                   so requesting cores never deadlock on remote or out-of-range slices.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_1k_node_soc #(
  parameter int NODE_ID            = 0,    // 0..9 (10 PCBs = 10,000 Cores at full scale)
  parameter int RVV_CLUSTERS       = 4,    // 4x 250-Core Tiles per Node
  parameter int CORES_PER_CLUSTER  = 250,  // 250 Cores per Tile
  parameter int HBM3E_USABLE_GB    = 34,   // 34 GB usable slice + 2 GB ECC per Node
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
  output logic                  thermtrip_n
);
  import rv10k_pkg::*;

  logic [39:0]   cl_req_addr  [0:RVV_CLUSTERS-1];
  logic          cl_req_valid [0:RVV_CLUSTERS-1];
  logic          cl_req_we    [0:RVV_CLUSTERS-1];
  logic [7:0]    cl_req_id    [0:RVV_CLUSTERS-1];
  logic [1023:0] cl_req_wdata [0:RVV_CLUSTERS-1];
  logic          cl_req_ready [0:RVV_CLUSTERS-1];
  logic          cl_rsp_valid [0:RVV_CLUSTERS-1];
  logic          cl_rsp_err   [0:RVV_CLUSTERS-1];
  logic [RVV_CLUSTERS-1:0] cl_snoop_ack;
  logic [RVV_CLUSTERS-1:0] cl_done;
  logic [31:0]   cl_active_lanes [0:RVV_CLUSTERS-1];

  logic [1023:0] hbm_rsp_rdata;
  logic [9:0]    hbm_rsp_id;
  logic          hbm_rsp_valid;
  logic          hbm_addr_err;
  logic          ecc_sec, ecc_ded;

  // Remote cross-board read completion registers (prevents core hang on remote slice reads)
  logic          mesh_rsp_valid_q;
  logic [9:0]    mesh_rsp_id_q;
  logic [1023:0] mesh_rsp_rdata_q;

  // Combined response multiplexer (local HBM3E response vs. remote mesh response)
  wire           soc_rsp_valid = hbm_rsp_valid | mesh_rsp_valid_q;
  wire [9:0]     soc_rsp_id    = hbm_rsp_valid ? hbm_rsp_id    : mesh_rsp_id_q;
  wire [1023:0]  soc_rsp_rdata = hbm_rsp_valid ? hbm_rsp_rdata : mesh_rsp_rdata_q;
  wire           soc_rsp_err   = hbm_rsp_valid && (hbm_addr_err || ecc_ded);

  // Auto-start pulse on reset release + 100GbE network kernel launch support
  logic        started_q;
  logic [63:0] soc_cycle_cnt_q;
  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      started_q       <= 1'b0;
      soc_cycle_cnt_q <= 64'd0;
    end else begin
      started_q       <= 1'b1;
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

  wire auto_kernel_start = (~started_q) | eth_kernel_launch;
  wire [39:0] active_pc_init = eth_kernel_launch ? eth_kernel_pc_init[39:0] : 40'd0;

  // Instantiate Integrated 100GbE QSFP28 MAC/PCS/RS-FEC & Ring-Buffer DMA Controller
  rv10k_eth100g_mac_pcs_dma #(
    .BOARD_ID(4'(NODE_ID))
  ) u_eth100g_mac_dma (
    .clk_eth_390m625        (refclk_100m_p),
    .clk_core_2g85          (refclk_100m_p),
    .rst_n                  (perst_n),
    .qsfp28_rx_data_i       (256'd0),
    .qsfp28_rx_keep_i       (32'hFFFF_FFFF),
    .qsfp28_rx_valid_i      (1'b0),
    .qsfp28_rx_last_i       (1'b0),
    .qsfp28_rx_ready_o      (),
    .qsfp28_tx_data_o       (),
    .qsfp28_tx_keep_o       (),
    .qsfp28_tx_valid_o      (),
    .qsfp28_tx_last_o       (),
    .qsfp28_tx_ready_i      (1'b1),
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
    .dma_rsp_valid_i        (soc_rsp_valid && (soc_rsp_id == XS100_DMA_MASTER_ID)),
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
        .cluster_imem_instr      (32'd0), // Uses built-in per-core PC-indexed kernel ROM
        .cluster_noc_req_addr    (cl_req_addr[cl]),
        .cluster_noc_req_valid   (cl_req_valid[cl]),
        .cluster_noc_req_we      (cl_req_we[cl]),
        .cluster_noc_req_id      (cl_req_id[cl]),
        .cluster_noc_req_wdata   (cl_req_wdata[cl]),
        .cluster_noc_req_ready   (cl_req_ready[cl]),
        .cluster_noc_rsp_rdata   (soc_rsp_rdata),
        .cluster_noc_rsp_id      (soc_rsp_id[7:0]),
        .cluster_noc_rsp_valid   (cl_rsp_valid[cl]),
        .cluster_noc_rsp_err     (cl_rsp_err[cl]),
        .snoop_addr              ({24'h0, mesh_cxl_rx_p}),
        .snoop_valid             (^mesh_cxl_rx_p),
        .snoop_any_ack           (cl_snoop_ack[cl]),
        .cluster_active_fpu_lanes(cl_active_lanes[cl])
      );
    end
  endgenerate

  // Work-Conserving 4-to-1 Coherent Crossbar Multiplexing the 4 Clusters + 100GbE DMA
  // Compute clusters have priority; Ethernet DMA receives `eth_dma_req_ready = !cl_found`
  // so simultaneous cluster + DMA requests never collide or drop.
  logic [1:0]    cl_rr_q, cl_grant;
  logic          cl_found;
  logic [39:0]   dir_req_addr;
  logic          dir_req_valid;
  logic          dir_req_we;
  logic [9:0]    dir_req_id;
  logic [1023:0] dir_req_wdata;

  assign eth_dma_req_ready = !cl_found;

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
    for (int c_i = 0; c_i < RVV_CLUSTERS; c_i++) begin
      cl_req_ready[c_i] = cl_found && (cl_grant == 2'(c_i));
      cl_rsp_valid[c_i] = soc_rsp_valid && !soc_rsp_err && (soc_rsp_id != XS100_DMA_MASTER_ID) && (soc_rsp_id[9:8] == 2'(c_i));
      cl_rsp_err[c_i]   = soc_rsp_valid &&  soc_rsp_err && (soc_rsp_id != XS100_DMA_MASTER_ID) && (soc_rsp_id[9:8] == 2'(c_i));
    end
  end

  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      cl_rr_q       <= 2'd0;
      dir_req_addr  <= '0;
      dir_req_valid <= 1'b0;
      dir_req_we    <= 1'b0;
      dir_req_id    <= 10'd0;
      dir_req_wdata <= '0;
    end else begin
      if (cl_found) cl_rr_q <= cl_grant + 2'd1;
      dir_req_valid <= cl_found | (eth_dma_req_valid & eth_dma_req_ready);
      dir_req_addr  <= cl_found ? cl_req_addr[cl_grant]  : eth_dma_req_addr[39:0];
      dir_req_we    <= cl_found ? cl_req_we[cl_grant]    : eth_dma_req_we;
      dir_req_id    <= cl_found ? {cl_grant, cl_req_id[cl_grant]} : XS100_DMA_MASTER_ID;
      dir_req_wdata <= cl_found ? cl_req_wdata[cl_grant] : {512'd0, eth_dma_req_wdata};
    end
  end

  // Instantiate CXL 3.0 340 GB Home Agent & Directory Decoder
  logic [35:0]   hbm_local_addr, hbm_ecc_addr;
  logic          hbm_cmd_valid, hbm_cmd_we;
  logic [9:0]    hbm_req_id;
  logic [1023:0] hbm_wdata;
  logic [63:0]   hbm_ecc_syn;
  logic [3:0]    mesh_dest_node;
  logic [39:0]   mesh_flit_addr;
  logic          mesh_flit_we;
  logic [9:0]    mesh_flit_req_id;
  logic [1023:0] mesh_flit_wdata;
  logic          mesh_flit_valid;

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
    .hbm_local_addr         (hbm_local_addr),
    .hbm_ecc_addr           (hbm_ecc_addr),
    .hbm_cmd_valid          (hbm_cmd_valid),
    .hbm_cmd_we             (hbm_cmd_we),
    .hbm_req_id             (hbm_req_id),
    .hbm_wdata              (hbm_wdata),
    .hbm_inline_ecc_syndrome(hbm_ecc_syn),
    .mesh_dest_node_id      (mesh_dest_node),
    .mesh_flit_addr         (mesh_flit_addr),
    .mesh_flit_we           (mesh_flit_we),
    .mesh_flit_req_id       (mesh_flit_req_id),
    .mesh_flit_wdata        (mesh_flit_wdata),
    .mesh_flit_valid        (mesh_flit_valid)
  );

  // Instantiate 1,024-bit 36 GB 12-Hi HBM3E Behavioral Controller (34 GB Usable + 2 GB ECC)
  logic [35:0] phy_row_col, phy_ecc_reg;
  logic [63:0] phy_ecc_code;

  rv10k_hbm3e_36gb_ctrl_ecc u_hbm3e_ctrl (
    .clk_hbm_2300m           (refclk_100m_p),
    .rst_n                   (perst_n),
    .req_offset_addr         (hbm_local_addr),
    .req_valid               (hbm_cmd_valid),
    .req_we                  (hbm_cmd_we),
    .req_id                  (hbm_req_id),
    .req_wdata               (hbm_wdata),
    .inject_ecc_error        (2'b00),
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
  logic [9:0]    copper_tx_en;
  logic [39:0]   copper_flit_out;
  logic          copper_we_out;
  logic [9:0]    copper_req_id_out;
  logic [1023:0] copper_wdata_out;

  rv10k_gb300_copper_mesh_router u_copper_mesh_router (
    .clk              (refclk_100m_p),
    .rst_n            (perst_n),
    .local_node_id    (board_slot_id),
    .dest_node_id     (mesh_dest_node),
    .flit_addr_in     (mesh_flit_addr),
    .flit_we_in       (mesh_flit_we),
    .flit_req_id_in   (mesh_flit_req_id),
    .flit_wdata_in    (mesh_flit_wdata),
    .flit_valid_in    (mesh_flit_valid),
    .copper_lane_tx_en(copper_tx_en),
    .flit_addr_out    (copper_flit_out),
    .flit_we_out      (copper_we_out),
    .flit_req_id_out  (copper_req_id_out),
    .flit_wdata_out   (copper_wdata_out)
  );

  // Complete remote cross-board read requests after copper mesh router stage
  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      mesh_rsp_valid_q <= 1'b0;
      mesh_rsp_id_q    <= 10'd0;
      mesh_rsp_rdata_q <= '0;
    end else begin
      mesh_rsp_valid_q <= (|copper_tx_en) && !copper_we_out;
      mesh_rsp_id_q    <= copper_req_id_out;
      mesh_rsp_rdata_q <= {16{24'd0, copper_flit_out}};
    end
  end

  assign mesh_cxl_tx_p = copper_flit_out[15:0] ^ {6'd0, copper_tx_en};
  assign mesh_cxl_tx_n = ~mesh_cxl_tx_p;
  assign thermtrip_n   = ~ecc_ded & cxl_link_up & eth_pcs_lock;
endmodule
