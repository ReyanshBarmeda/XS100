// =============================================================================
// File: rtl/core/rv10k_bf16_dot2_lane_pipe.sv
// Description: 3-stage pipelined version of rv10k_bf16_dot2_lane, built so the lane can be taken through
//              RTL-to-GDS at a realistic clock. Same arithmetic as the combinational lane (the function bodies are
//              copied verbatim from rtl/core/rv10k_rvv_1024b_tensor_unit.sv and tb_rv10k_bf16_dot2_lane_pipe checks
//              the two against each other):
//                stage 1: two BF16 x BF16 -> FP32 products           -> p_lo_q, p_hi_q
//                stage 2: p_lo + p_hi (FP32 RNE add)                 -> p_sum_q
//                stage 3: p_sum + acc (FP32 RNE add)                 -> res_q
//              Latency 3 cycles, throughput 1 lane-op per cycle. No reset: valid_out says when res is meaningful.
// =============================================================================
`timescale 1ns / 1ps

module rv10k_bf16_mul_ftz (
  input  logic [15:0] a,
  input  logic [15:0] b,
  output logic [31:0] p
);
  function logic [31:0] bf16_mul(input logic [15:0] a, input logic [15:0] b);
    logic        sa, sb, sr;
    logic [7:0]  ea, eb;
    logic [6:0]  ma, mb;
    logic [15:0] sig;
    logic signed [10:0] e;
    logic a_nan, b_nan, a_inf, b_inf, a_zero, b_zero;
    begin
      sa = a[15]; ea = a[14:7]; ma = a[6:0];
      sb = b[15]; eb = b[14:7]; mb = b[6:0];
      sr = sa ^ sb;
      a_nan  = (ea == 8'hFF) && (ma != 7'd0);
      b_nan  = (eb == 8'hFF) && (mb != 7'd0);
      a_inf  = (ea == 8'hFF) && (ma == 7'd0);
      b_inf  = (eb == 8'hFF) && (mb == 7'd0);
      a_zero = (ea == 8'h00);
      b_zero = (eb == 8'h00);
      sig = {1'b1, ma} * {1'b1, mb};
      e   = $signed({3'b000, ea}) + $signed({3'b000, eb}) - 11'sd127 + (sig[15] ? 11'sd1 : 11'sd0);
      if (a_nan || b_nan || (a_inf && b_zero) || (b_inf && a_zero)) bf16_mul = 32'h7FC00000;
      else if (a_inf || b_inf)                                      bf16_mul = {sr, 8'hFF, 23'd0};
      else if (a_zero || b_zero)                                    bf16_mul = {sr, 31'd0};
      else if (e >= 11'sd255)                                       bf16_mul = {sr, 8'hFF, 23'd0};
      else if (e <= 11'sd0)                                         bf16_mul = {sr, 31'd0};
      else if (sig[15])                                             bf16_mul = {sr, e[7:0], sig[14:0], 8'd0};
      else                                                          bf16_mul = {sr, e[7:0], sig[13:0], 9'd0};
    end
  endfunction
  assign p = bf16_mul(a, b);
endmodule

module rv10k_fp32_add_rne (
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic [31:0] s
);
  function logic [31:0] fp32_add(input logic [31:0] a, input logic [31:0] b);
    logic        sa, sb, sbig, ssm, sres;
    logic [7:0]  ea, eb, ebig, esm;
    logic [22:0] ma, mb;
    logic        a_nan, b_nan, a_inf, b_inf, a_zero, b_zero, swap;
    logic [26:0] xbig, xsm, xsm_sh;
    logic [27:0] sum;
    logic        sticky;
    logic [7:0]  d;
    logic signed [10:0] e;
    logic [23:0] mant;
    logic [2:0]  grs;
    logic        rnd_up;
    logic [24:0] mant_r;
    integer      k, lz;
    begin
      sa = a[31]; ea = a[30:23]; ma = a[22:0];
      sb = b[31]; eb = b[30:23]; mb = b[22:0];
      a_nan  = (ea == 8'hFF) && (ma != 23'd0);
      b_nan  = (eb == 8'hFF) && (mb != 23'd0);
      a_inf  = (ea == 8'hFF) && (ma == 23'd0);
      b_inf  = (eb == 8'hFF) && (mb == 23'd0);
      a_zero = (ea == 8'h00);
      b_zero = (eb == 8'h00);
      swap   = ({eb, mb} > {ea, ma});
      sbig = swap ? sb : sa;   ssm = swap ? sa : sb;
      ebig = swap ? eb : ea;   esm = swap ? ea : eb;
      xbig = swap ? {1'b1, mb, 3'b000} : {1'b1, ma, 3'b000};
      xsm  = swap ? {1'b1, ma, 3'b000} : {1'b1, mb, 3'b000};
      d    = ebig - esm;
      if (d >= 8'd27) begin
        xsm_sh = 27'd0;
        sticky = 1'b1;
      end else begin
        xsm_sh = xsm >> d;
        sticky = 1'b0;
        for (k = 0; k < 27; k = k + 1)
          if (k < d && xsm[k]) sticky = 1'b1;
      end
      xsm_sh[0] = xsm_sh[0] | sticky;
      sres = sbig;
      if (sbig == ssm) sum = {1'b0, xbig} + {1'b0, xsm_sh};
      else             sum = {1'b0, xbig} - {1'b0, xsm_sh};
      e = $signed({3'b000, ebig});
      // Normalise
      if (sum[27]) begin
        sum = {1'b0, sum[27:2], (sum[1] | sum[0])};
        e   = e + 11'sd1;
      end else begin
        lz = 0;
        for (k = 26; k >= 0; k = k - 1)
          if (lz == (26 - k) && !sum[k]) lz = lz + 1;
        if (lz > 0 && lz < 27) begin
          sum = sum << lz;
          e   = e - lz;
        end
      end
      mant   = sum[26:3];
      grs    = sum[2:0];
      rnd_up = grs[2] && ((grs[1:0] != 2'b00) || mant[0]);
      mant_r = {1'b0, mant} + {24'd0, rnd_up};
      if (mant_r[24]) begin
        mant_r = mant_r >> 1;
        e      = e + 11'sd1;
      end
      if (a_nan || b_nan || (a_inf && b_inf && (sa != sb)))      fp32_add = 32'h7FC00000;
      else if (a_inf)                                            fp32_add = {sa, 8'hFF, 23'd0};
      else if (b_inf)                                            fp32_add = {sb, 8'hFF, 23'd0};
      else if (a_zero && b_zero)                                 fp32_add = {sa & sb, 31'd0};
      else if (a_zero)                                           fp32_add = b;
      else if (b_zero)                                           fp32_add = a;
      else if (sum[26:0] == 27'd0)                               fp32_add = 32'd0;
      else if (e >= 11'sd255)                                    fp32_add = {sres, 8'hFF, 23'd0};
      else if (e <= 11'sd0)                                      fp32_add = {sres, 31'd0};
      else                                                       fp32_add = {sres, e[7:0], mant_r[22:0]};
    end
  endfunction
  assign s = fp32_add(a, b);
endmodule

module rv10k_bf16_dot2_lane_pipe (
  input  logic        clk,
  input  logic        valid_in,
  input  logic [31:0] a,
  input  logic [31:0] b,
  input  logic [31:0] acc,
  output logic        valid_out,
  output logic [31:0] res
);
  // stage 1
  logic [31:0] p_lo, p_hi;
  rv10k_bf16_mul_ftz u_mul_lo (.a(a[15:0]),  .b(b[15:0]),  .p(p_lo));
  rv10k_bf16_mul_ftz u_mul_hi (.a(a[31:16]), .b(b[31:16]), .p(p_hi));
  logic [31:0] p_lo_q, p_hi_q, acc_q1;
  logic        v1;
  always_ff @(posedge clk) begin
    p_lo_q <= p_lo; p_hi_q <= p_hi; acc_q1 <= acc; v1 <= valid_in;
  end
  // stage 2
  logic [31:0] p_sum;
  rv10k_fp32_add_rne u_add_prod (.a(p_lo_q), .b(p_hi_q), .s(p_sum));
  logic [31:0] p_sum_q, acc_q2;
  logic        v2;
  always_ff @(posedge clk) begin
    p_sum_q <= p_sum; acc_q2 <= acc_q1; v2 <= v1;
  end
  // stage 3
  logic [31:0] r;
  rv10k_fp32_add_rne u_add_acc (.a(p_sum_q), .b(acc_q2), .s(r));
  always_ff @(posedge clk) begin
    res <= r; valid_out <= v2;
  end
endmodule
