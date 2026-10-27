// =============================================================================
// File: rtl/top/rv10k_10board_cluster_top.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: Parameterized Multi-Board Modular Cluster Top-Level Integration
//              Default full-scale parameters:
//                NUM_BOARDS = 10, CLUSTERS_PER_BOARD = 4, CORES_PER_CLUSTER = 250
//                (10 PCBs x 4 Clusters/PCB x 250 Cores/Cluster = 10,000 Cores)
//              Scalable down (e.g., NUM_BOARDS=2, CLUSTERS_PER_BOARD=2, CORES_PER_CLUSTER=2)
//              for single/multi-board FPGA prototyping and fast RTL simulation.
//              Connects the full any-to-any GB300 coherent request & response
//              crossbar across all `NUM_BOARDS` node SoCs so remote cross-board
//              writes and reads execute on the target board's actual HBM3E
//              memory and return the actual remote data and matching `req_id`.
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
  output logic [NUM_BOARDS-1:0]   node_thermtrip_n,
  // Optional Node 0 100GbE QSFP28 & Verification Control Ports (with safe defaults)
  input  logic                    node0_eth_clk_i          = 1'b0,
  input  logic                    node0_use_sep_eth_clk_i  = 1'b0,
  input  logic [255:0]            node0_qsfp28_rx_data_i   = 256'd0,
  input  logic [31:0]             node0_qsfp28_rx_keep_i   = 32'hFFFF_FFFF,
  input  logic                    node0_qsfp28_rx_valid_i  = 1'b0,
  input  logic                    node0_qsfp28_rx_last_i   = 1'b0,
  output logic                    node0_qsfp28_rx_ready_o,
  output logic [255:0]            node0_qsfp28_tx_data_o,
  output logic [31:0]             node0_qsfp28_tx_keep_o,
  output logic                    node0_qsfp28_tx_valid_o,
  output logic                    node0_qsfp28_tx_last_o,
  input  logic                    node0_qsfp28_tx_ready_i  = 1'b1,
  input  logic                    node0_kernel_start_i     = 1'b0,
  input  logic [39:0]             node0_pc_init_i          = 40'd0,
  input  logic [31:0]             node0_imem_instr_i       = 32'd0,
  input  logic [1:0]              node0_inject_ecc_error_i = 2'b00,
  input  logic                    node0_block_hbm_rsp_i    = 1'b0,
  output logic                    node0_all_done_o,
  output logic                    node0_any_exception_o
);
  logic [15:0] backplane_mesh_tx_p [0:NUM_BOARDS-1];
  logic [15:0] backplane_mesh_tx_n [0:NUM_BOARDS-1];
  logic [15:0] backplane_mesh_rx_p [0:NUM_BOARDS-1];
  logic [15:0] backplane_mesh_rx_n [0:NUM_BOARDS-1];

  // Inter-Board Coherent Fabric Wires
  logic [9:0]    fab_req_dest_mask [0:NUM_BOARDS-1];
  logic [3:0]    fab_req_src_node  [0:NUM_BOARDS-1];
  logic [39:0]   fab_req_addr      [0:NUM_BOARDS-1];
  logic          fab_req_we        [0:NUM_BOARDS-1];
  logic [9:0]    fab_req_id        [0:NUM_BOARDS-1];
  logic [1023:0] fab_req_wdata     [0:NUM_BOARDS-1];
  logic [15:0]   fab_req_wstrb     [0:NUM_BOARDS-1];
  logic          fab_req_ready     [0:NUM_BOARDS-1];

  logic          fab_rx_req_valid  [0:NUM_BOARDS-1];
  logic [3:0]    fab_rx_req_src    [0:NUM_BOARDS-1];
  logic [39:0]   fab_rx_req_addr   [0:NUM_BOARDS-1];
  logic          fab_rx_req_we     [0:NUM_BOARDS-1];
  logic [9:0]    fab_rx_req_id     [0:NUM_BOARDS-1];
  logic [1023:0] fab_rx_req_wdata  [0:NUM_BOARDS-1];
  logic [15:0]   fab_rx_req_wstrb  [0:NUM_BOARDS-1];
  logic          fab_rx_req_ready  [0:NUM_BOARDS-1];

  logic          fab_tx_rsp_valid  [0:NUM_BOARDS-1];
  logic [3:0]    fab_tx_rsp_dst    [0:NUM_BOARDS-1];
  logic [9:0]    fab_tx_rsp_id     [0:NUM_BOARDS-1];
  logic [1023:0] fab_tx_rsp_rdata  [0:NUM_BOARDS-1];
  logic          fab_tx_rsp_err    [0:NUM_BOARDS-1];
  logic          fab_tx_rsp_ready  [0:NUM_BOARDS-1];

  logic          fab_rx_rsp_valid  [0:NUM_BOARDS-1];
  logic [9:0]    fab_rx_rsp_id     [0:NUM_BOARDS-1];
  logic [1023:0] fab_rx_rsp_rdata  [0:NUM_BOARDS-1];
  logic          fab_rx_rsp_err    [0:NUM_BOARDS-1];

  // Unroutable remote board fault return (when dest_node >= NUM_BOARDS in scaled builds)
  logic          unroutable_rsp_q  [0:NUM_BOARDS-1];
  logic [9:0]    unroutable_id_q   [0:NUM_BOARDS-1];

  // GB300 Blind-Mate Copper Cartridge Backplane Ring/Mesh Wiring
  genvar m;
  generate
    for (m = 0; m < NUM_BOARDS; m++) begin : gen_copper_backplane_links
      localparam int NEXT_BOARD = (m + 1) % NUM_BOARDS;
      assign backplane_mesh_rx_p[NEXT_BOARD] = backplane_mesh_tx_p[m];
      assign backplane_mesh_rx_n[NEXT_BOARD] = backplane_mesh_tx_n[m];
    end
  endgenerate

  // Any-to-Any Coherent Backplane Request & Response Crossbar
  always_comb begin
    for (int i = 0; i < NUM_BOARDS; i++) begin
      fab_rx_req_valid[i] = 1'b0;
      fab_rx_req_src[i]   = 4'd0;
      fab_rx_req_addr[i]  = 40'd0;
      fab_rx_req_we[i]    = 1'b0;
      fab_rx_req_id[i]    = 10'd0;
      fab_rx_req_wdata[i] = '0;
      fab_rx_req_wstrb[i] = 16'hFFFF;
      fab_req_ready[i]    = 1'b1;

      fab_rx_rsp_valid[i] = unroutable_rsp_q[i];
      fab_rx_rsp_id[i]    = unroutable_id_q[i];
      fab_rx_rsp_rdata[i] = '0;
      fab_rx_rsp_err[i]   = unroutable_rsp_q[i];
      fab_tx_rsp_ready[i] = 1'b1;
    end

    // 1. Route Remote Requests: Source Board `s` -> Destination Board `d`
    for (int d = 0; d < NUM_BOARDS; d++) begin
      logic found_req;
      int   win_s;
      found_req = 1'b0;
      win_s     = 0;
      for (int s = 0; s < NUM_BOARDS; s++) begin
        if (!found_req && fab_req_dest_mask[s][d]) begin
          found_req = 1'b1;
          win_s     = s;
        end
      end
      if (found_req) begin
        fab_rx_req_valid[d] = 1'b1;
        fab_rx_req_src[d]   = fab_req_src_node[win_s];
        fab_rx_req_addr[d]  = fab_req_addr[win_s];
        fab_rx_req_we[d]    = fab_req_we[win_s];
        fab_rx_req_id[d]    = fab_req_id[win_s];
        fab_rx_req_wdata[d] = fab_req_wdata[win_s];
        fab_rx_req_wstrb[d] = fab_req_wstrb[win_s];
      end
      for (int s = 0; s < NUM_BOARDS; s++) begin
        if (fab_req_dest_mask[s][d]) begin
          fab_req_ready[s] = found_req && (win_s == s) && fab_rx_req_ready[d];
        end
      end
    end

    // 2. Route Remote Read Responses: Target Board `s_rsp` -> Requesting Board `d_rsp`
    for (int d_rsp = 0; d_rsp < NUM_BOARDS; d_rsp++) begin
      if (!unroutable_rsp_q[d_rsp]) begin
        logic found_rsp;
        int   win_r;
        found_rsp = 1'b0;
        win_r     = 0;
        for (int s_rsp = 0; s_rsp < NUM_BOARDS; s_rsp++) begin
          if (!found_rsp && fab_tx_rsp_valid[s_rsp] && (fab_tx_rsp_dst[s_rsp] == 4'(d_rsp))) begin
            found_rsp = 1'b1;
            win_r     = s_rsp;
          end
        end
        if (found_rsp) begin
          fab_rx_rsp_valid[d_rsp] = 1'b1;
          fab_rx_rsp_id[d_rsp]    = fab_tx_rsp_id[win_r];
          fab_rx_rsp_rdata[d_rsp] = fab_tx_rsp_rdata[win_r];
          fab_rx_rsp_err[d_rsp]   = fab_tx_rsp_err[win_r];
        end
        for (int s_rsp = 0; s_rsp < NUM_BOARDS; s_rsp++) begin
          if (fab_tx_rsp_valid[s_rsp] && (fab_tx_rsp_dst[s_rsp] == 4'(d_rsp))) begin
            fab_tx_rsp_ready[s_rsp] = found_rsp && (win_r == s_rsp);
          end
        end
      end else begin
        for (int s_rsp = 0; s_rsp < NUM_BOARDS; s_rsp++) begin
          if (fab_tx_rsp_valid[s_rsp] && (fab_tx_rsp_dst[s_rsp] == 4'(d_rsp))) begin
            fab_tx_rsp_ready[s_rsp] = 1'b0;
          end
        end
      end
    end
  end

  // Generate error response if a board addresses a non-existent board index >= NUM_BOARDS
  always_ff @(posedge master_refclk_100m_p or negedge cluster_perst_n) begin
    if (!cluster_perst_n) begin
      for (int i = 0; i < NUM_BOARDS; i++) begin
        unroutable_rsp_q[i] <= 1'b0;
        unroutable_id_q[i]  <= 10'd0;
      end
    end else begin
      for (int i = 0; i < NUM_BOARDS; i++) begin
        logic [9:0] high_mask;
        high_mask = fab_req_dest_mask[i] & ~((10'd1 << NUM_BOARDS) - 10'd1);
        if ((|high_mask) && !fab_req_we[i]) begin
          unroutable_rsp_q[i] <= 1'b1;
          unroutable_id_q[i]  <= fab_req_id[i];
        end else begin
          unroutable_rsp_q[i] <= 1'b0;
        end
      end
    end
  end

  // Instantiate Modular Node PCBs (default 10 Boards x 1,000 Cores/Board)
  genvar b;
  generate
    for (b = 0; b < NUM_BOARDS; b++) begin : gen_riscv_node_pcb
      wire pmbus_c, pmbus_d;
      logic        unused_rx_ready, unused_tx_valid, unused_tx_last, unused_done, unused_exc;
      logic [255:0] unused_tx_data;
      logic [31:0]  unused_tx_keep;

      if (b == 0) begin : gen_node0_inst
        rv10k_riscv_1k_node_soc #(
          .NODE_ID          (b),
          .RVV_CLUSTERS     (CLUSTERS_PER_BOARD),
          .CORES_PER_CLUSTER(CORES_PER_CLUSTER),
          .HBM3E_USABLE_GB  (34),
          .CXL_LANES        (16)
        ) u_node_pcb (
          .refclk_100m_p           (master_refclk_100m_p),
          .refclk_100m_n           (master_refclk_100m_n),
          .perst_n                 (cluster_perst_n),
          .board_slot_id           (b[3:0]),
          .host_cxl_rx_p           (host_root_cxl_rx_p[b]),
          .host_cxl_rx_n           (host_root_cxl_rx_n[b]),
          .host_cxl_tx_p           (host_root_cxl_tx_p[b]),
          .host_cxl_tx_n           (host_root_cxl_tx_n[b]),
          .mesh_cxl_rx_p           (backplane_mesh_rx_p[b]),
          .mesh_cxl_rx_n           (backplane_mesh_rx_n[b]),
          .mesh_cxl_tx_p           (backplane_mesh_tx_p[b]),
          .mesh_cxl_tx_n           (backplane_mesh_tx_n[b]),
          .pmbus_clk               (pmbus_c),
          .pmbus_dat               (pmbus_d),
          .thermtrip_n             (node_thermtrip_n[b]),
          .eth_clk_i               (node0_eth_clk_i),
          .use_sep_eth_clk_i       (node0_use_sep_eth_clk_i),
          .qsfp28_rx_data_i        (node0_qsfp28_rx_data_i),
          .qsfp28_rx_keep_i        (node0_qsfp28_rx_keep_i),
          .qsfp28_rx_valid_i       (node0_qsfp28_rx_valid_i),
          .qsfp28_rx_last_i        (node0_qsfp28_rx_last_i),
          .qsfp28_rx_ready_o       (node0_qsfp28_rx_ready_o),
          .qsfp28_tx_data_o        (node0_qsfp28_tx_data_o),
          .qsfp28_tx_keep_o        (node0_qsfp28_tx_keep_o),
          .qsfp28_tx_valid_o       (node0_qsfp28_tx_valid_o),
          .qsfp28_tx_last_o        (node0_qsfp28_tx_last_o),
          .qsfp28_tx_ready_i       (node0_qsfp28_tx_ready_i),
          .soc_ext_kernel_start_i  (node0_kernel_start_i),
          .soc_ext_pc_init_i       (node0_pc_init_i),
          .soc_imem_instr_i        (node0_imem_instr_i),
          .soc_inject_ecc_error_i  (node0_inject_ecc_error_i),
          .soc_block_hbm_rsp_i     (node0_block_hbm_rsp_i),
          .soc_all_done_o          (node0_all_done_o),
          .soc_any_exception_o     (node0_any_exception_o),
          .fabric_req_dest_mask_o  (fab_req_dest_mask[b]),
          .fabric_req_src_node_o   (fab_req_src_node[b]),
          .fabric_req_addr_o       (fab_req_addr[b]),
          .fabric_req_we_o         (fab_req_we[b]),
          .fabric_req_id_o         (fab_req_id[b]),
          .fabric_req_wdata_o      (fab_req_wdata[b]),
          .fabric_req_wstrb_o      (fab_req_wstrb[b]),
          .fabric_req_ready_i      (fab_req_ready[b]),
          .fabric_rx_req_valid_i   (fab_rx_req_valid[b]),
          .fabric_rx_req_src_node_i(fab_rx_req_src[b]),
          .fabric_rx_req_addr_i    (fab_rx_req_addr[b]),
          .fabric_rx_req_we_i      (fab_rx_req_we[b]),
          .fabric_rx_req_id_i      (fab_rx_req_id[b]),
          .fabric_rx_req_wdata_i   (fab_rx_req_wdata[b]),
          .fabric_rx_req_wstrb_i   (fab_rx_req_wstrb[b]),
          .fabric_rx_req_ready_o   (fab_rx_req_ready[b]),
          .fabric_tx_rsp_valid_o   (fab_tx_rsp_valid[b]),
          .fabric_tx_rsp_dst_node_o(fab_tx_rsp_dst[b]),
          .fabric_tx_rsp_id_o      (fab_tx_rsp_id[b]),
          .fabric_tx_rsp_rdata_o   (fab_tx_rsp_rdata[b]),
          .fabric_tx_rsp_err_o     (fab_tx_rsp_err[b]),
          .fabric_tx_rsp_ready_i   (fab_tx_rsp_ready[b]),
          .fabric_rx_rsp_valid_i   (fab_rx_rsp_valid[b]),
          .fabric_rx_rsp_id_i      (fab_rx_rsp_id[b]),
          .fabric_rx_rsp_rdata_i   (fab_rx_rsp_rdata[b]),
          .fabric_rx_rsp_err_i     (fab_rx_rsp_err[b])
        );
      end else begin : gen_other_node_inst
        rv10k_riscv_1k_node_soc #(
          .NODE_ID          (b),
          .RVV_CLUSTERS     (CLUSTERS_PER_BOARD),
          .CORES_PER_CLUSTER(CORES_PER_CLUSTER),
          .HBM3E_USABLE_GB  (34),
          .CXL_LANES        (16)
        ) u_node_pcb (
          .refclk_100m_p           (master_refclk_100m_p),
          .refclk_100m_n           (master_refclk_100m_n),
          .perst_n                 (cluster_perst_n),
          .board_slot_id           (b[3:0]),
          .host_cxl_rx_p           (host_root_cxl_rx_p[b]),
          .host_cxl_rx_n           (host_root_cxl_rx_n[b]),
          .host_cxl_tx_p           (host_root_cxl_tx_p[b]),
          .host_cxl_tx_n           (host_root_cxl_tx_n[b]),
          .mesh_cxl_rx_p           (backplane_mesh_rx_p[b]),
          .mesh_cxl_rx_n           (backplane_mesh_rx_n[b]),
          .mesh_cxl_tx_p           (backplane_mesh_tx_p[b]),
          .mesh_cxl_tx_n           (backplane_mesh_tx_n[b]),
          .pmbus_clk               (pmbus_c),
          .pmbus_dat               (pmbus_d),
          .thermtrip_n             (node_thermtrip_n[b]),
          .qsfp28_rx_ready_o       (unused_rx_ready),
          .qsfp28_tx_data_o        (unused_tx_data),
          .qsfp28_tx_keep_o        (unused_tx_keep),
          .qsfp28_tx_valid_o       (unused_tx_valid),
          .qsfp28_tx_last_o        (unused_tx_last),
          .soc_all_done_o          (unused_done),
          .soc_any_exception_o     (unused_exc),
          .fabric_req_dest_mask_o  (fab_req_dest_mask[b]),
          .fabric_req_src_node_o   (fab_req_src_node[b]),
          .fabric_req_addr_o       (fab_req_addr[b]),
          .fabric_req_we_o         (fab_req_we[b]),
          .fabric_req_id_o         (fab_req_id[b]),
          .fabric_req_wdata_o      (fab_req_wdata[b]),
          .fabric_req_wstrb_o      (fab_req_wstrb[b]),
          .fabric_req_ready_i      (fab_req_ready[b]),
          .fabric_rx_req_valid_i   (fab_rx_req_valid[b]),
          .fabric_rx_req_src_node_i(fab_rx_req_src[b]),
          .fabric_rx_req_addr_i    (fab_rx_req_addr[b]),
          .fabric_rx_req_we_i      (fab_rx_req_we[b]),
          .fabric_rx_req_id_i      (fab_rx_req_id[b]),
          .fabric_rx_req_wdata_i   (fab_rx_req_wdata[b]),
          .fabric_rx_req_wstrb_i   (fab_rx_req_wstrb[b]),
          .fabric_rx_req_ready_o   (fab_rx_req_ready[b]),
          .fabric_tx_rsp_valid_o   (fab_tx_rsp_valid[b]),
          .fabric_tx_rsp_dst_node_o(fab_tx_rsp_dst[b]),
          .fabric_tx_rsp_id_o      (fab_tx_rsp_id[b]),
          .fabric_tx_rsp_rdata_o   (fab_tx_rsp_rdata[b]),
          .fabric_tx_rsp_err_o     (fab_tx_rsp_err[b]),
          .fabric_tx_rsp_ready_i   (fab_tx_rsp_ready[b]),
          .fabric_rx_rsp_valid_i   (fab_rx_rsp_valid[b]),
          .fabric_rx_rsp_id_i      (fab_rx_rsp_id[b]),
          .fabric_rx_rsp_rdata_i   (fab_rx_rsp_rdata[b]),
          .fabric_rx_rsp_err_i     (fab_rx_rsp_err[b])
        );
      end
    end
  endgenerate
endmodule
