# XS100 (Formerly X10000 / RV10K-340G) — Known & Remediated Defects Log

## 1. Four New Architecture & Integration Defects Found & Fixed in XS100 (`DEFECT-XS100-01`..`04`)

1. **`DEFECT-XS100-01` — SoC Cluster-vs-DMA Request Collision & `10'h3FF` Response Aliasing (`rtl/soc/rv10k_riscv_1k_node_soc.sv`)**
   - **Problem**: `u_eth100g_mac_dma.dma_req_ready_i` was tied to `1'b1` while `cl_found` had unconditional priority on `dir_req_addr`, causing simultaneous 100GbE DMA requests to be silently dropped while the DMA FSM advanced to `DMA_WAIT_RSP` and hung. Additionally, DMA ID `10'h3FF` had bits `[9:8] == 2'b11`, aliasing with Cluster 3 (`c == 3`) on read completions, while `dma_rsp_valid_i` triggered on every cluster read.
   - **Status**: **FIXED in XS100** (`eth_dma_req_ready = !cl_found`; `soc_rsp_id == XS100_DMA_MASTER_ID` vs. `soc_rsp_id != XS100_DMA_MASTER_ID`).

2. **`DEFECT-XS100-02` — Missing Cross-Board Read Completion & Unrouted HBM Faults (`rtl/soc/rv10k_riscv_1k_node_soc.sv`)**
   - **Problem**: Remote CXL directory reads (`mesh_flit_valid && !mesh_flit_we`) had no response path back to the requesting cluster, and `hbm_addr_err` / `ecc_ded` were not propagated to the requesting L1 cache / core.
   - **Status**: **FIXED in XS100** (`mesh_rsp_valid_q` registered completion path and `soc_rsp_err -> cl_rsp_err -> cluster_noc_rsp_err -> mem_rsp_err`).

3. **`DEFECT-XS100-03` — Core Unbounded Memory Wait, L1 Fault Allocation & Scalar Load Offset Bug (`rv10k_riscv_rvv_core.sv`, `x10000_gpu_cu.sv`, `rv10k_l1_mesi_cache.sv`, `rv10k_250core_tile_cluster.sv`)**
   - **Problem**: Core lacked a watchdog timer in `CU_WAIT_MEM`, L1 cache allocated corrupted lines even on downstream memory faults, cluster barriers deadlocked if a peer core halted/trapped, and scalar `LD` always extracted `l1_rdata[63:0]` ignoring `lsu_addr[6:3]`.
   - **Status**: **FIXED in XS100** (`256`-cycle watchdog `mem_wait_cnt_q`, `!mem_rsp_err` guard on L1 allocation, `all_at_barrier = &(core_barrier | core_done)`, and `latched_load_word_idx = lsu_addr[6:3]`).

4. **`DEFECT-XS100-04` — Premature 100GbE PCS Lock, Unqualified Multi-Bit CDC Capture & Binary Pointer (`rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`)**
   - **Problem**: `pcs_block_lock_q` asserted on the first valid sync header regardless of `pcs_sh_lock_cnt_q`, `core_pc_init_sync_q` sampled a 64-bit bus across asynchronous clocks on every cycle without `core_launch_edge` qualification, and `cdc_gray_wr_ptr_q` incremented in binary.
   - **Status**: **FIXED in XS100** (`pcs_sh_lock_cnt_q >= 4'd1` lock gating, `if (core_launch_edge)` capture qualification, and `(cdc_bin_next >> 1) ^ cdc_bin_next` Gray-code conversion).

---

## 2. Seven Baseline Defects Preserved as Fixed (`DEFECT-01`..`07`)
- **`DEFECT-01`**: Cluster unicast response routing (`cluster_noc_rsp_id == i[7:0]`) and `cluster_noc_req_ready` handshake (`rv10k_250core_tile_cluster.sv`).
- **`DEFECT-02`**: Full 64-bit tag array (`dir_tag_ram [0:1023]`) in `rv10k_cxl3_hdm_directory.sv`.
- **`DEFECT-03`**: Real Hamming(72,64) SEC-DED check/correction and 36 GB range check in `rv10k_hbm3e_36gb_ctrl_ecc.sv`.
- **`DEFECT-04`**: IEEE-754 FP16 unpack/pack (`fp16_to_fp32`, `fp32_to_fp16`) in `rv10k_riscv_rvv_core.sv` and `x10000_gpu_cu.sv`.
- **`DEFECT-05`**: Registered round-robin arbiter (`rr_Grant_Ptr_q`) and 5-port credit return in `rv10k_gb300_copper_mesh_router.sv`.
- **`DEFECT-06`**: 64-byte (`+ 64'd64`) DMA address increment and `DMA_WAIT_RSP` handshake in `rv10k_eth100g_mac_pcs_dma.sv`.
- **`DEFECT-07`**: Removal of all fake EDA stand-in scripts and their 14 residual fake log files.
