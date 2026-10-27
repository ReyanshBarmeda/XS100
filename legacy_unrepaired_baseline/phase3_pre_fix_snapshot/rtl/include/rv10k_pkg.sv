// =============================================================================
// File: rtl/include/rv10k_pkg.sv
// Project: X10000 (RV10K-340G — 10 PCBs x 1,000 GPU Compute Cores + 34 GB HBM3E/PCB)
// Description: Global SIMT/RVV GPU ISA Opcodes, Memory Request/Response Tags,
//              CXL 3.0 Coherent Flit Types & Cluster Parameters
// =============================================================================
`timescale 1ns / 1ps
package rv10k_pkg;
  parameter int NUM_PCB_BOARDS        = 10;
  parameter int CLUSTERS_PER_PCB      = 4;
  parameter int CORES_PER_CLUSTER     = 250;
  parameter int CORES_PER_PCB         = CLUSTERS_PER_PCB * CORES_PER_CLUSTER; // 1,000
  parameter int TOTAL_CLUSTER_CORES   = NUM_PCB_BOARDS * CORES_PER_PCB;       // 10,000
  parameter int SIMT_LANES_PER_CU     = 32;   // 32 x 32-bit lanes = 1,024-bit SIMT/Vector Datapath
  parameter int RVV_VLEN_BITS         = 1024;
  parameter int HBM3E_RAW_GB_PER_PCB  = 36;   // 1x 36 GB 12-Hi HBM3E Stack/PCB
  parameter int HBM3E_USE_GB_PER_PCB  = 34;   // 34 GB Usable + 2 GB Inline ECC
  parameter int TOTAL_UNIFIED_VRAM_GB = 340;  // 10 x 34 GB = 340 GB Coherent Pool

  // Standard RISC-V RV64GCV + X10000 SIMT GPU 7-bit Major Opcodes
  typedef enum logic [6:0] {
    OPC_LOAD     = 7'b0000011, // Scalar/Vector Global Memory Load (VLE32.V / LD)
    OPC_STORE    = 7'b0100011, // Scalar/Vector Global Memory Store (VSE32.V / SD)
    OPC_OP_IMM   = 7'b0010011, // Scalar Immediate ALU (ADDI, SLLI, SLTI, XORI, ORI, ANDI)
    OPC_OP       = 7'b0110011, // Scalar Register ALU & MUL/DIV
    OPC_AUIPC    = 7'b0010111,
    OPC_LUI      = 7'b0110111,
    OPC_BRANCH   = 7'b1100011, // Conditional Branch (BEQ, BNE, BLT, BGE)
    OPC_JALR     = 7'b1100111,
    OPC_JAL      = 7'b1101111, // Unconditional Jump & Link
    OPC_OP_V     = 7'b1010111, // 32-Lane SIMT Vector & BF16/FP32 Tensor Instructions
    OPC_SYSTEM   = 7'b1110011  // CSR Read (mhartid/lane_mask), Workgroup Barrier & Kernel Exit (EBREAK)
  } riscv_opcode_e;

  // L1 / Directory MESI Cache Coherency States
  typedef enum logic [1:0] {
    MESI_I = 2'b00, // Invalid
    MESI_S = 2'b01, // Shared (Clean)
    MESI_E = 2'b10, // Exclusive (Clean)
    MESI_M = 2'b11  // Modified (Dirty)
  } mesi_state_e;

  // CXL 3.0 Coherent Fabric Flit (Full Request + Write Payload + Source Routing Tag)
  typedef struct packed {
    logic          valid;
    logic          is_response;
    logic          we;
    logic [3:0]    src_pcb_id;     // 0..9
    logic [3:0]    dst_pcb_id;     // 0..9
    logic [9:0]    req_core_id;    // 0..999 on source PCB
    logic [39:0]   global_addr;    // 40-bit Unified Address (0 .. 340 GB)
    logic [2:0]    cxl_cmd;        // 0=RdShared, 1=RdOwn, 2=WrBack, 3=BackInv, 4=RspData
    logic          addr_error;     // Out-of-bounds or unmapped address error flag
    logic [1023:0] data_line;      // 128-Byte Cacheline / 32-Lane Vector Payload
  } cxl3_coherent_flit_t;
endpackage
