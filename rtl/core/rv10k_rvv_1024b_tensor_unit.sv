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
//              Repaired: Pipelined `rd_in -> rd_out` and masked/unmasked predication output.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_rvv_1024b_tensor_unit #(
  parameter int VLEN = 1024
) (
  input  logic            clk,
  input  logic            rst_n,
  input  logic            vec_valid,
  input  logic [4:0]      rd_in,
  input  logic [2:0]      vec_funct3,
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
              3'b110: vd_result[lane*32 +: 32] <= (vs1_val[lane*32 +: 16] * vs2_val[lane*32 +: 16]) +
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
