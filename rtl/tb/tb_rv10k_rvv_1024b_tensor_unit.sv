`timescale 1ns / 1ps
// Unit Testbench for rv10k_rvv_1024b_tensor_unit (32-lane SIMT vector & tensor unit)
module tb_rv10k_rvv_1024b_tensor_unit;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          vec_valid = 1'b0;
  logic [4:0]    rd_in = 5'd0;
  logic [2:0]    vec_funct3 = 3'd0;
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

  always #0.208 clk = ~clk;

  rv10k_rvv_1024b_tensor_unit dut (
    .clk              (clk),
    .rst_n            (rst_n),
    .vec_valid        (vec_valid),
    .rd_in            (rd_in),
    .vec_funct3       (vec_funct3),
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
    $display("[PASS] tb_rv10k_rvv_1024b_tensor_unit passed.");
    $finish;
  end
endmodule
