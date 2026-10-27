`timescale 1ns / 1ps
// Unit Testbench for rv10k_riscv_alu_fpu (64-bit integer ALU & MUL/DIV)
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
    // Test SRA (-64 >>> 4 == -4)
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd7; alu_func <= 4'b1101; is_muldiv <= 1'b0;
    rs1_data <= -64'sd64; rs2_data <= 64'd4;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd7 || $signed(alu_result) !== -64'sd4)
      $fatal(1, "[FAIL] ALU SRA mismatch");
    // Test DIV by zero -> all 1s
    @(posedge clk);
    req_valid <= 1'b1; rd_in <= 5'd8; alu_func <= 4'b0100; is_muldiv <= 1'b1;
    rs1_data <= 64'd100; rs2_data <= 64'd0;
    @(posedge clk);
    req_valid <= 1'b0;
    @(posedge clk);
    if (!resp_valid || rd_out !== 5'd8 || alu_result !== 64'hFFFF_FFFF_FFFF_FFFF)
      $fatal(1, "[FAIL] ALU DIV-by-zero mismatch");
    $display("[PASS] tb_rv10k_riscv_alu_fpu passed.");
    $finish;
  end
endmodule
