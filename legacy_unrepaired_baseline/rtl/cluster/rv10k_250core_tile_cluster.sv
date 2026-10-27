// =============================================================================
// File: rtl/cluster/rv10k_250core_tile_cluster.sv
// Description: 250-Core RISC-V RV64GCV Tile Cluster (4 per PCB = 1,000 Cores/PCB)
//              Physically instantiates 250 rv10k_riscv_rvv_core instances and
//              a 250-to-1 Round-Robin Coherent NoC Mesh Arbiter.
// =============================================================================
`timescale 1ns / 1ps
module rv10k_250core_tile_cluster #(
  parameter int PCB_NODE_ID   = 0,
  parameter int CLUSTER_ID    = 0,
  parameter int ACTIVE_CORES  = 250,
  parameter int ADDR_WIDTH    = 40,
  parameter int VLEN_BITS     = 1024
) (
  input  logic                  clk,
  input  logic                  rst_n,
  input  logic [255:0]          efuse_core_enable_mask,
  // Broadcast Instruction / Kernel Stream
  input  logic [31:0]           cluster_imem_instr,
  // Coherent Request Port to Node L3 / CXL Directory
  output logic [ADDR_WIDTH-1:0] cluster_noc_req_addr,
  output logic                  cluster_noc_req_valid,
  output logic                  cluster_noc_req_we,
  output logic [VLEN_BITS-1:0]  cluster_noc_req_wdata,
  input  logic                  cluster_noc_req_ready,
  input  logic [VLEN_BITS-1:0]  cluster_noc_rsp_rdata,
  input  logic                  cluster_noc_rsp_valid,
  // CXL 3.0 Hardware Back-Invalidation Snoop Broadcast
  input  logic [ADDR_WIDTH-1:0] snoop_addr,
  input  logic                  snoop_valid,
  output logic                  snoop_any_ack,
  output logic [31:0]           cluster_active_fpu_lanes
);
  logic [ADDR_WIDTH-1:0] core_req_addr  [0:ACTIVE_CORES-1];
  logic                  core_req_valid [0:ACTIVE_CORES-1];
  logic                  core_req_we    [0:ACTIVE_CORES-1];
  logic [VLEN_BITS-1:0]  core_req_wdata [0:ACTIVE_CORES-1];
  logic [ACTIVE_CORES-1:0] core_snoop_ack;
  logic [15:0]           core_lanes     [0:ACTIVE_CORES-1];

  // Instantiate all 250 RISC-V RV64GCV + 1024-bit RVV 1.0 Cores in this Cluster
  genvar c;
  generate
    for (c = 0; c < ACTIVE_CORES; c++) begin : gen_rv64gcv_core
      localparam int GLOBAL_HART_ID = (PCB_NODE_ID * 1000) + (CLUSTER_ID * 250) + c;
      logic [ADDR_WIDTH-1:0] unused_pc;
      wire core_en = efuse_core_enable_mask[c];

      rv10k_riscv_rvv_core #(
        .CORE_GLOBAL_ID(GLOBAL_HART_ID),
        .VLEN_BITS     (VLEN_BITS),
        .ADDR_WIDTH    (ADDR_WIDTH)
      ) u_core (
        .clk             (clk),
        .rst_n           (rst_n & core_en),
        .imem_instr_in   (cluster_imem_instr),
        .imem_pc_out     (unused_pc),
        .mem_req_addr    (core_req_addr[c]),
        .mem_req_valid   (core_req_valid[c]),
        .mem_req_we      (core_req_we[c]),
        .mem_req_wdata   (core_req_wdata[c]),
        .mem_req_ready   (cluster_noc_req_ready),
        .mem_rsp_rdata   (cluster_noc_rsp_rdata),
        .mem_rsp_valid   (cluster_noc_rsp_valid),
        .snoop_inv_addr  (snoop_addr),
        .snoop_inv_valid (snoop_valid),
        .snoop_inv_ack   (core_snoop_ack[c]),
        .fpu_active_lanes(core_lanes[c])
      );
    end
  endgenerate

  // 250-Way Round-Robin Coherent NoC Request Arbiter
  logic [7:0] rr_ptr;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rr_ptr                   <= 8'd0;
      cluster_noc_req_addr     <= '0;
      cluster_noc_req_valid    <= 1'b0;
      cluster_noc_req_we       <= 1'b0;
      cluster_noc_req_wdata    <= '0;
      cluster_active_fpu_lanes <= 32'd0;
    end else begin
      rr_ptr <= (rr_ptr == 8'(ACTIVE_CORES - 1)) ? 8'd0 : (rr_ptr + 8'd1);
      cluster_noc_req_addr     <= core_req_addr[rr_ptr];
      cluster_noc_req_valid    <= core_req_valid[rr_ptr];
      cluster_noc_req_we       <= core_req_we[rr_ptr];
      cluster_noc_req_wdata    <= core_req_wdata[rr_ptr];
      cluster_active_fpu_lanes <= {16'd0, core_lanes[rr_ptr]} * 32'(ACTIVE_CORES);
    end
  end

  assign snoop_any_ack = |core_snoop_ack;
endmodule
