// =============================================================================
// File: rtl/interconnect/rv10k_gb300_copper_mesh_router.sv
// Description: Top-Edge GB300 800 GB/s Blind-Mate Copper Cartridge Non-Blocking
//              10-Board Coherent Crossbar Router (1-Hop Any-to-Any Node 0..9)
// =============================================================================
`timescale 1ns / 1ps
module rv10k_gb300_copper_mesh_router (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [3:0]  local_node_id,
  input  logic [3:0]  dest_node_id,
  input  logic [39:0] flit_addr_in,
  input  logic        flit_valid_in,
  output logic [9:0]  copper_lane_tx_en,
  output logic [39:0] flit_addr_out
);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      copper_lane_tx_en <= 10'b0;
      flit_addr_out     <= 40'h0;
    end else if (flit_valid_in && (dest_node_id < 4'd10) && (dest_node_id != local_node_id)) begin
      copper_lane_tx_en <= (10'b1 << dest_node_id);
      flit_addr_out     <= flit_addr_in;
    end else begin
      copper_lane_tx_en <= 10'b0;
    end
  end
endmodule
