`timescale 1ns / 1ps
// Unit testbench for rv10k_hbm3e_36gb_ctrl_ecc: real (72,64) SEC-DED per 64-bit word,
// single-bit correction (+demand scrub), double-bit detection, stored-check-bit errors, OOB guard.
module tb_rv10k_hbm3e_36gb_ctrl_ecc;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic [36:0]   req_offset_addr = 37'd0;
  logic          req_valid = 1'b0;
  logic          req_we = 1'b0;
  logic [9:0]    req_id = 10'd0;
  logic [1023:0] req_wdata = '0;
  logic [1:0]    inject_ecc_error = 2'b00;
  logic [1023:0] rsp_rdata;
  logic [9:0]    rsp_id;
  logic          rsp_valid;
  logic          addr_error;
  logic [36:0]   phy_row_col_addr;
  logic [36:0]   phy_ecc_region_addr;
  logic [127:0]  inline_ecc_code;
  logic          ecc_single_bit_corrected;
  logic          ecc_double_bit_fault;

  always #0.217 clk = ~clk;

  rv10k_hbm3e_36gb_ctrl_ecc dut (
    .clk_hbm_2300m(clk), .rst_n(rst_n), .req_offset_addr(req_offset_addr), .req_valid(req_valid),
    .req_we(req_we), .req_id(req_id), .req_wdata(req_wdata), .inject_ecc_error(inject_ecc_error),
    .rsp_rdata(rsp_rdata), .rsp_id(rsp_id), .rsp_valid(rsp_valid), .addr_error(addr_error),
    .phy_row_col_addr(phy_row_col_addr), .phy_ecc_region_addr(phy_ecc_region_addr),
    .inline_ecc_code(inline_ecc_code), .ecc_single_bit_corrected(ecc_single_bit_corrected),
    .ecc_double_bit_fault(ecc_double_bit_fault)
  );

  localparam [36:0] A = 37'h200;     // line index 4
  localparam int    L = 4;
  logic [1023:0] golden;
  integer errs, i, w;

  task wr(input [36:0] a, input [1023:0] d);
    begin
      req_offset_addr <= a; req_valid <= 1'b1; req_we <= 1'b1; req_id <= 10'd1; req_wdata <= d;
      @(posedge clk);
      req_valid <= 1'b0; req_we <= 1'b0;
      @(posedge clk);
    end
  endtask

  task rd(input [36:0] a, input [9:0] id, input [1:0] inj);
    begin
      req_offset_addr <= a; req_valid <= 1'b1; req_we <= 1'b0; req_id <= id; inject_ecc_error <= inj;
      @(posedge clk);
      req_valid <= 1'b0; inject_ecc_error <= 2'b00;
      @(posedge clk);
    end
  endtask

  task expect_read(input string name, input [1023:0] exp_data, input exp_sec, input exp_ded);
    begin
      if (!rsp_valid || ecc_single_bit_corrected !== exp_sec || ecc_double_bit_fault !== exp_ded ||
          (!exp_ded && rsp_rdata !== exp_data)) begin
        errs = errs + 1;
        $display("[FAIL] %s: valid=%b sec=%b(exp %b) ded=%b(exp %b) data_ok=%b", name, rsp_valid,
                 ecc_single_bit_corrected, exp_sec, ecc_double_bit_fault, exp_ded, (rsp_rdata === exp_data));
      end
    end
  endtask

  initial begin
    errs = 0;
    for (w = 0; w < 16; w = w + 1) golden[w*64 +: 64] = 64'h9E37_79B9_7F4A_7C15 * (w + 1);
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    wr(A, golden);
    rd(A, 10'd9, 2'b00);  expect_read("clean read", golden, 1'b0, 1'b0);
    if (rsp_id !== 10'd9) begin errs = errs + 1; $display("[FAIL] rsp_id"); end

    rd(A, 10'd9, 2'b01);  expect_read("injected SEC", golden, 1'b1, 1'b0);
    rd(A, 10'd9, 2'b10);  expect_read("injected DED", golden, 1'b0, 1'b1);

    // Real soft error in stored data, word 3 bit 5: corrected on read, then scrubbed
    dut.mem_array[L][3*64 + 5] = ~dut.mem_array[L][3*64 + 5];
    rd(A, 10'd2, 2'b00);  expect_read("stored data bit flip", golden, 1'b1, 1'b0);
    @(posedge clk);
    if (dut.mem_array[L] !== golden) begin errs = errs + 1; $display("[FAIL] demand scrub did not repair memory"); end
    rd(A, 10'd2, 2'b00);  expect_read("after scrub", golden, 1'b0, 1'b0);

    // Every single data-bit position of word 0 and each stored check bit (incl. overall parity) is corrected
    for (i = 0; i < 64; i = i + 1) begin
      dut.mem_array[L][i] = ~dut.mem_array[L][i];
      rd(A, 10'd3, 2'b00);
      expect_read("sweep data bit", golden, 1'b1, 1'b0);
      @(posedge clk);
    end
    for (i = 0; i < 8; i = i + 1) begin
      dut.ecc_array[L][i] = ~dut.ecc_array[L][i];
      rd(A, 10'd3, 2'b00);
      expect_read("sweep check bit", golden, 1'b1, 1'b0);
      dut.ecc_array[L][i] = ~dut.ecc_array[L][i];  // restore (a check-bit error is not scrubbed)
      @(posedge clk);
    end

    // Two flipped bits in the same word -> uncorrectable
    dut.mem_array[L][1*64 + 6] = ~dut.mem_array[L][1*64 + 6];
    dut.mem_array[L][1*64 + 7] = ~dut.mem_array[L][1*64 + 7];
    rd(A, 10'd4, 2'b00);  expect_read("double flip same word", golden, 1'b0, 1'b1);
    dut.mem_array[L] = golden;

    // One flipped bit in each of two different words -> both corrected
    dut.mem_array[L][2*64 + 1] = ~dut.mem_array[L][2*64 + 1];
    dut.mem_array[L][9*64 + 40] = ~dut.mem_array[L][9*64 + 40];
    rd(A, 10'd5, 2'b00);  expect_read("two words one flip each", golden, 1'b1, 1'b0);

    // Out of range
    rd(37'h19_0000_0000, 10'd6, 2'b00);
    if (!addr_error) begin errs = errs + 1; $display("[FAIL] OOB address not flagged"); end

    if (errs != 0) $fatal(1, "[FAIL] tb_rv10k_hbm3e_36gb_ctrl_ecc: %0d errors", errs);
    $display("[PASS] tb_rv10k_hbm3e_36gb_ctrl_ecc passed (real SEC-DED: 64 data + 8 check bit sweeps, DED, scrub).");
    $finish;
  end
endmodule
