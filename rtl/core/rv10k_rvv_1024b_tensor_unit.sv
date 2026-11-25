// =============================================================================
// File: rtl/core/rv10k_rvv_1024b_tensor_unit.sv
// Description: 32-Lane (1,024-bit) SIMT Vector & BF16/FP32 Tensor Execution Engine
//              Supports:
//                funct3 = 3'b000 : VADD.VV   (vd[i] = vs1[i] + vs2[i])
//                funct3 = 3'b001 : VSUB.VV   (vd[i] = vs1[i] - vs2[i])
//                funct3 = 3'b010 : VMUL.VV   (vd[i] = vs1[i] * vs2[i])
//                funct3 = 3'b011 : VOTA_TID  (vd[i] = vs1[i] + lane_id[i])
//                funct3 = 3'b100 : VFMACC.VV (vd[i] = vs1[i]*vs2[i] + vd_old[i])
//                funct3 = 3'b101 : VMSLT.VV  (pred_mask_out[i] = (vs1[i] < vs2[i]))
//                funct3 = 3'b110 : VDOT_BF16 (BF16 2-way dot product + accumulate)
//                funct3 = 3'b111 : VMAX.VV   (vd[i] = max(vs1[i], vs2[i]))
//              BF16 mode (vec_bf16=1, funct3=3'b110): each 32-bit lane holds two BF16 values
//                vd[i] (FP32) = RNE( RNE(a_lo*b_lo + a_hi*b_hi) + acc[i] )   (acc is FP32)
//                Products are exact in FP32; two sequential IEEE-754 RNE FP32 adds;
//                subnormal inputs/results flush to zero (FTZ); NaN -> 0x7FC00000.
//                128 FLOP/cycle/core (32 lanes x 2 MAC x 2 FLOP).
//              Repaired: Pipelined `rd_in -> rd_out` and masked/unmasked predication output.
// =============================================================================
`timescale 1ns / 1ps
// One dot2 BF16 lane: FP32 = RNE(RNE(a_lo*b_lo + a_hi*b_hi) + acc). Separate module so it can be synthesised alone.
module rv10k_bf16_dot2_lane (
  input  logic [31:0] a,
  input  logic [31:0] b,
  input  logic [31:0] acc,
  output logic [31:0] res
);
  // ---------------------------------------------------------------------------
  // BF16 x BF16 -> FP32 (exact), FTZ
  // ---------------------------------------------------------------------------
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

  // ---------------------------------------------------------------------------
  // IEEE-754 binary32 add, round-to-nearest-even, FTZ, canonical NaN
  // ---------------------------------------------------------------------------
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
  wire [31:0] p_lo  = bf16_mul(a[15:0],  b[15:0]);
  wire [31:0] p_hi  = bf16_mul(a[31:16], b[31:16]);
  wire [31:0] p_sum = fp32_add(p_lo, p_hi);
  assign res = fp32_add(p_sum, acc);
endmodule

module rv10k_rvv_1024b_tensor_unit #(
  parameter int VLEN = 1024
) (
  input  logic            clk,
  input  logic            rst_n,
  input  logic            vec_valid,
  input  logic [4:0]      rd_in,
  input  logic [2:0]      vec_funct3,
  input  logic            vec_bf16,       // 1 = funct3 110 is BF16 dot2 -> FP32 accumulate
  input  logic            vec_masked,     // 1 = apply v0.t predication mask
  input  logic [31:0]     vec_lane_mask,  // v0.t predication mask (1 bit per SIMT lane)
  input  logic [VLEN-1:0] vs1_val,
  input  logic [VLEN-1:0] vs2_val,
  input  logic [VLEN-1:0] vd_old_acc,
  output logic [VLEN-1:0] vd_result,
  output logic [4:0]      rd_out,
  output logic [31:0]     pred_mask_out,
  output logic            pred_mask_we,
  output logic            vec_done,
  output logic [15:0]     active_lane_count
);


  logic [VLEN-1:0] bf16_res;
  genvar gl;
  generate
    for (gl = 0; gl < 32; gl = gl + 1) begin : gen_bf16_lane
      rv10k_bf16_dot2_lane u_lane (
        .a(vs1_val[gl*32 +: 32]), .b(vs2_val[gl*32 +: 32]),
        .acc(vd_old_acc[gl*32 +: 32]), .res(bf16_res[gl*32 +: 32]));
    end
  endgenerate

  logic [15:0] active_cnt_comb;
  always_comb begin
    active_cnt_comb = 16'd0;
    for (int j = 0; j < 32; j++) begin
      if (!vec_masked || vec_lane_mask[j]) active_cnt_comb = active_cnt_comb + 16'd1;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      vd_result         <= '0;
      rd_out            <= 5'd0;
      pred_mask_out     <= 32'hFFFF_FFFF;
      pred_mask_we      <= 1'b0;
      vec_done          <= 1'b0;
      active_lane_count <= 16'd0;
    end else begin
      vec_done     <= vec_valid && (vec_funct3 != 3'b101);
      pred_mask_we <= vec_valid && (vec_funct3 == 3'b101);
      if (vec_valid) begin
        rd_out            <= rd_in;
        active_lane_count <= active_cnt_comb;
        for (int lane = 0; lane < 32; lane++) begin
          if (vec_funct3 == 3'b101) begin
            if (!vec_masked || vec_lane_mask[lane]) begin
              pred_mask_out[lane] <= ($signed(vs1_val[lane*32 +: 32]) < $signed(vs2_val[lane*32 +: 32]));
            end else begin
              pred_mask_out[lane] <= vec_lane_mask[lane];
            end
          end else if (!vec_masked || vec_lane_mask[lane]) begin
            case (vec_funct3)
              3'b000: vd_result[lane*32 +: 32] <= vs1_val[lane*32 +: 32] + vs2_val[lane*32 +: 32];
              3'b001: vd_result[lane*32 +: 32] <= vs1_val[lane*32 +: 32] - vs2_val[lane*32 +: 32];
              3'b010: vd_result[lane*32 +: 32] <= vs1_val[lane*32 +: 32] * vs2_val[lane*32 +: 32];
              3'b011: vd_result[lane*32 +: 32] <= vs1_val[lane*32 +: 32] + 32'(lane);
              3'b100: vd_result[lane*32 +: 32] <= (vs1_val[lane*32 +: 16] * vs2_val[lane*32 +: 16]) + vd_old_acc[lane*32 +: 32];
              3'b110: vd_result[lane*32 +: 32] <= vec_bf16 ? bf16_res[lane*32 +: 32] : (vs1_val[lane*32 +: 16] * vs2_val[lane*32 +: 16]) +
                                                   (vs1_val[lane*32+16 +: 16] * vs2_val[lane*32+16 +: 16]) +
                                                   vd_old_acc[lane*32 +: 32];
              default: vd_result[lane*32 +: 32] <= ($signed(vs1_val[lane*32 +: 32]) > $signed(vs2_val[lane*32 +: 32]))
                                                   ? vs1_val[lane*32 +: 32] : vs2_val[lane*32 +: 32];
            endcase
          end else begin
            // Predicated-off lane preserves old destination register value
            vd_result[lane*32 +: 32] <= vd_old_acc[lane*32 +: 32];
          end
        end
      end else begin
        active_lane_count <= 16'd0;
      end
    end
  end
endmodule
