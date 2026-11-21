// =============================================================================
// File: rtl/include/rv10k_pkg.sv
// Project: XS100 (XS100 Compute & Accelerator Platform; formerly X10000 / RV10K-340G)
// Description: Global SIMT/RVV Compute ISA Opcodes, Compute-to-Memory Request /
//              Response Contract Types, MESI Coherency States, CXL 3.0 Coherent
//              Flit Structures & Default Platform Parameters.
//              Notes:
//                - Retains `package rv10k_pkg;` identifier for backward compatibility
//                  across all existing RTL modules and testbenches.
//                - Guarded by `ifndef RV10K_PKG_SV to prevent duplicate package
//                  elaboration errors if both rv10k_pkg.sv and x10000_pkg.sv are passed.
// =============================================================================
`timescale 1ns / 1ps
`ifndef RV10K_PKG_SV
`define RV10K_PKG_SV
package rv10k_pkg;
  // Default full-scale architectural parameters (overridable per module for FPGA/sim)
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

  // XS100 Compute-to-Memory Integration Contract Constants
  parameter int XS100_MEM_TIMEOUT_CYCLES   = 256;      // Bounded watchdog limit for CU_WAIT_MEM
  parameter logic [9:0] XS100_DMA_MASTER_ID = 10'h3FF; // Reserved 10-bit master ID for 100GbE DMA engine

  // Standard RISC-V RV64IMV + XS100 SIMT Compute 7-bit Major Opcodes
  typedef enum logic [6:0] {
    OPC_LOAD     = 7'b0000011, // Scalar/Vector Global Memory Load (VLE32.V / LD)
    OPC_MISC_MEM = 7'b0001111, // FENCE / Memory & Workgroup Barrier Synchronization
    OPC_OP_IMM   = 7'b0010011, // Scalar Immediate ALU (ADDI, SLLI, SLTI, XORI, ORI, ANDI, SRLI, SRAI)
    OPC_AUIPC    = 7'b0010111,
    OPC_STORE    = 7'b0100011, // Scalar/Vector Global Memory Store (VSE32.V / SD)
    OPC_OP       = 7'b0110011, // Scalar Register ALU & MUL/DIV
    OPC_LUI      = 7'b0110111,
    OPC_OP_V     = 7'b1010111, // 32-Lane SIMT Vector & BF16/FP32 Tensor Instructions
    OPC_BRANCH   = 7'b1100011, // Conditional Branch (BEQ, BNE, BLT, BGE, BLTU, BGEU)
    OPC_JALR     = 7'b1100111,
    OPC_JAL      = 7'b1101111, // Unconditional Jump & Link
    OPC_SYSTEM   = 7'b1110011  // CSR Read (mhartid), Workgroup Barrier (ECALL) & Exit (EBREAK)
  } riscv_opcode_e;

  // L1 / Directory Cache State Encoding (Valid/Shared/Modified + Snoop Invalidate subset)
  typedef enum logic [1:0] {
    MESI_I = 2'b00, // Invalid
    MESI_S = 2'b01, // Shared (Clean Valid)
    MESI_E = 2'b10, // Exclusive (Clean Valid)
    MESI_M = 2'b11  // Modified (Write-Through/Allocated Valid)
  } mesi_state_e;

  // XS100 Memory Transaction Response Status Codes
  typedef enum logic [1:0] {
    MEM_RSP_OK          = 2'b00, // Normal completion
    MEM_RSP_ERR_OOB     = 2'b01, // Out-of-bounds physical/slice address (>= 100 GiB per node or >= 1,000 GiB global)
    MEM_RSP_ERR_ECC_DED = 2'b10, // Uncorrectable double-bit ECC fault
    MEM_RSP_ERR_TIMEOUT = 2'b11  // Unroutable remote/fabric target or watchdog timeout
  } xs100_mem_status_e;

  // CXL 3.0 / Inter-Board Coherent Fabric Flit Structure
  typedef struct packed {
    logic          valid;
    logic          is_response;
    logic          we;
    logic [3:0]    src_pcb_id;     // 0..9
    logic [3:0]    dst_pcb_id;     // 0..9
    logic [9:0]    req_core_id;    // 0..999 on source PCB (or 10'h3FF for DMA)
    logic [39:0]   global_addr;    // 40-bit Unified Address (0 .. 1,000 GiB)
    logic [2:0]    cxl_cmd;        // 0=RdShared, 1=RdOwn, 2=WrBack, 3=BackInv, 4=RspData
    logic          addr_error;     // Out-of-bounds or unmapped address error flag
    logic [1023:0] data_line;      // 128-Byte Cacheline / 32-Lane Vector Payload
  } cxl3_coherent_flit_t;
endpackage
`endif
