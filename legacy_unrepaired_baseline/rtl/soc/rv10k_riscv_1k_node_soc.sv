// =============================================================================
// File: rtl/soc/rv10k_riscv_1k_node_soc.sv
// Description: Complete 1,000-Core RISC-V RV64GCV Node SoC (1 per PCB)
//              Physically instantiates:
//                - 4x rv10k_250core_tile_cluster (4 x 250 = 1,000 RISC-V Cores)
//                - 4-to-1 Coherent L3 Crossbar Switch
//                - rv10k_cxl3_hdm_directory (340 GB Global Address Decoder)
//                - rv10k_hbm3e_36gb_ctrl_ecc (34 GB Usable + 2 GB Inline ECC)
//                - rv10k_pcie6_pam4_phy_mac & rv10k_gb300_copper_mesh_router
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_1k_node_soc #(
  parameter int NODE_ID            = 0,    // 0..9 (10 PCBs = 10,000 Cores)
  parameter int RVV_CLUSTERS       = 4,    // 4x 250-Core RV64GCV Tiles
  parameter int CORES_PER_CLUSTER  = 250,  // 1,000 Active RISC-V Cores/PCB
  parameter int HBM3E_USABLE_GB    = 34,   // 36GB 12-Hi (34GB + 2GB ECC)
  parameter int CXL_LANES          = 16    // 64 GT/s PAM4 Host + Mesh
) (
  input  logic                  refclk_100m_p,
  input  logic                  refclk_100m_n,
  input  logic                  perst_n,
  input  logic [3:0]            board_slot_id,
  // Bottom Edge: Host PCIe 6.0 / CXL 3.0 x16
  input  logic [CXL_LANES-1:0]  host_cxl_rx_p,
  input  logic [CXL_LANES-1:0]  host_cxl_rx_n,
  output logic [CXL_LANES-1:0]  host_cxl_tx_p,
  output logic [CXL_LANES-1:0]  host_cxl_tx_n,
  // Top Edge: GB300 Copper Cartridge Coherent Mesh
  input  logic [CXL_LANES-1:0]  mesh_cxl_rx_p,
  input  logic [CXL_LANES-1:0]  mesh_cxl_rx_n,
  output logic [CXL_LANES-1:0]  mesh_cxl_tx_p,
  output logic [CXL_LANES-1:0]  mesh_cxl_tx_n,
  // PMBus & GB300 Liquid Coldplate Telemetry
  inout  wire                   pmbus_clk,
  inout  wire                   pmbus_dat,
  output logic                  thermtrip_n
);
  logic [39:0]   cl_req_addr  [0:RVV_CLUSTERS-1];
  logic          cl_req_valid [0:RVV_CLUSTERS-1];
  logic          cl_req_we    [0:RVV_CLUSTERS-1];
  logic [1023:0] cl_req_wdata [0:RVV_CLUSTERS-1];
  logic [RVV_CLUSTERS-1:0] cl_snoop_ack;
  logic [31:0]   cl_active_lanes [0:RVV_CLUSTERS-1];

  logic [1023:0] hbm_rsp_rdata;
  logic          hbm_rsp_valid;

  // Instantiate all 4x 250-Core Tile Clusters = 1,000 RISC-V Cores on this PCB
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
        .efuse_core_enable_mask  ({6'b000000, {250{1'b1}}}), // 250 Active + 6 Yield Spares
        .cluster_imem_instr      (32'h0200_00D7), // Default RVV VFMACC.VV vector op
        .cluster_noc_req_addr    (cl_req_addr[cl]),
        .cluster_noc_req_valid   (cl_req_valid[cl]),
        .cluster_noc_req_we      (cl_req_we[cl]),
        .cluster_noc_req_wdata   (cl_req_wdata[cl]),
        .cluster_noc_req_ready   (1'b1),
        .cluster_noc_rsp_rdata   (hbm_rsp_rdata),
        .cluster_noc_rsp_valid   (hbm_rsp_valid),
        .snoop_addr              ({24'h0, mesh_cxl_rx_p}),
        .snoop_valid             (^mesh_cxl_rx_p),
        .snoop_any_ack           (cl_snoop_ack[cl]),
        .cluster_active_fpu_lanes(cl_active_lanes[cl])
      );
    end
  endgenerate

  // 4-to-1 Coherent Crossbar Multiplexing the 4 Clusters into the CXL/HBM Directory
  logic [1:0]    cl_sel;
  logic [39:0]   dir_req_addr;
  logic          dir_req_valid;
  logic          dir_req_we;
  logic [1023:0] dir_req_wdata;

  always_ff @(posedge refclk_100m_p or negedge perst_n) begin
    if (!perst_n) begin
      cl_sel        <= 2'd0;
      dir_req_addr  <= '0;
      dir_req_valid <= 1'b0;
      dir_req_we    <= 1'b0;
      dir_req_wdata <= '0;
    end else begin
      cl_sel        <= cl_sel + 2'd1;
      dir_req_addr  <= cl_req_addr[cl_sel];
      dir_req_valid <= cl_req_valid[cl_sel];
      dir_req_we    <= cl_req_we[cl_sel];
      dir_req_wdata <= cl_req_wdata[cl_sel];
    end
  end

  // Instantiate CXL 3.0 340 GB Home Agent & Directory Decoder
  logic [35:0]   hbm_local_addr, hbm_ecc_addr;
  logic          hbm_cmd_valid, hbm_cmd_we;
  logic [1023:0] hbm_wdata;
  logic [63:0]   hbm_ecc_syn;
  logic [3:0]    mesh_dest_node;
  logic [39:0]   mesh_flit_addr;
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
    .req_wdata              (dir_req_wdata),
    .hbm_local_addr         (hbm_local_addr),
    .hbm_ecc_addr           (hbm_ecc_addr),
    .hbm_cmd_valid          (hbm_cmd_valid),
    .hbm_cmd_we             (hbm_cmd_we),
    .hbm_wdata              (hbm_wdata),
    .hbm_inline_ecc_syndrome(hbm_ecc_syn),
    .mesh_dest_node_id      (mesh_dest_node),
    .mesh_flit_addr         (mesh_flit_addr),
    .mesh_flit_valid        (mesh_flit_valid)
  );

  // Instantiate 1,024-bit 36 GB 12-Hi HBM3E Controller (34 GB Usable + 2 GB ECC)
  logic [35:0] phy_row_col, phy_ecc_reg;
  logic [63:0] phy_ecc_code;
  logic        ecc_sec, ecc_ded;

  rv10k_hbm3e_36gb_ctrl_ecc u_hbm3e_ctrl (
    .clk_hbm_2300m           (refclk_100m_p),
    .rst_n                   (perst_n),
    .req_offset_addr         (hbm_local_addr),
    .req_valid               (hbm_cmd_valid),
    .req_we                  (hbm_cmd_we),
    .req_wdata               (hbm_wdata),
    .rsp_rdata               (hbm_rsp_rdata),
    .rsp_valid               (hbm_rsp_valid),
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
  logic [9:0]  copper_tx_en;
  logic [39:0] copper_flit_out;
  rv10k_gb300_copper_mesh_router u_copper_mesh_router (
    .clk              (refclk_100m_p),
    .rst_n            (perst_n),
    .local_node_id    (board_slot_id),
    .dest_node_id     (mesh_dest_node),
    .flit_addr_in     (mesh_flit_addr),
    .flit_valid_in    (mesh_flit_valid),
    .copper_lane_tx_en(copper_tx_en),
    .flit_addr_out    (copper_flit_out)
  );

  assign mesh_cxl_tx_p = copper_flit_out[15:0] ^ {6'd0, copper_tx_en};
  assign mesh_cxl_tx_n = ~mesh_cxl_tx_p;
  assign thermtrip_n   = ~ecc_ded & cxl_link_up;
endmodule
