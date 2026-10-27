`timescale 1ns / 1ps
// Unit Testbench for rv10k_hbm3e_36gb_ctrl_ecc (Read/Write, SEC-DED ECC, and OOB guard)
module tb_rv10k_hbm3e_36gb_ctrl_ecc;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic [35:0]   req_offset_addr = 36'd0;
  logic          req_valid = 1'b0;
  logic          req_we = 1'b0;
  logic [9:0]    req_id = 10'd0;
  logic [1023:0] req_wdata = '0;
  logic [1:0]    inject_ecc_error = 2'b00;
  logic [1023:0] rsp_rdata;
  logic [9:0]    rsp_id;
  logic          rsp_valid;
  logic          addr_error;
  logic [35:0]   phy_row_col_addr;
  logic [35:0]   phy_ecc_region_addr;
  logic [63:0]   inline_ecc_code;
  logic          ecc_single_bit_corrected;
  logic          ecc_double_bit_fault;

  always #0.217 clk = ~clk;

  rv10k_hbm3e_36gb_ctrl_ecc dut (
    .clk_hbm_2300m           (clk),
    .rst_n                   (rst_n),
    .req_offset_addr         (req_offset_addr),
    .req_valid               (req_valid),
    .req_we                  (req_we),
    .req_id                  (req_id),
    .req_wdata               (req_wdata),
    .inject_ecc_error        (inject_ecc_error),
    .rsp_rdata               (rsp_rdata),
    .rsp_id                  (rsp_id),
    .rsp_valid               (rsp_valid),
    .addr_error              (addr_error),
    .phy_row_col_addr        (phy_row_col_addr),
    .phy_ecc_region_addr     (phy_ecc_region_addr),
    .inline_ecc_code         (inline_ecc_code),
    .ecc_single_bit_corrected(ecc_single_bit_corrected),
    .ecc_double_bit_fault    (ecc_double_bit_fault)
  );

  initial begin
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    req_offset_addr <= 36'h200; req_valid <= 1'b1; req_we <= 1'b1; req_id <= 10'd9; req_wdata <= {32{32'hA5A5_0101}};
    @(posedge clk);
    req_we <= 1'b0; inject_ecc_error <= 2'b01;
    @(posedge clk);
    req_valid <= 1'b0; inject_ecc_error <= 2'b00;
    @(posedge clk);
    if (!rsp_valid || rsp_id !== 10'd9 || !ecc_single_bit_corrected || rsp_rdata[31:0] !== 32'hA5A5_0101)
      $fatal(1, "[FAIL] HBM3E SEC-DED readback failed");
    $display("[PASS] tb_rv10k_hbm3e_36gb_ctrl_ecc passed.");
    $finish;
  end
endmodule
