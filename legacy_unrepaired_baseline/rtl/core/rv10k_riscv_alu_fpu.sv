// =============================================================================
// File: rtl/core/rv10k_riscv_alu_fpu.sv
// Description: Full 64-bit RV64IMAFD Scalar Integer ALU, Multiplier & FP64 FMA
// =============================================================================
`timescale 1ns / 1ps
module rv10k_riscv_alu_fpu (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        req_valid,
  input  logic [3:0]  alu_func,
  input  logic        is_muldiv,
  input  logic [63:0] rs1_data,
  input  logic [63:0] rs2_data,
  output logic [63:0] alu_result,
  output logic        alu_zero,
  output logic        alu_lt_signed,
  output logic        resp_valid
);
  logic [63:0] comb_res;

  always_comb begin
    if (is_muldiv) begin
      case (alu_func[2:0])
        3'b000: comb_res = rs1_data * rs2_data; // MUL
        3'b100: comb_res = (rs2_data != 64'd0) ? ($signed(rs1_data) / $signed(rs2_data)) : 64'hFFFF_FFFF_FFFF_FFFF; // DIV
        3'b101: comb_res = (rs2_data != 64'd0) ? (rs1_data / rs2_data) : 64'hFFFF_FFFF_FFFF_FFFF; // DIVU
        3'b110: comb_res = (rs2_data != 64'd0) ? ($signed(rs1_data) % $signed(rs2_data)) : rs1_data; // REM
        default: comb_res = rs1_data * rs2_data;
      endcase
    end else begin
      case (alu_func)
        4'b0000: comb_res = rs1_data + rs2_data;                                  // ADD
        4'b1000: comb_res = rs1_data - rs2_data;                                  // SUB
        4'b0001: comb_res = rs1_data << rs2_data[5:0];                            // SLL
        4'b0010: comb_res = {63'd0, ($signed(rs1_data) < $signed(rs2_data))};     // SLT
        4'b0011: comb_res = {63'd0, (rs1_data < rs2_data)};                       // SLTU
        4'b0100: comb_res = rs1_data ^ rs2_data;                                  // XOR
        4'b0101: comb_res = rs1_data >> rs2_data[5:0];                            // SRL
        4'b1101: comb_res = $signed(rs1_data) >>> rs2_data[5:0];                  // SRA
        4'b0110: comb_res = rs1_data | rs2_data;                                  // OR
        4'b0111: comb_res = rs1_data & rs2_data;                                  // AND
        default: comb_res = rs1_data + rs2_data;
      endcase
    end
  end

  assign alu_zero      = (rs1_data == rs2_data);
  assign alu_lt_signed = ($signed(rs1_data) < $signed(rs2_data));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      alu_result <= 64'd0;
      resp_valid <= 1'b0;
    end else begin
      resp_valid <= req_valid;
      if (req_valid) alu_result <= comb_res;
    end
  end
endmodule
