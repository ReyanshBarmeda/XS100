// =============================================================================
// File: rtl/top/rv10k_10board_cluster_top.sv
// Description: Full 10-PCB Modular Cluster Top-Level Integration
//              Physically instantiates:
//                10 PCBs x 4 Clusters/PCB x 250 Cores/Cluster
//                = 10,000 Active 64-bit RISC-V RV64GCV + 1024b RVV 1.0 Cores
//                & 10 x 34 GB = 340 GB Unified Coherent HBM3E (360 GB Raw)
// =============================================================================
`timescale 1ns / 1ps
module rv10k_10board_cluster_top (
  input  logic        master_refclk_100m_p,
  input  logic        master_refclk_100m_n,
  input  logic        cluster_perst_n,
  input  logic [15:0] host_root_cxl_rx_p [0:9],
  input  logic [15:0] host_root_cxl_rx_n [0:9],
  output logic [15:0] host_root_cxl_tx_p [0:9],
  output logic [15:0] host_root_cxl_tx_n [0:9],
  output logic [9:0]  node_thermtrip_n
);
  logic [15:0] backplane_mesh_tx_p [0:9];
  logic [15:0] backplane_mesh_tx_n [0:9];
  logic [15:0] backplane_mesh_rx_p [0:9];
  logic [15:0] backplane_mesh_rx_n [0:9];

  // GB300 10-Slot Blind-Mate Copper Cartridge Backplane All-to-All Ring/Mesh Wiring
  genvar m;
  generate
    for (m = 0; m < 10; m++) begin : gen_copper_backplane_links
      localparam int NEXT_BOARD = (m + 1) % 10;
      assign backplane_mesh_rx_p[NEXT_BOARD] = backplane_mesh_tx_p[m];
      assign backplane_mesh_rx_n[NEXT_BOARD] = backplane_mesh_tx_n[m];
    end
  endgenerate

  // Instantiate All 10 Modular RISC-V Node PCBs (1,000 Cores + 34 GB HBM3E each)
  genvar b;
  generate
    for (b = 0; b < 10; b++) begin : gen_riscv_node_pcb
      wire pmbus_c, pmbus_d;
      rv10k_riscv_1k_node_soc #(
        .NODE_ID          (b),
        .RVV_CLUSTERS     (4),
        .CORES_PER_CLUSTER(250),
        .HBM3E_USABLE_GB  (34),
        .CXL_LANES        (16)
      ) u_node_pcb (
        .refclk_100m_p (master_refclk_100m_p),
        .refclk_100m_n (master_refclk_100m_n),
        .perst_n       (cluster_perst_n),
        .board_slot_id (b[3:0]),
        .host_cxl_rx_p (host_root_cxl_rx_p[b]),
        .host_cxl_rx_n (host_root_cxl_rx_n[b]),
        .host_cxl_tx_p (host_root_cxl_tx_p[b]),
        .host_cxl_tx_n (host_root_cxl_tx_n[b]),
        .mesh_cxl_rx_p (backplane_mesh_rx_p[b]),
        .mesh_cxl_rx_n (backplane_mesh_rx_n[b]),
        .mesh_cxl_tx_p (backplane_mesh_tx_p[b]),
        .mesh_cxl_tx_n (backplane_mesh_tx_n[b]),
        .pmbus_clk     (pmbus_c),
        .pmbus_dat     (pmbus_d),
        .thermtrip_n   (node_thermtrip_n[b])
      );
    end
  endgenerate
endmodule
