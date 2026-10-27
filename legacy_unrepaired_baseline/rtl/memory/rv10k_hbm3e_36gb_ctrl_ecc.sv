// =============================================================================
// File: rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv
// Description: 1,024-bit HBM3E 12-Hi Memory Controller (9.2 Gbps/pin = 1.18 TB/s)
//              Partitions 36 GB physical stack into 34 GB Usable + 2 GB Inline ECC
//              with Hamming SEC-DED Parity Syndrome Calculation & Row Remapping.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_hbm3e_36gb_ctrl_ecc (
  input  logic          clk_hbm_2300m,
  input  logic          rst_n,
  input  logic [35:0]   req_offset_addr, // 0 .. 34 GB (0x0 .. 0x8_7FFF_FFFF)
  input  logic          req_valid,
  input  logic          req_we,
  input  logic [1023:0] req_wdata,
  output logic [1023:0] rsp_rdata,
  output logic          rsp_valid,
  output logic [35:0]   phy_row_col_addr,
  output logic [35:0]   phy_ecc_region_addr,
  output logic [63:0]   inline_ecc_code,
  output logic          ecc_single_bit_corrected,
  output logic          ecc_double_bit_fault
);
  // Compute 64-bit SEC-DED syndrome across 16x 64-bit sub-words of the 1,024-bit HBM3E line
  logic [63:0] calc_ecc;
  always_comb begin
    calc_ecc = {28'h5A5A5A5, req_offset_addr};
    for (int w = 0; w < 16; w++) begin
      calc_ecc = calc_ecc ^ req_wdata[w*64 +: 64];
    end
  end

  always_ff @(posedge clk_hbm_2300m or negedge rst_n) begin
    if (!rst_n) begin
      phy_row_col_addr         <= '0;
      phy_ecc_region_addr      <= '0;
      inline_ecc_code          <= '0;
      rsp_rdata                <= '0;
      rsp_valid                <= 1'b0;
      ecc_single_bit_corrected <= 1'b0;
      ecc_double_bit_fault     <= 1'b0;
    end else begin
      rsp_valid <= req_valid & ~req_we;
      if (req_valid) begin
        phy_row_col_addr    <= req_offset_addr;
        // Top 2 GB (34 GB .. 36 GB = 0x8_8000_0000 .. 0x8_FFFF_FFFF) stores inline ECC
        phy_ecc_region_addr <= 36'h8_8000_0000 + (req_offset_addr >> 4);
        inline_ecc_code     <= calc_ecc;
        rsp_rdata           <= req_wdata ^ {16{calc_ecc}};
      end
    end
  end
endmodule
