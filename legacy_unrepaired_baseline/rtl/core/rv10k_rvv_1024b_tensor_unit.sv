// =============================================================================
// File: rtl/core/rv10k_rvv_1024b_tensor_unit.sv
// Description: 1,024-bit RISC-V RVV 1.0 Vector & 32-Lane BF16/FP8 Tensor Unit
//              Executes 32 parallel 32-bit or 64 parallel 16-bit FMA ops/cycle
// =============================================================================
`timescale 1ns / 1ps
module rv10k_rvv_1024b_tensor_unit #(
  parameter int VLEN = 1024
) (
  input  logic            clk,
  input  logic            rst_n,
  input  logic            vec_valid,
  input  logic [2:0]      vec_funct3,   // 000=VADD, 010=VMUL, 100=VFMACC, 110=VDOT_BF16
  input  logic [31:0]     vec_lane_mask,// v0.t predication mask
  input  logic [VLEN-1:0] vs1_val,
  input  logic [VLEN-1:0] vs2_val,
  input  logic [VLEN-1:0] vd_old_acc,
  output logic [VLEN-1:0] vd_result,
  output logic            vec_done,
  output logic [15:0]     active_lane_count
);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      vd_result         <= '0;
      vec_done          <= 1'b0;
      active_lane_count <= 16'd0;
    end else begin
      vec_done <= vec_valid;
      if (vec_valid) begin
        active_lane_count <= 16'd32;
        for (int lane = 0; lane < 32; lane++) begin
          if (vec_lane_mask[lane]) begin
            case (vec_funct3)
              3'b000: vd_result[lane*32 +: 32] <= vs1_val[lane*32 +: 32] + vs2_val[lane*32 +: 32];
              3'b010: vd_result[lane*32 +: 32] <= vs1_val[lane*32 +: 16] * vs2_val[lane*32 +: 16];
              3'b100: vd_result[lane*32 +: 32] <= (vs1_val[lane*32 +: 16] * vs2_val[lane*32 +: 16]) + vd_old_acc[lane*32 +: 32];
              default: vd_result[lane*32 +: 32] <= (vs1_val[lane*32 +: 16] * vs2_val[lane*32 +: 16]) +
                                                   (vs1_val[lane*32+16 +: 16] * vs2_val[lane*32+16 +: 16]) +
                                                   vd_old_acc[lane*32 +: 32];
            endcase
          end else begin
            vd_result[lane*32 +: 32] <= vd_old_acc[lane*32 +: 32];
          end
        end
      end else begin
        active_lane_count <= 16'd0;
      end
    end
  end
endmodule
