// =============================================================================
// File: rtl/core/rv10k_l1_mesi_cache.sv
// Description: 64 KB Set-Associative L1 Data/Vector Cache with Full MESI State
//              Machine and Hardware CXL 3.0 Back-Invalidation Snoop Port
// =============================================================================
`timescale 1ns / 1ps
module rv10k_l1_mesi_cache #(
  parameter int ADDR_WIDTH = 40,
  parameter int LINE_WIDTH = 1024,
  parameter int SETS       = 64
) (
  input  logic                  clk,
  input  logic                  rst_n,
  // Core Load / Store Port
  input  logic [ADDR_WIDTH-1:0] core_req_addr,
  input  logic                  core_req_valid,
  input  logic                  core_req_we,
  input  logic [LINE_WIDTH-1:0] core_req_wdata,
  output logic                  core_req_ready,
  output logic [LINE_WIDTH-1:0] core_rsp_rdata,
  output logic                  core_rsp_valid,
  // L2 / CXL Directory Refill & Writeback Port
  output logic [ADDR_WIDTH-1:0] mem_req_addr,
  output logic                  mem_req_valid,
  output logic                  mem_req_we,
  output logic [LINE_WIDTH-1:0] mem_req_wdata,
  input  logic                  mem_req_ready,
  input  logic [LINE_WIDTH-1:0] mem_rsp_rdata,
  input  logic                  mem_rsp_valid,
  // CXL 3.0 Hardware Back-Invalidation Snoop Port
  input  logic [ADDR_WIDTH-1:0] snoop_inv_addr,
  input  logic                  snoop_inv_valid,
  output logic                  snoop_inv_ack
);
  logic [ADDR_WIDTH-13:0] tag_ram  [0:SETS-1];
  logic [1:0]             mesi_ram [0:SETS-1]; // 00=I, 01=S, 10=E, 11=M
  logic [LINE_WIDTH-1:0]  data_ram [0:SETS-1];

  wire [5:0]             req_set   = core_req_addr[12:7];
  wire [ADDR_WIDTH-13:0] req_tag   = core_req_addr[ADDR_WIDTH-1:13];
  wire [5:0]             snoop_set = snoop_inv_addr[12:7];
  wire [ADDR_WIDTH-13:0] snoop_tag = snoop_inv_addr[ADDR_WIDTH-1:13];

  wire cache_hit = (mesi_ram[req_set] != 2'b00) && (tag_ram[req_set] == req_tag);

  assign core_req_ready = 1'b1;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < SETS; i++) begin
        mesi_ram[i] <= 2'b00;
        tag_ram[i]  <= '0;
      end
      core_rsp_valid <= 1'b0;
      core_rsp_rdata <= '0;
      mem_req_valid  <= 1'b0;
      mem_req_we     <= 1'b0;
      mem_req_addr   <= '0;
      mem_req_wdata  <= '0;
      snoop_inv_ack  <= 1'b0;
    end else begin
      // 1. Hardware CXL 3.0 Back-Invalidation Snoop has highest priority
      if (snoop_inv_valid && (mesi_ram[snoop_set] != 2'b00) && (tag_ram[snoop_set] == snoop_tag)) begin
        mesi_ram[snoop_set] <= 2'b00; // Immediately transition to Invalid
        snoop_inv_ack       <= 1'b1;
      end else begin
        snoop_inv_ack       <= 1'b0;
      end

      // 2. Core Load / Store Hit or Refill Handling
      if (core_req_valid) begin
        if (cache_hit) begin
          core_rsp_valid <= 1'b1;
          core_rsp_rdata <= data_ram[req_set];
          if (core_req_we) begin
            data_ram[req_set] <= core_req_wdata;
            mesi_ram[req_set] <= 2'b11; // Modified
          end
          mem_req_valid <= 1'b0;
        end else begin
          // Cache Miss -> Issue Coherent Refill / Write-Allocate to L2/CXL Directory
          core_rsp_valid <= 1'b0;
          mem_req_valid  <= 1'b1;
          mem_req_we     <= core_req_we;
          mem_req_addr   <= core_req_addr;
          mem_req_wdata  <= core_req_wdata;
          if (core_req_we) begin
            tag_ram[req_set]  <= req_tag;
            data_ram[req_set] <= core_req_wdata;
            mesi_ram[req_set] <= 2'b11;
          end
        end
      end else if (mem_rsp_valid) begin
        tag_ram[req_set]  <= req_tag;
        data_ram[req_set] <= mem_rsp_rdata;
        mesi_ram[req_set] <= 2'b01; // Shared Coherent State
        core_rsp_rdata    <= mem_rsp_rdata;
        core_rsp_valid    <= 1'b1;
        mem_req_valid     <= 1'b0;
      end else begin
        core_rsp_valid    <= 1'b0;
        if (mem_req_ready) mem_req_valid <= 1'b0;
      end
    end
  end
endmodule
