`timescale 1ns / 1ps
// Checks the 3-stage pipelined BF16 dot2 lane against the combinational reference lane (rv10k_bf16_dot2_lane).
// Inputs are applied on the falling clock edge; the pipe result for inputs applied at cycle i is visible at the
// falling edge of cycle i+3 (three register stages). Covers directed special values (zero, +-inf, NaN, subnormal,
// max/min normal) and random BF16/FP32 inputs. Only blocking assignments are used so Icarus and Verilator agree.
module tb_rv10k_bf16_dot2_lane_pipe;
  localparam integer N = 6000;

  logic        clk;
  logic        valid_in;
  logic [31:0] a, b, acc;
  logic        valid_out;
  logic [31:0] res, ref_res;

  rv10k_bf16_dot2_lane      u_ref  (.a(a), .b(b), .acc(acc), .res(ref_res));
  rv10k_bf16_dot2_lane_pipe u_pipe (.clk(clk), .valid_in(valid_in), .a(a), .b(b), .acc(acc),
                                    .valid_out(valid_out), .res(res));

  logic [31:0] hist_res [0:N+7];
  logic        hist_v   [0:N+7];

  integer i, errs, checked, k;
  logic [31:0] rr;
  logic [15:0] sp16 [0:9];
  logic [31:0] sp32 [0:7];

  initial clk = 1'b0;
  always #0.5 clk = ~clk;

  function logic [15:0] pick16(input logic [31:0] r);
    begin
      if (r[31:30] == 2'b00) pick16 = sp16[r[3:0] % 10];
      else                   pick16 = r[23:8];
    end
  endfunction

  function logic [31:0] pick32(input logic [31:0] r);
    begin
      if (r[31:30] == 2'b00) pick32 = sp32[r[2:0]];
      else                   pick32 = {r[0], r[30:1]};
    end
  endfunction

  initial begin
    sp16[0] = 16'h0000; sp16[1] = 16'h8000; sp16[2] = 16'h3F80; sp16[3] = 16'hBF80; sp16[4] = 16'h7F80;
    sp16[5] = 16'hFF80; sp16[6] = 16'h7FC0; sp16[7] = 16'h0001; sp16[8] = 16'h7F7F; sp16[9] = 16'h4000;
    sp32[0] = 32'h0000_0000; sp32[1] = 32'h8000_0000; sp32[2] = 32'h3F80_0000; sp32[3] = 32'hBF80_0000;
    sp32[4] = 32'h7F80_0000; sp32[5] = 32'hFF80_0000; sp32[6] = 32'h7FC0_0000; sp32[7] = 32'h7F7F_FFFF;
    errs = 0; checked = 0;
    valid_in = 1'b0; a = 32'd0; b = 32'd0; acc = 32'd0;
    for (i = 0; i < N + 6; i = i + 1) begin
      @(negedge clk);
      // check the result of the inputs applied three negedges ago
      if (i >= 3 && hist_v[i-3]) begin
        checked = checked + 1;
        if (valid_out !== 1'b1 || res !== hist_res[i-3]) begin
          errs = errs + 1;
          if (errs <= 10)
            $display("[FAIL] cycle %0d: got %h (valid %b) expected %h", i, res, valid_out, hist_res[i-3]);
        end
      end else if (i >= 3 && !hist_v[i-3] && valid_out !== 1'b0) begin
        errs = errs + 1;
        if (errs <= 10) $display("[FAIL] cycle %0d: valid_out high with no input", i);
      end
      // apply new inputs (a few idle cycles every so often to test the valid bit)
      if (i < N) begin
        rr = $urandom;
        valid_in = (rr[7:4] != 4'd0);
        k = i;
        if (k < 100) begin   // directed prefix: every special x special combination
          a   = {sp16[k % 10], sp16[(k / 10) % 10]};
          b   = {sp16[(k / 3) % 10], sp16[(k * 7) % 10]};
          acc = sp32[k % 8];
        end else begin
          a   = {pick16($urandom), pick16($urandom)};
          b   = {pick16($urandom), pick16($urandom)};
          acc = pick32($urandom);
        end
      end else begin
        valid_in = 1'b0;
      end
      #0.1;
      hist_res[i] = ref_res;
      hist_v[i]   = valid_in;
    end
    if (checked < N / 2) begin
      $display("[FAIL] tb_rv10k_bf16_dot2_lane_pipe: only %0d results checked", checked);
      $fatal(1, "too few checks");
    end
    if (errs != 0) $fatal(1, "[FAIL] tb_rv10k_bf16_dot2_lane_pipe: %0d mismatches in %0d checks", errs, checked);
    $display("[PASS] tb_rv10k_bf16_dot2_lane_pipe: %0d results match the combinational lane", checked);
    $finish;
  end
endmodule
