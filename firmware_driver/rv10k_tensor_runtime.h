/* ============================================================================
 * File: firmware_driver/rv10k_tensor_runtime.h
 * Description: User-Space & Kernel C API for Dispatching Distributed RVV 1.0
 *              Workloads Across All 10 Boards (10,000 Cores, 1,000 GiB HBM3E)
 * ============================================================================ */
#ifndef RV10K_10K_TENSOR_RUNTIME_H
#define RV10K_10K_TENSOR_RUNTIME_H
#include <stdint.h>
#include <stddef.h>

#define RV10K_CLUSTER_NODES        10
#define RV10K_CORES_PER_NODE       1000
#define RV10K_TOTAL_CORES          10000
#define RV10K_USABLE_HBM3E_GB      1000ULL

typedef struct {
    void     *unified_hbm3e_base;  /* 1,000 GiB CXL 3.0 coherent base pointer */
    uint32_t  active_nodes_mask;   /* 0x3FF when all 10 PCBs are online */
    float     max_die_temp_c;      /* Monitored via GB300 copper loop BMC */
} rv10k_runtime_handle_t;

int rv10k_dispatch_rvv_gemm_10k(
    rv10k_runtime_handle_t *h,
    const void *matrix_a_hbm,
    const void *matrix_b_hbm,
    void       *matrix_c_hbm,
    uint32_t    m, uint32_t n, uint32_t k
);
#endif
