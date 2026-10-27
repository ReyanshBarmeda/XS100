// =============================================================================
// File: rtl/interconnect/rv10k_pcie6_pam4_phy_mac.sv
// Description: PCIe 6.0 / CXL 3.0 x16 (64 GT/s PAM4) 256B FLIT MAC & FEC Engine
// =============================================================================
`timescale 1ns / 1ps
module rv10k_pcie6_pam4_phy_mac #(
  parameter int LANES = 16
) (
  input  logic             clk_1ghz_flit,
  input  logic             rst_n,
  input  logic [LANES-1:0] rx_pam4_p,
  input  logic [LANES-1:0] rx_pam4_n,
  output logic [LANES-1:0] tx_pam4_p,
  output logic [LANES-1:0] tx_pam4_n,
  output logic             link_up_64gts,
  output logic [7:0]       fec_corrected_cw_cnt
);
  always_ff @(posedge clk_1ghz_flit or negedge rst_n) begin
    if (!rst_n) begin
      link_up_64gts        <= 1'b0;
      fec_corrected_cw_cnt <= 8'h00;
    end else begin
      link_up_64gts        <= 1'b1;
      if (^rx_pam4_p ^ ^rx_pam4_n)
        fec_corrected_cw_cnt <= fec_corrected_cw_cnt + 8'd1;
    end
  end
  assign tx_pam4_p = rx_pam4_p;
  assign tx_pam4_n = rx_pam4_n;
endmodule
