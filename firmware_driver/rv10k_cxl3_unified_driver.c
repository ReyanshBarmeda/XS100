/* ============================================================================
 * File: firmware_driver/rv10k_cxl3_unified_driver.c
 * Description: Host/Cluster CXL 3.0 Unified Memory & 10,000-Core RISC-V
 *              RVV 1.0 Kernel Dispatcher across 10 Node PCBs (340 GB Pool)
 * ============================================================================ */
#include <stdint.h>
#include <stddef.h>

#define RV10K_NUM_BOARDS          10
#define RV10K_CORES_PER_BOARD     1000
#define RV10K_TOTAL_CORES         (RV10K_NUM_BOARDS * RV10K_CORES_PER_BOARD)
#define RV10K_USABLE_GB_PER_BOARD 34ULL
#define RV10K_TOTAL_UNIFIED_BYTES (340ULL * 1024ULL * 1024ULL * 1024ULL)

typedef struct {
    uint64_t global_hdm_base;    /* 0x000_0000_0000 */
    uint64_t total_usable_bytes; /* 340 GB Hardware-Coherent CXL.mem */
    uint32_t active_riscv_cores; /* 10,000 RV64GCV Cores */
} rv10k_cluster_ctx_t;

/* Decode which of the 10 PCBs owns a given unified 64-bit pointer */
static inline uint8_t rv10k_addr_to_node_id(uint64_t phys_addr) {
    const uint64_t slice_bytes = RV10K_USABLE_GB_PER_BOARD << 30;
    return (uint8_t)(phys_addr / slice_bytes);
}
