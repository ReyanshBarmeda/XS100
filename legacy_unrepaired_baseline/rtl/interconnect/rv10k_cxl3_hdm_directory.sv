// =============================================================================
// File: rtl/interconnect/rv10k_cxl3_hdm_directory.sv
// Description: CXL 3.0 Type-2/3 Home Agent, 10-Board Global 340 GB Address
//              Decoder & Inline HBM3E ECC Engine (34 GB Usable + 2 GB ECC/Board)
// =============================================================================
`timescale 1ns / 1ps
module rv10k_cxl3_hdm_directory #(
  parameter int LOCAL_NODE_ID = 0,
  parameter int ADDR_WIDTH    = 40,
  parameter int DATA_WIDTH    = 1024
) (
  input  logic                  clk,
  input  logic                  rst_n,
  input  logic [3:0]            strap_node_id,
  input  logic [ADDR_WIDTH-1:0] req_global_addr,
  input  logic                  req_valid,
  input  logic                  req_we,
  input  logic [DATA_WIDTH-1:0] req_wdata,
  output logic [35:0]           hbm_local_addr,
  output logic [35:0]           hbm_ecc_addr,
  output logic                  hbm_cmd_valid,
  output logic                  hbm_cmd_we,
  output logic [DATA_WIDTH-1:0] hbm_wdata,
  output logic [63:0]           hbm_inline_ecc_syndrome,
  output logic [3:0]            mesh_dest_node_id,
  output logic [ADDR_WIDTH-1:0] mesh_flit_addr,
  output logic                  mesh_flit_valid
);
  // Each PCB owns a contiguous 34 GB (0x08_8000_0000 byte) slice of the 340 GB space
  logic [3:0]  target_node;
  logic [35:0] local_offset;

  always_comb begin
    target_node  = req_global_addr / 40'h08_8000_0000;
    local_offset = req_global_addr % 40'h08_8000_0000;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      hbm_local_addr          <= '0;
      hbm_ecc_addr            <= '0;
      hbm_cmd_valid           <= 1'b0;
      hbm_cmd_we              <= 1'b0;
      hbm_wdata               <= '0;
      hbm_inline_ecc_syndrome <= '0;
      mesh_dest_node_id       <= '0;
      mesh_flit_addr          <= '0;
      mesh_flit_valid         <= 1'b0;
    end else if (req_valid) begin
      if (target_node == strap_node_id) begin
        hbm_local_addr          <= local_offset;
        hbm_ecc_addr            <= 36'h8_8000_0000 + (local_offset >> 4);
        hbm_cmd_valid           <= 1'b1;
        hbm_cmd_we              <= req_we;
        hbm_wdata               <= req_wdata;
        hbm_inline_ecc_syndrome <= ^req_wdata[63:0] ^ req_global_addr[39:0];
        mesh_flit_valid         <= 1'b0;
      end else begin
        mesh_dest_node_id       <= target_node;
        mesh_flit_addr          <= req_global_addr;
        mesh_flit_valid         <= 1'b1;
        hbm_cmd_valid           <= 1'b0;
      end
    end else begin
      hbm_cmd_valid   <= 1'b0;
      mesh_flit_valid <= 1'b0;
    end
  end
endmodule
