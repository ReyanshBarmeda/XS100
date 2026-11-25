`timescale 1ns / 1ps
// =============================================================================
// rv10k_peer_store_snoop: store-to-peer-L1 invalidation for a write-through L1 cluster.
// When core `src` has a store accepted by the cluster arbiter, every OTHER core's L1 gets a back-invalidate
// for that line in the same cycle (the core's own L1 already updated its copy). Remote/DMA snoops come in on
// ext_snoop_* and have priority: a store is held off (store_stall) in a cycle where an external snoop is
// active, so the single snoop address bus never has to carry two addresses.
// =============================================================================
module rv10k_peer_store_snoop #(
  parameter int N          = 250,
  parameter int ADDR_WIDTH = 40
)(
  input  logic [ADDR_WIDTH-1:0] ext_snoop_addr,
  input  logic                  ext_snoop_valid,
  input  logic                  store_fire,      // a store request is being accepted this cycle
  input  logic [N-1:0]          store_src_onehot,
  input  logic [ADDR_WIDTH-1:0] store_addr,
  output logic                  store_stall,     // hold the store this cycle
  output logic [ADDR_WIDTH-1:0] snoop_bus_addr,
  output logic [N-1:0]          core_snoop_valid
);
  assign store_stall    = ext_snoop_valid;
  wire   peer_snoop     = store_fire && !ext_snoop_valid;
  assign snoop_bus_addr = ext_snoop_valid ? ext_snoop_addr : store_addr;
  assign core_snoop_valid = {N{ext_snoop_valid}} | ({N{peer_snoop}} & ~store_src_onehot);
endmodule
