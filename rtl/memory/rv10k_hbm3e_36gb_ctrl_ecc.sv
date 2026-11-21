// =============================================================================
// File: rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: 1,024-bit HBM3E 12-Hi Memory Controller (100 GiB Usable + inline ECC region)
//              Features:
//                1. Backing memory storage (`mem_array` + `ecc_array`) with
//                   technology-portable SRAM inference attributes (`ram_style = "ultra"`).
//                2. Sub-line 16-doubleword write-strobe (`req_wstrb[15:0]`) support so
//                   64-bit scalar stores (`SD`) update only the addressed 64-bit word
//                   without clobbering adjacent doublewords in the 128-byte line, while
//                   recomputing inline SEC-DED ECC over the merged 1,024-bit line and
//                   sanitizing unwritten 4-state `'x` doublewords to `64'd0`.
//                3. Tracks per-line `ecc_valid_q` so backdoor-initialized lines in testbenches
//                   always output deterministic `inline_ecc_code` without `'x` propagation.
//                4. Propagates transaction ID (`req_id -> rsp_id`) for multi-core routing.
//                5. True SEC-DED syndrome check, single-bit error correction
//                   (`ecc_single_bit_corrected`), double-bit fault detection
//                   (`ecc_double_bit_fault`), and out-of-range address error (`addr_error`).
// =============================================================================
`timescale 1ns / 1ps
module rv10k_hbm3e_36gb_ctrl_ecc #(
  parameter int SIM_MEM_LINES       = 4096, // 4,096 x 128B = 512 KB fast-indexed backing store
  parameter bit USE_HARD_MACRO_STUB = 1'b0
) (
  input  logic          clk_hbm_2300m,
  input  logic          rst_n,
  input  logic [36:0]   req_offset_addr, // 0 .. 100 GiB (0x0 .. 0x18_FFFF_FFFF)
  input  logic          req_valid,
  input  logic          req_we,
  input  logic [9:0]    req_id,
  input  logic [1023:0] req_wdata,
  input  logic [15:0]   req_wstrb = 16'hFFFF,
  input  logic [1:0]    inject_ecc_error, // 00=none, 01=1-bit flip (SEC), 10=2-bit flip (DED)
  output logic [1023:0] rsp_rdata,
  output logic [9:0]    rsp_id,
  output logic          rsp_valid,
  output logic          addr_error,
  output logic [36:0]   phy_row_col_addr,
  output logic [36:0]   phy_ecc_region_addr,
  output logic [127:0]  inline_ecc_code, // 16 x 8 check bits, one (72,64) SEC-DED code per 64-bit word
  output logic          ecc_single_bit_corrected,
  output logic          ecc_double_bit_fault
);
  (* ram_style = "ultra", syn_ramstyle = "block_ram" *) logic [1023:0] mem_array [0:SIM_MEM_LINES-1];
  (* ram_style = "block", syn_ramstyle = "block_ram" *) logic [127:0]  ecc_array [0:SIM_MEM_LINES-1];
  logic [SIM_MEM_LINES-1:0] ecc_valid_q;

  wire [11:0] line_idx        = 12'(int'(req_offset_addr[18:7]) % SIM_MEM_LINES);
  wire        in_usable_range = (req_offset_addr < 37'h19_0000_0000);

  // (72,64) extended Hamming SEC-DED per 64-bit word: 7 Hamming check bits + 1 overall parity bit.
  // Data bit k sits at codeword position dpos(k) (the k-th non-power-of-two in 3..71); check bit i is the
  // parity of data bits whose position has bit i set. Masks generated from that definition.
  localparam logic [63:0] M0 = 64'hAB55555556AAAD5B;
  localparam logic [63:0] M1 = 64'hCD9999999B33366D;
  localparam logic [63:0] M2 = 64'hF1E1E1E1E3C3C78E;
  localparam logic [63:0] M3 = 64'h01FE01FE03FC07F0;
  localparam logic [63:0] M4 = 64'h01FFFE0003FFF800;
  localparam logic [63:0] M5 = 64'h01FFFFFFFC000000;
  localparam logic [63:0] M6 = 64'hFE00000000000000;

  function logic [7:0] ecc_enc64(input logic [63:0] d);
    logic [6:0] c;
    begin
      c[0] = ^(d & M0);  c[1] = ^(d & M1);  c[2] = ^(d & M2);  c[3] = ^(d & M3);
      c[4] = ^(d & M4);  c[5] = ^(d & M5);  c[6] = ^(d & M6);
      ecc_enc64 = {(^d) ^ (^c), c};
    end
  endfunction

  // Returns {status[1:0], corrected data[63:0]}; status 00 = clean, 01 = single-bit corrected, 10 = uncorrectable
  function logic [65:0] ecc_dec64(input logic [63:0] d, input logic [7:0] stored);
    logic [7:0]  calc;
    logic [6:0]  syn;
    logic        overall;
    logic [63:0] flip;
    logic [6:0]  hk;
    integer      k;
    begin
      calc    = ecc_enc64(d);
      syn     = calc[6:0] ^ stored[6:0];
      overall = (^d) ^ (^stored);
      flip    = 64'd0;
      for (k = 0; k < 64; k = k + 1) begin
        hk = {M6[k], M5[k], M4[k], M3[k], M2[k], M1[k], M0[k]};
        flip[k] = overall && (syn != 7'd0) && (hk == syn);
      end
      if (syn == 7'd0 && !overall)  ecc_dec64 = {2'b00, d};
      else if (overall)             ecc_dec64 = {2'b01, d ^ flip};   // single error (data, check or parity bit)
      else                          ecc_dec64 = {2'b10, d};          // even number of errors, syn != 0
    end
  endfunction

  function logic [127:0] ecc_enc_line(input logic [1023:0] line);
    integer w;
    begin
      for (w = 0; w < 16; w = w + 1) ecc_enc_line[w*8 +: 8] = ecc_enc64(line[w*64 +: 64]);
    end
  endfunction

  always_ff @(posedge clk_hbm_2300m or negedge rst_n) begin
    if (!rst_n) begin
      ecc_valid_q              <= '0;
      phy_row_col_addr         <= '0;
      phy_ecc_region_addr      <= '0;
      inline_ecc_code          <= '0;
      rsp_rdata                <= '0;
      rsp_id                   <= '0;
      rsp_valid                <= 1'b0;
      addr_error               <= 1'b0;
      ecc_single_bit_corrected <= 1'b0;
      ecc_double_bit_fault     <= 1'b0;
    end else begin
      rsp_valid                <= 1'b0;
      addr_error               <= 1'b0;
      ecc_single_bit_corrected <= 1'b0;
      ecc_double_bit_fault     <= 1'b0;

      if (req_valid) begin
        if (!in_usable_range) begin
          // Out-of-bounds access into reserved ECC region or beyond 34 GB slice
          addr_error <= 1'b1;
          rsp_id     <= req_id;
          rsp_rdata  <= '0;
          rsp_valid  <= 1'b1;
        end else begin
          phy_row_col_addr    <= req_offset_addr;
          phy_ecc_region_addr <= 37'h19_0000_0000 + (req_offset_addr >> 4);
          if (req_we) begin
            logic [1023:0] merged_line;
            merged_line = mem_array[line_idx];
            for (int w = 0; w < 16; w++) begin
              if (req_wstrb[w]) begin
                merged_line[w*64 +: 64] = req_wdata[w*64 +: 64];
              end else if ((^merged_line[w*64 +: 64]) === 1'bx) begin
                merged_line[w*64 +: 64] = 64'd0;
              end
            end
            mem_array[line_idx]   <= merged_line;
            ecc_array[line_idx]   <= ecc_enc_line(merged_line);
            ecc_valid_q[line_idx] <= 1'b1;
            inline_ecc_code       <= ecc_enc_line(merged_line);
          end else begin
            logic [1023:0] raw_line;
            logic [1023:0] cor_line;
            logic [127:0]  stored_ecc;
            logic [65:0]   dres;
            logic          any_sec, any_ded;
            integer        rw;
            raw_line = mem_array[line_idx];
            // Never-written (4-state X) lines read as zero (simulation only; real DRAM is initialised)
            if ((^raw_line) === 1'bx) raw_line = '0;
            // Backdoor-initialised lines have no stored code yet: encode the clean data so injected faults still decode
            stored_ecc = ecc_valid_q[line_idx] ? ecc_array[line_idx] : ecc_enc_line(raw_line);
            // Fault injection flips real stored bits (word 0): 01 = 1 bit (correctable), 10 = 2 bits (uncorrectable)
            if (inject_ecc_error == 2'b01)      raw_line = raw_line ^ 1024'd1;
            else if (inject_ecc_error == 2'b10) raw_line = raw_line ^ 1024'd3;
            cor_line = raw_line;
            any_sec  = 1'b0;
            any_ded  = 1'b0;
            for (rw = 0; rw < 16; rw = rw + 1) begin
              dres = ecc_dec64(raw_line[rw*64 +: 64], stored_ecc[rw*8 +: 8]);
              cor_line[rw*64 +: 64] = dres[63:0];
              if (dres[65:64] == 2'b01) any_sec = 1'b1;
              if (dres[65:64] == 2'b10) any_ded = 1'b1;
            end
            inline_ecc_code <= stored_ecc;
            rsp_id    <= req_id;
            rsp_valid <= 1'b1;
            if (any_ded) begin
              ecc_double_bit_fault <= 1'b1;
              rsp_rdata            <= raw_line;
            end else begin
              rsp_rdata <= cor_line;
              if (any_sec) begin
                ecc_single_bit_corrected <= 1'b1;
                // Demand scrub: write the corrected line back so the soft error does not accumulate
                if (inject_ecc_error == 2'b00) mem_array[line_idx] <= cor_line;
              end
            end
          end
        end
      end
    end
  end
endmodule
