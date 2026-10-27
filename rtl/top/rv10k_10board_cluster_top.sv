// =============================================================================
// File: rtl/top/rv10k_10board_cluster_top.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: Parameterized Multi-Board Modular Cluster Top-Level Integration
//              Default full-scale parameters:
//                NUM_BOARDS = 10, CLUSTERS_PER_BOARD = 4, CORES_PER_CLUSTER = 250
//                (10 PCBs x 4 Clusters/PCB x 250 Cores/Cluster = 10,000 Cores)
//              Scalable down (e.g., NUM_BOARDS=1, CLUSTERS_PER_BOARD=1, CORES_PER_CLUSTER=2)
//              for single-board FPGA prototyping and fast RTL simulation.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_10board_cluster_top #(
  parameter int NUM_BOARDS         = 10,
  parameter int CLUSTERS_PER_BOARD = 4,
  parameter int CORES_PER_CLUSTER  = 250
) (
  input  logic                    master_refclk_100m_p,
  input  logic                    master_refclk_100m_n,
  input  logic                    cluster_perst_n,
  input  logic [15:0]             host_root_cxl_rx_p [0:NUM_BOARDS-1],
  input  logic [15:0]             host_root_cxl_rx_n [0:NUM_BOARDS-1],
  output logic [15:0]             host_root_cxl_tx_p [0:NUM_BOARDS-1],
  output logic [15:0]             host_root_cxl_tx_n [0:NUM_BOARDS-1],
  output logic [NUM_BOARDS-1:0]   node_thermtrip_n
);
  logic [15:0] backplane_mesh_tx_p [0:NUM_BOARDS-1];
  logic [15:0] backplane_mesh_tx_n [0:NUM_BOARDS-1];
  logic [15:0] backplane_mesh_rx_p [0:NUM_BOARDS-1];
  logic [15:0] backplane_mesh_rx_n [0:NUM_BOARDS-1];

  // GB300 Blind-Mate Copper Cartridge Backplane Ring/Mesh Wiring
  genvar m;
  generate
    for (m = 0; m < NUM_BOARDS; m++) begin : gen_copper_backplane_links
      localparam int NEXT_BOARD = (m + 1) % NUM_BOARDS;
      assign backplane_mesh_rx_p[NEXT_BOARD] = backplane_mesh_tx_p[m];
      assign backplane_mesh_rx_n[NEXT_BOARD] = backplane_mesh_tx_n[m];
    end
  endgenerate

  // Instantiate Modular Node PCBs (default 10 Boards x 1,000 Cores/Board)
  genvar b;
  generate
    for (b = 0; b < NUM_BOARDS; b++) begin : gen_riscv_node_pcb
      wire pmbus_c, pmbus_d;
      rv10k_riscv_1k_node_soc #(
        .NODE_ID          (b),
        .RVV_CLUSTERS     (CLUSTERS_PER_BOARD),
        .CORES_PER_CLUSTER(CORES_PER_CLUSTER),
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
