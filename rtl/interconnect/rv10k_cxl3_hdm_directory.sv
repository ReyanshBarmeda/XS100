// =============================================================================
// File: rtl/interconnect/rv10k_cxl3_hdm_directory.sv
// Project: XS100 Compute & Accelerator Platform (formerly X10000 / RV10K-340G)
// Description: CXL 3.0 Type-2/3 Home Agent, 10-Board Global 340 GB Address
//              Decoder & Coherent Request/Response Router.
//              Repaired:
//                1. Replaces unsynthesizable 40-bit `/` and `%` and removes `break;`
//                   inside `always_comb` loop by using a clean ascending range compare
//                   across the 10 x 100 GiB slices (`0x19_0000_0000` bytes/board).
//                2. Preserves `req_wdata`, `req_we`, and `req_id` on both local HBM3E
//                   and remote CXL Copper Mesh transactions.
//                3. Routes global out-of-range addresses (`>= 1,000 GiB`, i.e.,
//                   `>= 10 * SLICE_BYTES`) to the local HBM controller's reserved
//                   out-of-bounds offset (`37'h19_0000_0000`) so `addr_error` asserts
//                   deterministically instead of emitting a bogus remote Node 9 flit.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_cxl3_hdm_directory #(
  parameter int LOCAL_NODE_ID = 0,
  parameter int ADDR_WIDTH    = 40,
  parameter int DATA_WIDTH    = 1024
) (
  input  logic                  clk,
  input  logic                  rst_n,
  input  logic [3:0]            strap_node_id,
  input  logic [ADDR_WIDTH-1:0] req_global_addr,
  input  logic                  req_valid,
  input  logic                  req_we,
  input  logic [9:0]            req_id,
  input  logic [DATA_WIDTH-1:0] req_wdata,
  input  logic [15:0]           req_wstrb = 16'hFFFF,
  // Local HBM3E Controller Port
  output logic [36:0]           hbm_local_addr,
  output logic [36:0]           hbm_ecc_addr,
  output logic                  hbm_cmd_valid,
  output logic                  hbm_cmd_we,
  output logic [9:0]            hbm_req_id,
  output logic [DATA_WIDTH-1:0] hbm_wdata,
  output logic [15:0]           hbm_wstrb,
  output logic [63:0]           hbm_inline_ecc_syndrome,
  // Remote GB300 Copper Mesh Port
  output logic [3:0]            mesh_dest_node_id,
  output logic [ADDR_WIDTH-1:0] mesh_flit_addr,
  output logic                  mesh_flit_we,
  output logic [9:0]            mesh_flit_req_id,
  output logic [DATA_WIDTH-1:0] mesh_flit_wdata,
  output logic [15:0]           mesh_flit_wstrb,
  output logic                  mesh_flit_valid
);
  localparam logic [39:0] SLICE_BYTES      = 40'h19_0000_0000; // 100 GiB per Node PCB
  localparam logic [39:0] GLOBAL_MAX_BYTES = 40'hFA_0000_0000; // 10 x 100 GiB = 1,000 GiB

  logic [3:0]  target_node;
  logic [36:0] local_offset;
  logic        global_oob;

  // Synthesizable 10-slice ascending range decoder (no 40-bit divider and no `break` statement)
  always_comb begin
    target_node  = 4'd0;
    local_offset = req_global_addr[36:0];
    global_oob   = (req_global_addr >= GLOBAL_MAX_BYTES);
    if (global_oob) begin
      target_node  = strap_node_id;
      local_offset = 37'h19_0000_0000; // Reserved OOB offset >= 100 GiB triggers HBM addr_error
    end else begin
      for (int n = 0; n < 10; n++) begin
        if (req_global_addr >= (40'(n) * SLICE_BYTES)) begin
          target_node  = 4'(n);
          local_offset = 37'(req_global_addr - (40'(n) * SLICE_BYTES));
        end
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      hbm_local_addr          <= '0;
      hbm_ecc_addr            <= '0;
      hbm_cmd_valid           <= 1'b0;
      hbm_cmd_we              <= 1'b0;
      hbm_req_id              <= '0;
      hbm_wdata               <= '0;
      hbm_wstrb               <= 16'hFFFF;
      hbm_inline_ecc_syndrome <= '0;
      mesh_dest_node_id       <= '0;
      mesh_flit_addr          <= '0;
      mesh_flit_we            <= 1'b0;
      mesh_flit_req_id        <= '0;
      mesh_flit_wdata         <= '0;
      mesh_flit_wstrb         <= 16'hFFFF;
      mesh_flit_valid         <= 1'b0;
    end else if (req_valid) begin
      if (target_node == strap_node_id) begin
        hbm_local_addr          <= local_offset;
        hbm_ecc_addr            <= 37'h19_0000_0000 + (local_offset >> 4);
        hbm_cmd_valid           <= 1'b1;
        hbm_cmd_we              <= req_we;
        hbm_req_id              <= req_id;
        hbm_wdata               <= req_wdata;
        hbm_wstrb               <= req_wstrb;
        hbm_inline_ecc_syndrome <= ^req_wdata[63:0] ^ req_global_addr[39:0];
        mesh_flit_valid         <= 1'b0;
      end else begin
        mesh_dest_node_id       <= target_node;
        mesh_flit_addr          <= req_global_addr;
        mesh_flit_we            <= req_we;
        mesh_flit_req_id        <= req_id;
        mesh_flit_wdata         <= req_wdata;
        mesh_flit_wstrb         <= req_wstrb;
        mesh_flit_valid         <= 1'b1;
        hbm_cmd_valid           <= 1'b0;
      end
    end else begin
      hbm_cmd_valid   <= 1'b0;
      mesh_flit_valid <= 1'b0;
    end
  end
endmodule
