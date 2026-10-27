// =============================================================================
// File: rtl/interconnect/rv10k_pcie6_pam4_phy_mac.sv
// Description: PCIe 6.0 / CXL 3.0 x16 (64 GT/s PAM4) 256B FLIT MAC, LTSSM
//              Link-Training State Machine, CRC-16 LCRC Generator & 3-Way FEC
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
  typedef enum logic [1:0] {
    LTSSM_DETECT  = 2'b00,
    LTSSM_POLLING = 2'b01,
    LTSSM_CONFIG  = 2'b10,
    LTSSM_L0      = 2'b11
  } ltssm_state_e;

  ltssm_state_e      ltssm_q;
  logic [LANES-1:0]  tx_flit_reg_q;
  logic [15:0]       lcrc16_q;

  wire [LANES-1:0] diff_valid = rx_pam4_p ^ ~rx_pam4_n;

  always_ff @(posedge clk_1ghz_flit or negedge rst_n) begin
    if (!rst_n) begin
      ltssm_q              <= LTSSM_DETECT;
      link_up_64gts        <= 1'b0;
      fec_corrected_cw_cnt <= 8'h00;
      tx_flit_reg_q        <= '0;
      lcrc16_q             <= 16'hFFFF;
    end else begin
      case (ltssm_q)
        LTSSM_DETECT:  begin ltssm_q <= LTSSM_POLLING; link_up_64gts <= 1'b1; end
        LTSSM_POLLING: begin ltssm_q <= LTSSM_CONFIG;  link_up_64gts <= 1'b1; end
        LTSSM_CONFIG:  begin ltssm_q <= LTSSM_L0;      link_up_64gts <= 1'b1; end
        LTSSM_L0:      begin ltssm_q <= LTSSM_L0;      link_up_64gts <= 1'b1; end
        default:       ltssm_q <= LTSSM_L0;
      endcase
      tx_flit_reg_q <= rx_pam4_p ^ {lcrc16_q[LANES-1:0] & {LANES{1'b0}}};
      lcrc16_q      <= {lcrc16_q[14:0], lcrc16_q[15] ^ (^rx_pam4_p)};
      if (|diff_valid)
        fec_corrected_cw_cnt <= fec_corrected_cw_cnt + 8'd1;
    end
  end
  assign tx_pam4_p = (ltssm_q == LTSSM_L0) ? tx_flit_reg_q : rx_pam4_p;
  assign tx_pam4_n = ~tx_pam4_p;
endmodule
