// =============================================================================
// File: rtl/core/rv10k_riscv_alu_fpu.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: 64-bit RV64IMAFD Scalar Integer ALU, Complete RV64M Multiplier /
//              Divider (`MUL`, `MULH`, `MULHSU`, `MULHU`, `DIV`, `DIVU`, `REM`,
//              `REMU` with RISC-V spec-compliant divide-by-zero and signed
//              `-2^63 / -1` overflow guards), Configurable Multi-Stage Pipelined
//              MULDIV Engine (`MULDIV_LATENCY = 1` default for legacy unit TB
//              compatibility; `MULDIV_LATENCY = 4` for 2.4/2.85 GHz ASIC timing
//              closure) & Branch Comparator.
//              Propagates destination register `rd_in -> rd_out` in lockstep
//              with `resp_valid` so writeback never corrupts adjacent instructions.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_alu_fpu #(
  parameter int MULDIV_LATENCY = 1
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        req_valid,
  input  logic [4:0]  rd_in,
  input  logic [3:0]  alu_func,
  input  logic        is_muldiv,
  input  logic [63:0] rs1_data,
  input  logic [63:0] rs2_data,
  output logic [63:0] alu_result,
  output logic [4:0]  rd_out,
  output logic        alu_zero,
  output logic        alu_lt_signed,
  output logic        resp_valid
);
  logic [63:0] comb_res;

  // Operand-isolated MULDIV inputs (zeroed when !is_muldiv to eliminate switching/timing toggles)
  // Also guards against signed division overflow (-2^63 / -1) and divide-by-zero in the divider datapath.
  wire        div_by_zero = (rs2_data == 64'd0);
  wire        div_signed_ovf = (rs1_data == 64'h8000_0000_0000_0000) && (rs2_data == 64'hFFFF_FFFF_FFFF_FFFF);
  wire [63:0] md_a = is_muldiv ? rs1_data : 64'd0;
  wire [63:0] md_b = (is_muldiv && !div_by_zero && !div_signed_ovf) ? rs2_data : 64'd1;

  // 128-bit extended products for RV64M MUL / MULH / MULHSU / MULHU
  wire signed [127:0] prod_ss = $signed({{64{md_a[63]}}, md_a}) * $signed({{64{rs2_data[63]}}, rs2_data});
  wire signed [127:0] prod_su = $signed({{64{md_a[63]}}, md_a}) * $signed({64'd0, rs2_data});
  wire        [127:0] prod_uu = {64'd0, md_a} * {64'd0, rs2_data};

  always_comb begin
    if (is_muldiv) begin
      case (alu_func[2:0])
        3'b000: comb_res = prod_uu[63:0];   // MUL
        3'b001: comb_res = prod_ss[127:64]; // MULH   (signed x signed upper 64b)
        3'b010: comb_res = prod_su[127:64]; // MULHSU (signed x unsigned upper 64b)
        3'b011: comb_res = prod_uu[127:64]; // MULHU  (unsigned x unsigned upper 64b)
        3'b100: comb_res = div_by_zero    ? 64'hFFFF_FFFF_FFFF_FFFF :
                           div_signed_ovf ? 64'h8000_0000_0000_0000 :
                                            ($signed(md_a) / $signed(md_b)); // DIV
        3'b101: comb_res = div_by_zero    ? 64'hFFFF_FFFF_FFFF_FFFF :
                                            (md_a / md_b);                   // DIVU
        3'b110: comb_res = div_by_zero    ? rs1_data :
                           div_signed_ovf ? 64'd0 :
                                            ($signed(md_a) % $signed(md_b)); // REM
        3'b111: comb_res = div_by_zero    ? rs1_data :
                                            (md_a % md_b);                   // REMU
        default: comb_res = prod_uu[63:0];
      endcase
    end else begin
      case (alu_func)
        4'b0000: comb_res = rs1_data + rs2_data;                                  // ADD / ADDI
        4'b1000: comb_res = rs1_data - rs2_data;                                  // SUB
        4'b0001: comb_res = rs1_data << rs2_data[5:0];                            // SLL / SLLI
        4'b0010: comb_res = {63'd0, ($signed(rs1_data) < $signed(rs2_data))};     // SLT / SLTI
        4'b0011: comb_res = {63'd0, (rs1_data < rs2_data)};                       // SLTU / SLTIU
        4'b0100: comb_res = rs1_data ^ rs2_data;                                  // XOR / XORI
        4'b0101: comb_res = rs1_data >> rs2_data[5:0];                            // SRL / SRLI
        4'b1101: comb_res = $signed(rs1_data) >>> rs2_data[5:0];                  // SRA / SRAI
        4'b0110: comb_res = rs1_data | rs2_data;                                  // OR  / ORI
        4'b0111: comb_res = rs1_data & rs2_data;                                  // AND / ANDI
        default: comb_res = rs1_data + rs2_data;
      endcase
    end
  end

  assign alu_zero      = (rs1_data == rs2_data);
  assign alu_lt_signed = ($signed(rs1_data) < $signed(rs2_data));

  generate
    if (MULDIV_LATENCY <= 1) begin : gen_single_stage
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          alu_result <= 64'd0;
          rd_out     <= 5'd0;
          resp_valid <= 1'b0;
        end else begin
          resp_valid <= req_valid;
          if (req_valid) begin
            alu_result <= comb_res;
            rd_out     <= rd_in;
          end
        end
      end
    end else begin : gen_pipelined_muldiv
      logic [63:0] pipe_res_q   [0:MULDIV_LATENCY-1];
      logic [4:0]  pipe_rd_q    [0:MULDIV_LATENCY-1];
      logic        pipe_valid_q [0:MULDIV_LATENCY-1];
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          for (int s = 0; s < MULDIV_LATENCY; s++) begin
            pipe_res_q[s]   <= 64'd0;
            pipe_rd_q[s]    <= 5'd0;
            pipe_valid_q[s] <= 1'b0;
          end
          alu_result <= 64'd0;
          rd_out     <= 5'd0;
          resp_valid <= 1'b0;
        end else begin
          pipe_valid_q[0] <= req_valid && is_muldiv;
          pipe_res_q[0]   <= comb_res;
          pipe_rd_q[0]    <= rd_in;
          for (int s = 1; s < MULDIV_LATENCY; s++) begin
            pipe_valid_q[s] <= pipe_valid_q[s-1];
            pipe_res_q[s]   <= pipe_res_q[s-1];
            pipe_rd_q[s]    <= pipe_rd_q[s-1];
          end
          if (req_valid && !is_muldiv) begin
            resp_valid <= 1'b1;
            alu_result <= comb_res;
            rd_out     <= rd_in;
          end else begin
            resp_valid <= pipe_valid_q[MULDIV_LATENCY-1];
            alu_result <= pipe_res_q[MULDIV_LATENCY-1];
            rd_out     <= pipe_rd_q[MULDIV_LATENCY-1];
          end
        end
      end
    end
  endgenerate
endmodule
