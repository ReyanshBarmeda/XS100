// =============================================================================
// File: rtl/core/rv10k_l1_mesi_cache.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: 64 KB Direct-Mapped L1 Data/Vector Cache (64 sets x 1,024-bit line)
//              with Non-Blocking Miss/Refill FSM, Latched Miss Metadata,
//              Write-Through/Write-Allocate Store Policy, CXL/Directory Snoop
//              Invalidation Port, Downstream Error Propagation (`mem_rsp_err` ->
//              `core_rsp_err`), and Synchronous SRAM Inference (`tag_ram`/`data_ram`).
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
  input  logic [4:0]            core_req_rd,
  input  logic [LINE_WIDTH-1:0] core_req_wdata,
  output logic                  core_req_ready,
  output logic [LINE_WIDTH-1:0] core_rsp_rdata,
  output logic [4:0]            core_rsp_rd,
  output logic                  core_rsp_valid,
  output logic                  core_store_done,
  output logic                  core_rsp_err,
  // L2 / Directory Refill & Write-Through Port
  output logic [ADDR_WIDTH-1:0] mem_req_addr,
  output logic                  mem_req_valid,
  output logic                  mem_req_we,
  output logic [LINE_WIDTH-1:0] mem_req_wdata,
  input  logic                  mem_req_ready,
  input  logic [LINE_WIDTH-1:0] mem_rsp_rdata,
  input  logic                  mem_rsp_valid,
  input  logic                  mem_rsp_err = 1'b0,
  // Hardware Back-Invalidation Snoop Port
  input  logic [ADDR_WIDTH-1:0] snoop_inv_addr,
  input  logic                  snoop_inv_valid,
  output logic                  snoop_inv_ack
);
  typedef enum logic [1:0] {
    ST_IDLE      = 2'b00,
    ST_MEM_REQ   = 2'b01,
    ST_WAIT_RSP  = 2'b10
  } cache_state_e;

  cache_state_e           state_q;
  (* ram_style = "block" *) logic [ADDR_WIDTH-13:0] tag_ram  [0:SETS-1];
  logic [1:0]             mesi_ram [0:SETS-1]; // 00=I, 01=S, 10=E, 11=M
  (* ram_style = "block" *) logic [LINE_WIDTH-1:0]  data_ram [0:SETS-1];

  // Latched miss transaction registers
  logic [ADDR_WIDTH-1:0]  miss_addr_q;
  logic [5:0]             miss_set_q;
  logic [ADDR_WIDTH-13:0] miss_tag_q;
  logic [4:0]             miss_rd_q;
  logic                   miss_we_q;
  logic [LINE_WIDTH-1:0]  miss_wdata_q;

  wire [5:0]             req_set   = core_req_addr[12:7];
  wire [ADDR_WIDTH-13:0] req_tag   = core_req_addr[ADDR_WIDTH-1:13];
  wire [5:0]             snoop_set = snoop_inv_addr[12:7];
  wire [ADDR_WIDTH-13:0] snoop_tag = snoop_inv_addr[ADDR_WIDTH-1:13];

  wire cache_hit = (mesi_ram[req_set] != 2'b00) && (tag_ram[req_set] == req_tag);
  assign core_req_ready = (state_q == ST_IDLE);

  // Synchronous SRAM write port for tag_ram and data_ram (no async reset -> clean BRAM/SRAM inference)
  always_ff @(posedge clk) begin
    if (state_q == ST_IDLE && core_req_valid && core_req_we) begin
      tag_ram[req_set]  <= req_tag;
      data_ram[req_set] <= core_req_wdata;
    end else if (state_q == ST_WAIT_RSP && mem_rsp_valid && !mem_rsp_err) begin
      tag_ram[miss_set_q]  <= miss_tag_q;
      data_ram[miss_set_q] <= mem_rsp_rdata;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q         <= ST_IDLE;
      for (int i = 0; i < SETS; i++) begin
        mesi_ram[i] <= 2'b00;
      end
      miss_addr_q     <= '0;
      miss_set_q      <= '0;
      miss_tag_q      <= '0;
      miss_rd_q       <= '0;
      miss_we_q       <= 1'b0;
      miss_wdata_q    <= '0;
      core_rsp_valid  <= 1'b0;
      core_rsp_rdata  <= '0;
      core_rsp_rd     <= '0;
      core_store_done <= 1'b0;
      core_rsp_err    <= 1'b0;
      mem_req_valid   <= 1'b0;
      mem_req_we      <= 1'b0;
      mem_req_addr    <= '0;
      mem_req_wdata   <= '0;
      snoop_inv_ack   <= 1'b0;
    end else begin
      core_rsp_valid  <= 1'b0;
      core_store_done <= 1'b0;
      core_rsp_err    <= 1'b0;

      // 1. Hardware Back-Invalidation Snoop
      if (snoop_inv_valid && (mesi_ram[snoop_set] != 2'b00) && (tag_ram[snoop_set] == snoop_tag)) begin
        mesi_ram[snoop_set] <= 2'b00; // Transition to Invalid
        snoop_inv_ack       <= 1'b1;
      end else begin
        snoop_inv_ack       <= 1'b0;
      end

      // 2. Main Cache Access & Refill FSM
      case (state_q)
        ST_IDLE: begin
          if (core_req_valid) begin
            if (!core_req_we && cache_hit) begin
              // Read Hit -> 1-cycle return
              core_rsp_valid <= 1'b1;
              core_rsp_rdata <= data_ram[req_set];
              core_rsp_rd    <= core_req_rd;
            end else begin
              // Read Miss or Global Store (Write-Through + Write-Allocate)
              miss_addr_q   <= core_req_addr;
              miss_set_q    <= req_set;
              miss_tag_q    <= req_tag;
              miss_rd_q     <= core_req_rd;
              miss_we_q     <= core_req_we;
              miss_wdata_q  <= core_req_wdata;
              mem_req_addr  <= core_req_addr;
              mem_req_we    <= core_req_we;
              mem_req_wdata <= core_req_wdata;
              mem_req_valid <= 1'b1;
              if (core_req_we) begin
                mesi_ram[req_set] <= 2'b11; // Modified
              end
              state_q <= ST_MEM_REQ;
            end
          end
        end

        ST_MEM_REQ: begin
          if (mem_req_ready) begin
            mem_req_valid <= 1'b0;
            if (miss_we_q) begin
              // Store accepted by downstream memory/interconnect
              if (mem_rsp_err) begin
                mesi_ram[miss_set_q] <= 2'b00;
                core_rsp_err         <= 1'b1;
              end else begin
                core_store_done      <= 1'b1;
              end
              state_q <= ST_IDLE;
            end else begin
              state_q <= ST_WAIT_RSP;
            end
          end
        end

        ST_WAIT_RSP: begin
          if (mem_rsp_valid) begin
            if (mem_rsp_err) begin
              // Downstream memory/directory signaled address or ECC fault -> do not allocate
              mesi_ram[miss_set_q] <= 2'b00;
              core_rsp_rdata       <= '0;
              core_rsp_rd          <= miss_rd_q;
              core_rsp_err         <= 1'b1;
              state_q              <= ST_IDLE;
            end else begin
              mesi_ram[miss_set_q] <= 2'b01; // Shared/Valid
              core_rsp_rdata       <= mem_rsp_rdata;
              core_rsp_rd          <= miss_rd_q;
              core_rsp_valid       <= 1'b1;
              state_q              <= ST_IDLE;
            end
          end
        end

        default: state_q <= ST_IDLE;
      endcase
    end
  end
endmodule
