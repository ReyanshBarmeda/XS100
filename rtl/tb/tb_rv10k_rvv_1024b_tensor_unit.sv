`timescale 1ns / 1ps
// Unit Testbench for rv10k_rvv_1024b_tensor_unit (32-lane SIMT vector & tensor unit)
module tb_rv10k_rvv_1024b_tensor_unit;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          vec_valid = 1'b0;
  logic [4:0]    rd_in = 5'd0;
  logic [2:0]    vec_funct3 = 3'd0;
  logic          vec_bf16 = 1'b0;
  logic          vec_masked = 1'b0;
  logic [31:0]   vec_lane_mask = 32'hFFFF_FFFF;
  logic [1023:0] vs1_val = '0;
  logic [1023:0] vs2_val = '0;
  logic [1023:0] vd_old_acc = '0;
  logic [1023:0] vd_result;
  logic [4:0]    rd_out;
  logic [31:0]   pred_mask_out;
  logic          pred_mask_we;
  logic          vec_done;
  logic [15:0]   active_lane_count;

  logic [31:0] bf16_mem [0:12287];   // {a_pair, b_pair, acc, expected} x 3072 lane vectors
  integer op, ln, bf_errors, bf_checked;
  logic [31:0] got;

  always #0.208 clk = ~clk;

  rv10k_rvv_1024b_tensor_unit dut (
    .clk              (clk),
    .rst_n            (rst_n),
    .vec_valid        (vec_valid),
    .rd_in            (rd_in),
    .vec_funct3       (vec_funct3),
    .vec_bf16         (vec_bf16),
    .vec_masked       (vec_masked),
    .vec_lane_mask    (vec_lane_mask),
    .vs1_val          (vs1_val),
    .vs2_val          (vs2_val),
    .vd_old_acc       (vd_old_acc),
    .vd_result        (vd_result),
    .rd_out           (rd_out),
    .pred_mask_out    (pred_mask_out),
    .pred_mask_we     (pred_mask_we),
    .vec_done         (vec_done),
    .active_lane_count(active_lane_count)
  );

  initial begin
    for (int i = 0; i < 32; i++) begin
      vs1_val[i*32 +: 32] = 32'(i + 1);
      vs2_val[i*32 +: 32] = 32'(10);
      vd_old_acc[i*32 +: 32] = 32'(100);
    end
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    vec_valid <= 1'b1; rd_in <= 5'd3; vec_funct3 <= 3'b100; vec_masked <= 1'b1; vec_lane_mask <= 32'h0000_000F;
    @(posedge clk);
    vec_valid <= 1'b0;
    @(posedge clk);
    if (!vec_done || rd_out !== 5'd3 || active_lane_count !== 16'd4)
      $fatal(1, "[FAIL] Tensor unit control output mismatch");
    if (vd_result[0 +: 32] !== 32'd110 || vd_result[4*32 +: 32] !== 32'd100)
      $fatal(1, "[FAIL] Tensor unit predicated FMA mismatch");
    // Integer dot-product mode must be unchanged when vec_bf16 = 0 (funct3 110)
    vec_masked <= 1'b0; vec_lane_mask <= 32'hFFFF_FFFF;
    for (int i = 0; i < 32; i++) begin
      vs1_val[i*32 +: 32] = {16'd3, 16'd2};
      vs2_val[i*32 +: 32] = {16'd5, 16'd4};
      vd_old_acc[i*32 +: 32] = 32'd7;
    end
    @(posedge clk);
    vec_valid <= 1'b1; vec_funct3 <= 3'b110; vec_bf16 <= 1'b0;
    @(posedge clk);
    vec_valid <= 1'b0;
    @(posedge clk);
    if (vd_result[0 +: 32] !== 32'd30 || vd_result[31*32 +: 32] !== 32'd30)
      $fatal(1, "[FAIL] Integer dot2 regression (expected 2*4+3*5+7=30)");

    // BF16 dot2 -> FP32 accumulate vs bit-accurate Python reference (sim_reports/bf16_ref.py)
    $readmemh("sim_reports/bf16_vectors.hex", bf16_mem);
    bf_errors = 0; bf_checked = 0;
    for (op = 0; op < 96; op = op + 1) begin
      for (ln = 0; ln < 32; ln = ln + 1) begin
        vs1_val[ln*32 +: 32]      = bf16_mem[(op*32+ln)*4 + 0];
        vs2_val[ln*32 +: 32]      = bf16_mem[(op*32+ln)*4 + 1];
        vd_old_acc[ln*32 +: 32]   = bf16_mem[(op*32+ln)*4 + 2];
      end
      @(posedge clk);
      vec_valid <= 1'b1; vec_funct3 <= 3'b110; vec_bf16 <= 1'b1; vec_masked <= 1'b0;
      @(posedge clk);
      vec_valid <= 1'b0;
      @(posedge clk);
      for (ln = 0; ln < 32; ln = ln + 1) begin
        got = vd_result[ln*32 +: 32];
        bf_checked = bf_checked + 1;
        if (got !== bf16_mem[(op*32+ln)*4 + 3]) begin
          bf_errors = bf_errors + 1;
          if (bf_errors <= 10)
            $display("[BF16 MISMATCH] op=%0d lane=%0d a=%h b=%h acc=%h got=%h exp=%h", op, ln,
                     bf16_mem[(op*32+ln)*4+0], bf16_mem[(op*32+ln)*4+1], bf16_mem[(op*32+ln)*4+2],
                     got, bf16_mem[(op*32+ln)*4+3]);
        end
      end
    end
    if (bf_errors != 0) $fatal(1, "[FAIL] BF16 dot2: %0d / %0d lanes mismatched", bf_errors, bf_checked);
    $display("[PASS] BF16 dot2 -> FP32 accumulate: %0d lane vectors bit-exact vs Python reference", bf_checked);
    $display("[PASS] tb_rv10k_rvv_1024b_tensor_unit passed.");
    $finish;
  end
endmodule
