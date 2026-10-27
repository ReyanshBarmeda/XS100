#ifndef RV10K_ETH100G_RUNTIME_H
#define RV10K_ETH100G_RUNTIME_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * X10K-ETH Layer-2 / UDP Wire Protocol Specification
 * IEEE 802.3bm / 802.3bj 100GBASE-SR4 / CR4 (4x25.78125 GBd NRZ, RS(528,514))
 * ============================================================================ */
#define X10K_ETHERTYPE              0x88B5U
#define X10K_UDP_PORT               0x4E20U /* UDP Port 20000 */
#define X10K_HEADER_MAGIC           0x5831U /* "X1" */
#define X10K_PROTOCOL_VERSION       0x01U

#define X10K_NUM_BOARDS             10U
#define X10K_CORES_PER_BOARD        1000U
#define X10K_TOTAL_CORES            10000U
#define X10K_HBM_BYTES_PER_BOARD    (36ULL * 1024ULL * 1024ULL * 1024ULL)

/* Packet Message Types (msg_type) */
typedef enum {
    X10K_PKT_DISCOVER_REQ      = 0x01,
    X10K_PKT_DISCOVER_RSP      = 0x02,
    X10K_PKT_CSR_WRITE_REQ     = 0x03,
    X10K_PKT_CSR_READ_REQ      = 0x04,
    X10K_PKT_DMA_WRITE_REQ     = 0x05,
    X10K_PKT_DMA_READ_REQ      = 0x06,
    X10K_PKT_DMA_READ_RSP      = 0x07,
    X10K_PKT_DMA_ACK           = 0x08,
    X10K_PKT_KERNEL_LAUNCH_REQ = 0x09,
    X10K_PKT_KERNEL_DONE_IRQ   = 0x0A,
    X10K_PKT_DMA_NACK_RETX     = 0x0B
} x10k_pkt_type_t;

/* Packet Flags */
#define X10K_FLAG_ACK_REQ           (1U << 0)
#define X10K_FLAG_EOP               (1U << 1)
#define X10K_FLAG_ECC_SECDED        (1U << 2)
#define X10K_FLAG_RETRANSMIT        (1U << 3)

/* Memory-Mapped & Network-Accessible CSR Offsets */
#define RV10K_CSR_ETH_NODE_INFO       0x0000U
#define RV10K_CSR_ETH_MAC_ADDR_LO     0x0008U
#define RV10K_CSR_ETH_LINK_STATUS     0x0010U
#define RV10K_CSR_KERNEL_PC_INIT      0x0018U
#define RV10K_CSR_KERNEL_ARG_BASE     0x0020U
#define RV10K_CSR_KERNEL_CTRL_STATUS  0x0028U
#define RV10K_CSR_DMA_RX_RING_BASE    0x0030U
#define RV10K_CSR_DMA_TX_RING_BASE    0x0038U
#define RV10K_CSR_PERF_CYCLE_COUNT    0x0040U
#define RV10K_CSR_PERF_PKT_COUNTERS   0x0048U
#define RV10K_CSR_ERR_FEC_CRC_COUNT   0x0050U

#pragma pack(push, 1)
typedef struct {
    uint8_t  dst_mac[6];
    uint8_t  src_mac[6];
    uint16_t ethertype;        /* 0x88B5 */
    uint16_t magic;            /* 0x5831 ("X1") */
    uint8_t  version;          /* 0x01 */
    uint8_t  msg_type;         /* x10k_pkt_type_t */
    uint8_t  board_id;         /* 0..9 (or 0xFF broadcast) */
    uint8_t  flags;            /* X10K_FLAG_* */
    uint16_t seq_num;          /* Monotonic sequence number */
    uint64_t target_addr;      /* 48-bit HBM3E or CSR physical offset */
    uint16_t payload_len;      /* 0..8960 bytes */
    uint32_t job_id;           /* Kernel dispatch job identifier */
    uint8_t  payload[1024];    /* DMA or command payload */
    uint32_t fcs_crc32;        /* IEEE 802.3 Ethernet FCS CRC-32 */
} x10k_eth_frame_t;
#pragma pack(pop)

typedef struct {
    uint8_t  board_id;
    uint8_t  mac_addr[6];
    bool     pcs_block_lock;
    bool     rs_fec_aligned;
    double   temp_celsius;
    uint64_t csr_eth_node_info;
    uint64_t csr_eth_link_status;
    uint64_t csr_kernel_pc_init;
    uint64_t csr_kernel_arg_base;
    uint64_t csr_kernel_ctrl_status;
    uint64_t csr_dma_rx_ring_base;
    uint64_t csr_dma_tx_ring_base;
    uint64_t csr_perf_cycle_count;
    uint32_t rx_pkt_count;
    uint32_t tx_pkt_count;
    uint32_t fec_corrected_cw;
    uint32_t crc32_err_count;
    uint16_t expected_rx_seq;
    uint8_t  sim_hbm[65536];
    uint8_t  sim_ecc[8192];
} rv10k_eth_node_state_t;

typedef struct {
    uint8_t                host_mac[6];
    uint16_t               tx_seq_Cursor[X10K_NUM_BOARDS];
    rv10k_eth_node_state_t nodes[X10K_NUM_BOARDS];
} rv10k_eth_cluster_ctx_t;

#ifdef __cplusplus
}
#endif

#endif /* RV10K_ETH100G_RUNTIME_H */
