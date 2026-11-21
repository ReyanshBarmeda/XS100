`timescale 1ns / 1ps
// Unit Testbench for rv10k_cxl3_hdm_directory (Local vs Remote 100 GiB slice decoding)
module tb_rv10k_cxl3_hdm_directory;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic [3:0]    strap_node_id = 4'd0;
  logic [39:0]   req_global_addr = 40'd0;
  logic          req_valid = 1'b0;
  logic          req_we = 1'b0;
  logic [9:0]    req_id = 10'd0;
  logic [1023:0] req_wdata = '0;
  logic [35:0]   hbm_local_addr;
  logic [35:0]   hbm_ecc_addr;
  logic          hbm_cmd_valid;
  logic          hbm_cmd_we;
  logic [9:0]    hbm_req_id;
  logic [1023:0] hbm_wdata;
  logic [63:0]   hbm_inline_ecc_syndrome;
  logic [3:0]    mesh_dest_node_id;
  logic [39:0]   mesh_flit_addr;
  logic          mesh_flit_we;
  logic [9:0]    mesh_flit_req_id;
  logic [1023:0] mesh_flit_wdata;
  logic          mesh_flit_valid;

  always #0.5 clk = ~clk;

  rv10k_cxl3_hdm_directory dut (
    .clk                    (clk),
    .rst_n                  (rst_n),
    .strap_node_id          (strap_node_id),
    .req_global_addr        (req_global_addr),
    .req_valid              (req_valid),
    .req_we                 (req_we),
    .req_id                 (req_id),
    .req_wdata              (req_wdata),
    .hbm_local_addr         (hbm_local_addr),
    .hbm_ecc_addr           (hbm_ecc_addr),
    .hbm_cmd_valid          (hbm_cmd_valid),
    .hbm_cmd_we             (hbm_cmd_we),
    .hbm_req_id             (hbm_req_id),
    .hbm_wdata              (hbm_wdata),
    .hbm_inline_ecc_syndrome(hbm_inline_ecc_syndrome),
    .mesh_dest_node_id      (mesh_dest_node_id),
    .mesh_flit_addr         (mesh_flit_addr),
    .mesh_flit_we           (mesh_flit_we),
    .mesh_flit_req_id       (mesh_flit_req_id),
    .mesh_flit_wdata        (mesh_flit_wdata),
    .mesh_flit_valid        (mesh_flit_valid)
  );

  initial begin
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    // Remote request to Node 2 (2 * 100 GiB = 0x32_0000_0000 + 0x400)
    @(posedge clk);
    req_global_addr <= 40'h32_0000_0400; req_valid <= 1'b1; req_we <= 1'b1; req_id <= 10'd12;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!mesh_flit_valid || mesh_dest_node_id !== 4'd2 || hbm_cmd_valid)
      $fatal(1, "[FAIL] CXL directory remote slice routing mismatch");
    $display("[PASS] tb_rv10k_cxl3_hdm_directory passed.");
    $finish;
  end
endmodule
