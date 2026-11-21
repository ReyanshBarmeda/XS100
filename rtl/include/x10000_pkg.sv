// =============================================================================
// File: rtl/include/x10000_pkg.sv
// Project: XS100 (XS100 Compute & Accelerator Platform; formerly X10000 / RV10K-340G)
// Description: Compatibility header alias for `rv10k_pkg.sv`. Guarded by
//              `ifndef RV10K_PKG_SV so passing both files in a compilation unit
//              never causes duplicate package declaration errors.
// =============================================================================
`timescale 1ns / 1ps
`ifndef RV10K_PKG_SV
`define RV10K_PKG_SV
package rv10k_pkg;
  parameter int NUM_PCB_BOARDS             = 10;
  parameter int CLUSTERS_PER_PCB           = 4;
  parameter int CORES_PER_CLUSTER          = 250;
  parameter int CORES_PER_PCB              = CLUSTERS_PER_PCB * CORES_PER_CLUSTER; // 1,000
  parameter int TOTAL_CLUSTER_CORES        = NUM_PCB_BOARDS * CORES_PER_PCB;       // 10,000
  parameter int SIMT_LANES_PER_CU          = 32;   // 32 x 32-bit lanes = 1,024-bit SIMT/Vector Datapath
  parameter int RVV_VLEN_BITS              = 1024;
  parameter int HBM3E_RAW_GB_PER_PCB       = 108;  // 3 x 36 GB 12-Hi HBM3E stacks per board
  parameter int HBM3E_USE_GB_PER_PCB       = 100;  // 100 GiB usable slice + inline ECC region per board
  parameter int TOTAL_UNIFIED_VRAM_GB      = 1000; // 10 x 100 GiB = 1,000 GiB (about 1.07 TB) global address map

  parameter int XS100_MEM_TIMEOUT_CYCLES   = 256;
  parameter logic [9:0] XS100_DMA_MASTER_ID = 10'h3FF;

  typedef enum logic [6:0] {
    OPC_LOAD     = 7'b0000011,
    OPC_MISC_MEM = 7'b0001111,
    OPC_OP_IMM   = 7'b0010011,
    OPC_AUIPC    = 7'b0010111,
    OPC_STORE    = 7'b0100011,
    OPC_OP       = 7'b0110011,
    OPC_LUI      = 7'b0110111,
    OPC_OP_V     = 7'b1010111,
    OPC_BRANCH   = 7'b1100011,
    OPC_JALR     = 7'b1100111,
    OPC_JAL      = 7'b1101111,
    OPC_SYSTEM   = 7'b1110011
  } riscv_opcode_e;

  typedef enum logic [1:0] {
    MESI_I = 2'b00,
    MESI_S = 2'b01,
    MESI_E = 2'b10,
    MESI_M = 2'b11
  } mesi_state_e;

  typedef enum logic [1:0] {
    MEM_RSP_OK          = 2'b00,
    MEM_RSP_ERR_OOB     = 2'b01,
    MEM_RSP_ERR_ECC_DED = 2'b10,
    MEM_RSP_ERR_TIMEOUT = 2'b11
  } xs100_mem_status_e;

  typedef struct packed {
    logic          valid;
    logic          is_response;
    logic          we;
    logic [3:0]    src_pcb_id;
    logic [3:0]    dst_pcb_id;
    logic [9:0]    req_core_id;
    logic [39:0]   global_addr;
    logic [2:0]    cxl_cmd;
    logic          addr_error;
    logic [1023:0] data_line;
  } cxl3_coherent_flit_t;
endpackage
`endif
