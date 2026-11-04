`timescale 1ns / 1ps
// Unit Testbench for rv10k_riscv_alu_fpu (64-bit integer ALU & RV64M MUL/MULH/DIV/REM)
module tb_rv10k_riscv_alu_fpu;
  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        req_valid = 1'b0;
  logic [4:0]  rd_in = 5'd0;
  logic [3:0]  alu_func = 4'd0;
  logic        is_muldiv = 1'b0;
  logic [63:0] rs1_data = 64'd0;
  logic [63:0] rs2_data = 64'd0;
  logic [63:0] alu_result;
  logic [4:0]  rd_out;
  logic        alu_zero;
  logic        alu_lt_signed;
  logic        resp_valid;

  always #0.208 clk = ~clk;

  rv10k_riscv_alu_fpu dut (
    .clk          (clk),
    .rst_n        (rst_n),
    .req_valid    (req_valid),
    .rd_in        (rd_in),
    .alu_func     (alu_func),
    .is_muldiv    (is_muldiv),
    .rs1_data     (rs1_data),
    .rs2_data     (rs2_data),
    .alu_result   (alu_result),
    .rd_out       (rd_out),
    .alu_zero     (alu_zero),
    .alu_lt_signed(alu_lt_signed),
    .resp_valid   (resp_valid)
  );

  initial begin
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    // Test 1: SRA (-64 >>> 4 == -4)
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd7; alu_func <= 4'b1101; is_muldiv <= 1'b0;
    rs1_data <= -64'sd64; rs2_data <= 64'd4;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd7 || $signed(alu_result) !== -64'sd4)
      $fatal(1, "[FAIL] ALU SRA mismatch");

    // Test 2: DIV by zero -> all 1s
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd8; alu_func <= 4'b0100; is_muldiv <= 1'b1;
    rs1_data <= 64'd100; rs2_data <= 64'd0;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd8 || alu_result !== 64'hFFFF_FFFF_FFFF_FFFF)
      $fatal(1, "[FAIL] ALU DIV-by-zero mismatch");

    // Test 3: Signed DIV overflow (-2^63 / -1 -> -2^63)
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd9; alu_func <= 4'b0100; is_muldiv <= 1'b1;
    rs1_data <= 64'h8000_0000_0000_0000; rs2_data <= 64'hFFFF_FFFF_FFFF_FFFF;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd9 || alu_result !== 64'h8000_0000_0000_0000)
      $fatal(1, "[FAIL] ALU DIV signed overflow mismatch");

    // Test 4: Signed REM overflow (-2^63 % -1 -> 0)
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd10; alu_func <= 4'b0110; is_muldiv <= 1'b1;
    rs1_data <= 64'h8000_0000_0000_0000; rs2_data <= 64'hFFFF_FFFF_FFFF_FFFF;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd10 || alu_result !== 64'd0)
      $fatal(1, "[FAIL] ALU REM signed overflow mismatch");

    // Test 5: MULHU (0x8000_0000_0000_0000 * 4 -> upper 64b == 2)
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd11; alu_func <= 4'b0011; is_muldiv <= 1'b1;
    rs1_data <= 64'h8000_0000_0000_0000; rs2_data <= 64'd4;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd11 || alu_result !== 64'd2)
      $fatal(1, "[FAIL] ALU MULHU upper 64-bit product mismatch");

    $display("[PASS] tb_rv10k_riscv_alu_fpu passed.");
    $finish;
  end
endmodule
