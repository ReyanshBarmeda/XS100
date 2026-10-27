`timescale 1ns / 1ps
// Unit Testbench for rv10k_gb300_copper_mesh_router (1-hop crossbar flit routing)
module tb_rv10k_gb300_copper_mesh_router;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic [3:0]    local_node_id = 4'd0;
  logic [3:0]    dest_node_id = 4'd5;
  logic [39:0]   flit_addr_in = 40'h2A_8000_0100;
  logic          flit_we_in = 1'b1;
  logic [9:0]    flit_req_id_in = 10'd7;
  logic [1023:0] flit_wdata_in = {32{32'h1234_5678}};
  logic          flit_valid_in = 1'b0;
  logic [9:0]    copper_lane_tx_en;
  logic [39:0]   flit_addr_out;
  logic          flit_we_out;
  logic [9:0]    flit_req_id_out;
  logic [1023:0] flit_wdata_out;

  always #0.5 clk = ~clk;

  rv10k_gb300_copper_mesh_router dut (
    .clk              (clk),
    .rst_n            (rst_n),
    .local_node_id    (local_node_id),
    .dest_node_id     (dest_node_id),
    .flit_addr_in     (flit_addr_in),
    .flit_we_in       (flit_we_in),
    .flit_req_id_in   (flit_req_id_in),
    .flit_wdata_in    (flit_wdata_in),
    .flit_valid_in    (flit_valid_in),
    .copper_lane_tx_en(copper_lane_tx_en),
    .flit_addr_out    (flit_addr_out),
    .flit_we_out      (flit_we_out),
    .flit_req_id_out  (flit_req_id_out),
    .flit_wdata_out   (flit_wdata_out)
  );

  initial begin
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    flit_valid_in <= 1'b1;
    @(posedge clk);
    flit_valid_in <= 1'b0;
    @(posedge clk);
    if (copper_lane_tx_en !== 10'b00_0010_0000 || flit_req_id_out !== 10'd7 || !flit_we_out)
      $fatal(1, "[FAIL] Copper mesh router output mismatch");
    $display("[PASS] tb_rv10k_gb300_copper_mesh_router passed.");
    $finish;
  end
endmodule
