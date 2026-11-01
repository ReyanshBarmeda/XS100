# XS100 Compute & Accelerator Platform — Master Engineering & Architecture Report

**Official Project Identity**: **XS100** (**XS100 Compute & Accelerator Platform**)  
**Legacy Compatibility Identifiers Preserved**: `X10000`, `RV10K-340G`, `rv10k_*`, `x10000_gpu_cu`  
**Package Deliverable**: `XS100_development_package_v1.zip` (**263 files total**: 270 baseline files minus 14 purged fake stand-in logs plus 7 new/updated XS100 files)

---

## 1. Reconciled Source Inventory & Real Architecture Summary (Deliverables 2 & 4)

### 1.1 Exact Repository File Inventory (Reconciled to All 263 Files in Archive)

| Directory / Category | Exact File Count | Representative Paths in Archive | Implementation Reality |
| :--- | :---: | :--- | :--- |
| **Root Build, Reports & Metadata (`<root>`)** | **20** | `Makefile`, `README.md`, `README_FABRICATION_AND_BRINGUP.md`, `XS100_MASTER_ENGINEERING_REPORT.md`, `XS100_CHANGELOG.md`, `FINAL_VERIFICATION_REPORT.md`, `testbench_execution_matrix.csv`, `verification_report.json`, 10 legacy `.md` reports, 2 `.html` workbenches | Build orchestration (`Makefile`), testbench execution matrix, and engineering audit documentation. |
| **Active SystemVerilog RTL & TBs (`rtl/`)** | **32** | `rtl/include/` (2 packages), `rtl/core/` (5 modules), `rtl/cluster/` (1 module), `rtl/memory/` (1 module), `rtl/interconnect/` (4 modules), `rtl/soc/` (1 module), `rtl/top/` (1 module), `rtl/tb/` (17 testbenches) | `2` shared packages + `13` synthesizable behavioral/structural RTL design modules + `17` self-checking IEEE 1800-2012 testbenches. Live HDL simulation is **BLOCKED** in this container due to absent `iverilog`/`verilator`. |
| **Simulation Harnesses, Checkers & Logs (`sim_reports/`)** | **31** | `reproduce_baseline_defects.cpp`, `x10000_phase2_3_rtl_verifier.cpp`, `x10000_cycle_accurate_rtl_sim.cpp`, 3 compiled ELF binaries, 4 `.py` scripts (`x10000_sv_linter.py`, `x10000_synth_feasibility_audit.py`, `x10000_pcb_eth100g_audit.py`, `run_cluster_verification.py`), 2 C++-generated `.vcd` files, 2 summary logs, `verification_report.json`, `sim_reports/logs/` (16 logs) | Host-compiled C++17 software reference models (`Actual_RTL_Simulation = false`), Python static source/structural checkers, and genuine execution logs. All 7 fake EDA stand-in logs were purged. |
| **Host Firmware & Runtime Models (`firmware_driver/`)** | **11** | `Makefile`, 5 `.c` files (`rv10k_hardware_self_test.c`, `rv10k_eth100g_runtime_test.c`, `rv10k_cxl3_unified_driver.c`, `rv10k_bmc_cooling_pmbus.c`, `rv10k_aries6_retimer_init.c`), 2 `.h` headers, `rv10k_riscv_bootrom.S`, 2 compiled ELF binaries | Host-compiled C11 behavioral self-tests for 10,000 hart structs and `X10K-ETH` (`0x88B5`) wire protocol framing/CRC-32/ECC. |
| **KiCad PCB Layouts & Fab Data (`pcb_cad/`)** | **32** | `pcb_cad/boards/pcb_node_01..10.kicad_pcb` (10), `pcb_node_01_eth100g_ref.kicad_pcb` (1), `gb300_10slot_copper_backplane.kicad_pcb` (1), `rv10k_riscv_node.{kicad_pcb,kicad_pro,kicad_sch,kicad_dru}` (4), `fp-lib-table`, `sym-lib-table`, `fab_outputs/*.csv` (4), `node_configs/*.json` (10) | S-expression board layouts, 16-layer stackup/BOM/CPL/pinout CSVs, and per-node strap JSONs. Live `kicad-cli` DRC is **BLOCKED** in this container. |
| **ASIC Floorplan & Timing (`asic_constraints_and_sim/`)** | **2** | `cowos_s_interposer_floorplan.def`, `rv10k_riscv_n3e_timing.sdc` | Template CoWoS-S floorplan DEF and Synopsys SDC clock constraint template (`2.4 GHz` core, `2.3 GHz` HBM, `1.0 GHz` CXL). |
| **Thermal & Mechanical Models (`thermal_mechanical/`)** | **3** | `gb300_10board_manifold_hydraulics.csv`, `gb300_c11000_skived_copper_coldplate.scad`, `thermal_cfd_simulation_results.json` | Analytical coldplate OpenSCAD geometry and manifold hydraulic/thermal tables. |
| **Archived Docs & Workbenches (`docs_and_workbenches/`)** | **7** | 5 `.md` reports + 2 `.html` interactive engineering workbenches | Preserved reference documentation and HTML visualizers. |
| **Verification Results Archive (`x10000_verification_results/`)** | **49** | 6 `.md` reports, 6 `.txt` summaries, `run_all_verification_checks.sh`, `testbench_execution_matrix.csv`, `verification_report.json`, `logs/` (34 genuine logs including 17 per-TB `iverilog` attempt logs) | Structured verification audit outputs and per-target logs. All 7 fake EDA stand-in logs were purged. |
| **Preserved Legacy Baselines (`legacy_unrepaired_baseline/`)** | **76** | Commit #1 unrepaired baseline (`rtl/`, `pcb_cad/`, `firmware_driver/`, `asic_constraints_and_sim/`, `thermal_mechanical/`) + `phase3_pre_fix_snapshot/` | Untouched historical snapshots retained for differential defect reproduction (`reproduce_baseline_defects`). |
| **TOTAL ARCHIVE FILES** | **263** | `20 + 32 + 31 + 11 + 32 + 2 + 3 + 7 + 49 + 76 = 263` files | **100% reconciled with `XS100_development_package_v1.zip`** |

### 1.2 Actual Instantiated Hierarchy from Source Code
Tracing from `rtl/top/rv10k_10board_cluster_top.sv` downward reveals the exact structural hierarchy:

```
rv10k_10board_cluster_top #(NUM_BOARDS=10, CLUSTERS_PER_BOARD=4, CORES_PER_CLUSTER=250)
 ├── Any-to-Any Coherent Backplane Request & Response Crossbar (fab_req_*, fab_rx_req_*, fab_tx_rsp_*, fab_rx_rsp_*)
 └── gen_riscv_node_pcb[0..9]: u_node_pcb (rv10k_riscv_1k_node_soc) [10 Boards]
      ├── gen_250core_cluster[0..3]: u_tile_cluster (rv10k_250core_tile_cluster) [4 Clusters/Board = 40 Clusters Total]
      │    └── gen_rv64gcv_core[0..249]: u_core (rv10k_riscv_rvv_core) [250 Cores/Cluster = 1,000 Cores/Board = 10,000 Cores Total]
      │         ├── u_alu_fpu (rv10k_riscv_alu_fpu) [64-bit RV64IM ALU + MUL/DIV/REM]
      │         ├── u_tensor_unit (rv10k_rvv_1024b_tensor_unit) [32-Lane x 32-bit (1,024-bit) SIMT Vector & BF16/INT16 MAC Unit]
      │         └── u_l1_cache (rv10k_l1_mesi_cache) [64 Sets x 1,024-bit = 64 KB Direct-Mapped Write-Through L1 Cache]
      ├── u_eth100g_mac_dma (rv10k_eth100g_mac_pcs_dma) [X10K-ETH (0x88B5) 256b MAC/PCS/FEC + Sequence-Locked CDC DMA Engine]
      ├── u_hdm_directory (rv10k_cxl3_hdm_directory) [10-Slice x 34 GB (340 GB) Range Decoder + Global OOB Trap]
      ├── u_hbm3e_ctrl (rv10k_hbm3e_36gb_ctrl_ecc) [4,096 x 1,024-bit (512 KB) Behavioral Backing Array + Inline XOR SEC-DED]
      ├── u_pcie6_cxl_mac (rv10k_pcie6_pam4_phy_mac) [16-Lane Behavioral LTSSM + CRC-16 LCRC Loopback]
      └── u_copper_mesh_router (rv10k_gb300_copper_mesh_router) [10-Port One-Hot Backplane Flit Router]
```

*Note on Standalone Alias Module*: `rtl/core/x10000_gpu_cu.sv` (`module x10000_gpu_cu`) is a standalone compatibility module synchronized 1-for-1 with `rtl/core/rv10k_riscv_rvv_core.sv` and checked as an explicit top-level lint target (`x10000_gpu_cu`).

---

## 2. Defects Audited & Fixes Implemented in XS100 (Deliverables 3 & 4)

### 2.1 Four Core XS100 Architecture & Integration Defects + Follow-Up Hardening

| Defect ID | Target Module(s) | Root Cause Found in Source Audit | Exact RTL Fix Implemented in XS100 |
| :--- | :--- | :--- | :--- |
| **`DEFECT-XS100-01`** | `rtl/soc/rv10k_riscv_1k_node_soc.sv`, `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` | **Cluster-vs-DMA Collision, Response Aliasing & Multi-Clock DMA Pulse Duplication**: (1) `u_eth100g_mac_dma.dma_req_ready_i` was hardcoded to `1'b1` while `cl_found` had unconditional priority, dropping simultaneous DMA requests. (2) DMA ID `10'h3FF` had upper bits `[9:8] == 2'b11`, aliasing with Cluster 3 (`c == 3`). (3) When `clk_core_2g85` ran faster than `clk_eth_390m625`, `dma_req_valid_o` stayed high across multiple core clock edges and 1-cycle `dma_rsp_valid_i` pulses in `clk_core_2g85` were narrower than `clk_eth_390m625`. | (1) Implemented mutually exclusive, fair alternating-priority arbitration (`dma_wins` vs. `cl_wins` with `dma_prio_q` and `soc_req_pipe_ready`). (2) Demuxed `soc_rsp_id == XS100_DMA_MASTER_ID` (`10'h3FF`) vs. `soc_rsp_id != XS100_DMA_MASTER_ID`. (3) Added sequence-locked cross-domain DMA handshake (`eth_dma_req_seq_q`, `core_dma_ack_seq_q`, `core_dma_rsp_seq_q`) in `rv10k_eth100g_mac_pcs_dma.sv` so each DMA transaction issues at most 1 core-clock request and latches narrow core-clock responses. |
| **`DEFECT-XS100-02`** | `rtl/soc/rv10k_riscv_1k_node_soc.sv`, `rtl/top/rv10k_10board_cluster_top.sv`, `rtl/interconnect/rv10k_cxl3_hdm_directory.sv` | **Cross-Board Remote Read Data/ID Integrity & Concurrent Local/Remote Collisions**: (1) Baseline had no return path for remote reads; initial `v1` workaround returned `{16{24'd0, copper_flit_out}}` (replicated address bits) instead of accessing the remote board's HBM3E memory, and dropped `mesh_rsp_valid_q` if `hbm_rsp_valid` asserted in the same cycle. (2) Global OOB addresses (`>= 340 GB`) decoded to `target_node = 9` instead of flagging `addr_error`. | (1) Wired the full any-to-any coherent request & response crossbar in `rv10k_10board_cluster_top.sv` and `rv10k_riscv_1k_node_soc.sv` so remote writes and reads execute on the target board's actual `u_hbm3e_ctrl` (`mem_array`) and return the target board's actual 1,024-bit `hbm_rsp_rdata`, error status, and matching 10-bit `req_id`. (2) Added a 4-entry Remote Response FIFO (`rem_rsp_fifo`) and request/response skid buffers so concurrent local and remote transactions never collide or drop. (3) Routed `req_global_addr >= 340 GB` (`GLOBAL_MAX_BYTES`) to local OOB offset `36'h8_8000_0000` in `rv10k_cxl3_hdm_directory.sv` and added `unroutable_rsp_q` in `rv10k_10board_cluster_top.sv` for `dest_node >= NUM_BOARDS`. |
| **`DEFECT-XS100-03`** | `rtl/core/rv10k_l1_mesi_cache.sv`, `rtl/core/rv10k_riscv_rvv_core.sv`, `rtl/core/x10000_gpu_cu.sv`, `rtl/cluster/rv10k_250core_tile_cluster.sv` | **L1 Error/Watchdog Wedging & Sub-Line Scalar Load Offset Bug**: (1) In `rv10k_l1_mesi_cache.sv`, `if (mem_rsp_err)` was nested inside `if (mem_rsp_valid)`, while `cl_rsp_valid` was suppressed on error (`!soc_rsp_err`), causing the L1 cache to ignore `mem_rsp_err` when `mem_rsp_valid == 0`! (2) When the core's 256-cycle watchdog expired in `CU_WAIT_MEM`, `u_l1_cache` had no abort input and stayed wedged in `ST_MEM_REQ`/`ST_WAIT_RSP`. (3) Scalar `LD` always extracted `l1_rdata[63:0]` ignoring `lsu_addr[6:3]`. | (1) Decoupled `if (mem_rsp_err)` from `if (mem_rsp_valid)` in `ST_WAIT_RSP` so any downstream error immediately aborts allocation (`mesi_ram[miss_set_q] <= 2'b00`), asserts `core_rsp_err <= 1'b1`, and returns to `ST_IDLE`. (2) Added `core_req_abort` to `rv10k_l1_mesi_cache.sv` driven by `mem_timeout_fault` (`256` cycles) so both the core and L1 cache recover cleanly to `ST_IDLE` without a chip reset. (3) Extracted `l1_rdata[latched_load_word_idx * 64 +: 64]` (`lsu_addr[6:3]`) on scalar `LD`. |
| **`DEFECT-XS100-04`** | `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` | **Premature PCS Lock, Unqualified Multi-Bit CDC Capture & Binary Pointer**: (1) `pcs_block_lock_q` asserted on the first cycle before `pcs_sh_lock_cnt_q >= 1`. (2) `core_pc_init_sync_q` sampled a 64-bit bus across asynchronous clocks every cycle and wasn't wired to `kernel_pc_init_o`. (3) `cdc_gray_wr_ptr_q` incremented in binary. | Gated `pcs_block_lock_q` on `pcs_sh_lock_cnt_q >= 4'd1`, qualified `core_pc_init_sync_q` capture on `if (core_launch_edge)` and wired it to `kernel_pc_init_o`, and implemented true binary-to-Gray conversion `(cdc_bin_next >> 1) ^ cdc_bin_next`. |
| **`DEFECT-XS100-05`** | `Makefile`, `rtl/tb/tb_xs100_compute_mem_integration.sv` | **Makefile `iverilog-sim` `.sv` Invocations & Testbench Glue Duplication**: (1) 9 of the 17 commands in `Makefile`'s `iverilog-sim` target passed `sim_reports/tb_*.sv` instead of `sim_reports/tb_*.vvp` to `vvp`, and `tb_xs100_compute_mem_integration` omitted the SoC/top files. (2) `tb_xs100_compute_mem_integration.sv` duplicated SoC arbitration glue in testbench wires instead of instantiating `rv10k_10board_cluster_top`. | (1) Fixed all 17 `iverilog-sim` commands in `Makefile` to pass `sim_reports/<tb>.vvp` to `vvp` with complete topological dependencies (`$(SV_TOP_10BOARD_SRCS)` for `tb_xs100_compute_mem_integration`), enforced by `x10000_sv_linter.py`. (2) Rewrote `tb_xs100_compute_mem_integration.sv` to instantiate `rv10k_10board_cluster_top` directly and exercise all 13 suites on the real DUT hierarchy. |

---

## 3. Compute-to-Memory Integration Diagram & Contract (Deliverables 5, 6, 7 & 8)

### 3.1 End-to-End Compute-to-Memory Integration Diagram
```
+---------------------------------------------------------------------------------------------------+
| Core: rv10k_riscv_rvv_core (core_clk_2g85)                                                        |
|  [CU_EXECUTE]  --> lsu_addr[39:0], is_load/is_store, latched_load_word_idx = lsu_addr[6:3]        |
|  [CU_WAIT_MEM] <-- l1_rvalid, l1_store_done, l1_rsp_err, 256-Cycle Watchdog -> core_req_abort     |
|         |                                              ^                                          |
|         v                                              |                                          |
|  +---------------------------------------------------------------------------------------------+  |
|  | L1 Cache: rv10k_l1_mesi_cache (64 Sets x 1024b = 64 KB, Direct-Mapped, Write-Through)       |  |
|  |  - Read Hit (MESI != I): 1-cycle return (core_rsp_valid=1)                                  |  |
|  |  - Read Miss / Write: ST_MEM_REQ (waits for mem_req_ready) -> ST_WAIT_RSP                   |  |
|  |  - Fault / Timeout Guard: If mem_rsp_err=1 or core_req_abort=1 -> no RAM write, ST_IDLE     |  |
|  +---------------------------------------------------------------------------------------------+  |
+---------|------------------------------------------------------------------------------^----------+
          | mem_req_valid/ready, addr[39:0], wdata[1023:0], we                           |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| Cluster Interconnect: rv10k_250core_tile_cluster (Work-Conserving Round-Robin Arbiter) |          |
|  - Attaches 8-bit Core ID: cluster_noc_req_id[7:0] = grant_idx (0..249)                |          |
|  - Unicast Demux: Routes cluster_noc_rsp_valid & cluster_noc_rsp_err to core[rsp_id]   |          |
+---------|------------------------------------------------------------------------------^----------+
          | cl_req_valid[0..3], cl_req_id[7:0]                                           |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| SoC Node Arbiter & Response FIFO: rv10k_riscv_1k_node_soc                              |          |
|  - Fair Arbiter: Clusters (ID={cl_grant[1:0], core_id[7:0]}) <-> 100GbE DMA (ID=10'h3FF)|         |
|  - Response Mux: Local HBM3E Response + 4-Entry Remote Response FIFO (rem_rsp_fifo)    |          |
+---------|------------------------------------------------------------------------------|----------+
          | dir_req_valid, dir_req_id[9:0], dir_req_addr[39:0]                           |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| Coherence Directory: rv10k_cxl3_hdm_directory (10 x 34 GB = 340 GB Global Map)         |          |
|  - Global OOB (addr >= 340 GB): Routes to local offset 36'h8_8000_0000 -> addr_error   |          |
|  - Local Slice (target_node == board_slot_id): Routes to Local u_hbm3e_ctrl            |          |
|  - Remote Slice (target_node != board_slot_id): Routes via u_copper_mesh_router        |          |
|    & Top-Level Backplane Crossbar to Target Board's u_hbm3e_ctrl -> Returns Actual     |          |
|    Remote 1024b Data, Error Status & Matching 10-bit req_id via fabric_tx_rsp_*        |          |
+---------------------------------------------------------------------------------------------------+
```

### 3.2 System Address Map & Clock/Reset/CDC Summary
- **Global Unified Memory Map (`340 GB` across 10 Boards)**:
  - Each board `n` (`0..9`) owns a `34 GB` usable slice (`SLICE_BYTES = 40'h08_8000_0000`):
    - **Board 0**: `0x00_0000_0000` – `0x08_7FFF_FFFF`
    - **Board 1**: `0x08_8000_0000` – `0x10_FFFF_FFFF`
    - ...
    - **Board 9**: `0x4C_8000_0000` – `0x54_FFFF_FFFF`
  - Addresses `>= 0x55_0000_0000` (`>= 340 GB`) are trapped as out-of-bounds (`exception_flag = 1` in core; `global_oob -> addr_error = 1` in directory/HBM).
  - Within each board's `rv10k_hbm3e_36gb_ctrl_ecc`, `req_offset_addr[18:7]` indexes the `4,096 x 1,024-bit` (`512 KB`) behavioral backing array (`mem_array[0:4095]`), `addr[12:7]` indexes the 64-set L1 cache (`64 KB`), and `addr[6:3]` selects the 64-bit scalar doubleword (`0..15`) on `LD`.
- **Clock/Reset/CDC Domains**:
  - `clk_core_2g85` / `master_refclk_100m_p`: Drives all compute cores, L1 caches, cluster arbiters, CXL directory, HBM3E controller, PCIe6 MAC, and copper mesh router with asynchronous active-low reset (`negedge rst_n` / `negedge perst_n`).
  - `clk_eth_390m625`: Drives the 100GbE MAC/PCS/FEC and packet parser in `rv10k_eth100g_mac_pcs_dma.sv`, crossing into `clk_core_2g85` via 2-FF toggle synchronizers (`core_launch_sync_q`, `eth_done_sync_q`), true Gray-coded pointers (`cdc_gray_wr_ptr_q`), and sequence-locked DMA handshakes (`eth_dma_req_seq_q` / `core_dma_ack_seq_q` / `core_dma_rsp_seq_q`).

---

## 4. All 17 SystemVerilog Testbenches & Exact `Makefile` Commands (Deliverables 13 & 14)

Every testbench in `rtl/tb/` is wired into `Makefile` (`make iverilog-sim`) with verified `-o sim_reports/<tb>.vvp && vvp sim_reports/<tb>.vvp` invocations and closed topological dependencies:

| # | Testbench File (`rtl/tb/`) | Top Module (`-s`) | Target DUT Module(s) | Exact `Makefile` Dependency Set |
| :-: | :--- | :--- | :--- | :--- |
| 1 | `tb_xs100_compute_mem_integration.sv` | `tb_xs100_compute_mem_integration` | `rv10k_10board_cluster_top` (2 Boards x 2 Clusters x 2 Cores) | `$(SV_TOP_10BOARD_SRCS)` (13 design files + TB = 14 files) |
| 2 | `tb_x10000_phase2_core.sv` | `tb_x10000_phase2_core` | `rv10k_riscv_rvv_core` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CORE_SRCS) $(SV_MEM_SRCS)` (6 design files + TB = 7 files) |
| 3 | `tb_x10000_single_cu.sv` | `tb_x10000_single_cu` | `rv10k_riscv_rvv_core` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CORE_SRCS) $(SV_MEM_SRCS)` (7 files) |
| 4 | `tb_x10000_single_cu_corrected.sv` | `tb_x10000_single_cu_corrected` | `rv10k_riscv_rvv_core` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CORE_SRCS) $(SV_MEM_SRCS)` (7 files) |
| 5 | `tb_x10000_phase3_cluster_2_4.sv` | `tb_x10000_phase3_cluster_2_4` | `rv10k_250core_tile_cluster` + `rv10k_cxl3_hdm_directory` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CLUSTER_SRCS) rtl/interconnect/rv10k_cxl3_hdm_directory.sv $(SV_MEM_SRCS)` (9 files) |
| 6 | `tb_x10000_phase3_cluster_2_4_corrected.sv` | `tb_x10000_phase3_cluster_2_4_corrected` | `rv10k_250core_tile_cluster` + `rv10k_cxl3_hdm_directory` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CLUSTER_SRCS) rtl/interconnect/rv10k_cxl3_hdm_directory.sv $(SV_MEM_SRCS)` (9 files) |
| 7 | `tb_x10000_multi_cu_cluster.sv` | `tb_x10000_multi_cu_cluster` | `rv10k_250core_tile_cluster` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CLUSTER_SRCS) $(SV_MEM_SRCS)` (8 files) |
| 8 | `tb_x10000_multi_cu_cluster_corrected.sv` | `tb_x10000_multi_cu_cluster_corrected` | `rv10k_250core_tile_cluster` + `rv10k_hbm3e_36gb_ctrl_ecc` | `$(SV_CLUSTER_SRCS) $(SV_MEM_SRCS)` (8 files) |
| 9 | `tb_rv10k_10board_cluster.sv` | `tb_rv10k_10board_cluster` | `rv10k_10board_cluster_top` (10 Boards) | `$(SV_TOP_10BOARD_SRCS)` (14 files) |
| 10 | `tb_rv10k_eth100g_mac_pcs_dma.sv` | `tb_rv10k_eth100g_mac_pcs_dma` | `rv10k_eth100g_mac_pcs_dma` | `$(SV_ETH100G_SRCS)` (3 files) |
| 11 | `tb_rv10k_eth100g_mac_pcs_dma_corrected.sv` | `tb_rv10k_eth100g_mac_pcs_dma_corrected` | `rv10k_eth100g_mac_pcs_dma` | `$(SV_ETH100G_SRCS)` (3 files) |
| 12 | `tb_rv10k_riscv_alu_fpu.sv` | `tb_rv10k_riscv_alu_fpu` | `rv10k_riscv_alu_fpu` | `rtl/core/rv10k_riscv_alu_fpu.sv` (2 files) |
| 13 | `tb_rv10k_rvv_1024b_tensor_unit.sv` | `tb_rv10k_rvv_1024b_tensor_unit` | `rv10k_rvv_1024b_tensor_unit` | `rtl/core/rv10k_rvv_1024b_tensor_unit.sv` (2 files) |
| 14 | `tb_rv10k_l1_mesi_cache.sv` | `tb_rv10k_l1_mesi_cache` | `rv10k_l1_mesi_cache` | `rtl/core/rv10k_l1_mesi_cache.sv` (2 files) |
| 15 | `tb_rv10k_hbm3e_36gb_ctrl_ecc.sv` | `tb_rv10k_hbm3e_36gb_ctrl_ecc` | `rv10k_hbm3e_36gb_ctrl_ecc` | `rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv` (2 files) |
| 16 | `tb_rv10k_cxl3_hdm_directory.sv` | `tb_rv10k_cxl3_hdm_directory` | `rv10k_cxl3_hdm_directory` | `rtl/interconnect/rv10k_cxl3_hdm_directory.sv` (2 files) |
| 17 | `tb_rv10k_gb300_copper_mesh_router.sv` | `tb_rv10k_gb300_copper_mesh_router` | `rv10k_gb300_copper_mesh_router` | `rtl/interconnect/rv10k_gb300_copper_mesh_router.sv` (2 files) |

---

## 5. Resolution of the 5 Follow-Up Engineering Issues & Current Sandbox Verification Status (Deliverables 10, 11, 12 & 15)

1. **Sub-Line Scalar Store (`SD`) Write-Strobe Granularity (`RESOLVED` in RTL)**:
   - Implemented a 16-doubleword write-enable mask (`wstrb[15:0]`, 1 bit per 64-bit doubleword across the 1,024-bit line) end-to-end across `rv10k_riscv_rvv_core.sv`, `x10000_gpu_cu.sv`, `rv10k_l1_mesi_cache.sv`, `rv10k_250core_tile_cluster.sv`, `rv10k_riscv_1k_node_soc.sv`, `rv10k_cxl3_hdm_directory.sv`, `rv10k_gb300_copper_mesh_router.sv`, `rv10k_hbm3e_36gb_ctrl_ecc.sv`, and `rv10k_10board_cluster_top.sv`. Scalar `SD` (`funct3 == 3'b011`) drives `16'h0001 << lsu_addr[6:3]` so only the addressed 64-bit doubleword is modified in L1 and HBM3E (and inline SEC-DED ECC is recomputed across the merged 1,024-bit line).
2. **Configurable Multi-Stage Pipelined MULDIV & Portable SRAM Macro Attributes (`RESOLVED` in RTL)**:
   - `rv10k_riscv_alu_fpu.sv` now includes `parameter int MULDIV_LATENCY = 1` (supporting multi-cycle pipelined `MULDIV_LATENCY = 4` for 2.4/2.85 GHz ASIC timing closure alongside 1-cycle unit testbench compatibility) and operand isolation (`md_a`, `md_b`) when `!is_muldiv`. `rv10k_l1_mesi_cache.sv` and `rv10k_hbm3e_36gb_ctrl_ecc.sv` include `USE_HARD_MACRO_STUB` parameters and `ram_style` / `syn_ramstyle` synthesis attributes.
3. **100GbE Frame Header, Opcode Range (`0x01..0x0B`) & CRC-32 Validation (`RESOLVED` in RTL)**:
   - `rv10k_eth100g_mac_pcs_dma.sv` validates destination MAC, EtherType (`0x88B5`), magic (`0x5831`), protocol version (`0x01`), valid message opcode range (`0x01..0x0B`), non-zero byte keep mask, and IEEE 802.3 CRC-32 signature (`calc_frame_crc32`), incrementing `csr_crc_err_count` on any malformed frame.
4. **Reference 100GbE KiCad PCB Routing, Stitching Vias, Power Zones & Sandbox Geometric DRC (`RESOLVED` in PCB & Audit Script)**:
   - `pcb_cad/boards/pcb_node_01_eth100g_ref.kicad_pcb` now contains all `64` routed 100-Ohm differential trace segments (`0.088 mm` width on `L3_SIG1`/`L14_SIG4`), `32` ground-return stitching vias (`0.45 mm` pad / `0.20 mm` drill), and `4` continuous power/ground copper planes (`GND`, `VDD_CORE_0V75`, `VDDQ_HBM_1V1`, `VDD_ETH_3V3`), verified by the geometric DRC rules in `sim_reports/x10000_pcb_eth100g_audit.py` while keeping `pcb_node_01..10.kicad_pcb` untouched.
5. **Sandbox Verification vs. External EDA Tool Status (`HONESTLY SEPARATED`)**:
   - All 3 Python static/geometric auditors (`x10000_sv_linter.py`, `x10000_synth_feasibility_audit.py`, `x10000_pcb_eth100g_audit.py`) and all 5 C++17/C11 behavioral verifiers (`x10000_phase2_3_rtl_verifier`, `x10000_cycle_accurate_rtl_sim`, `reproduce_baseline_defects`, `rv10k_self_test_bin`, `rv10k_eth100g_runtime_test`) compile and pass (`exit code 0`) inside this sandbox. External EDA binaries (`iverilog`, `vvp`, `verilator`, `yosys`, `kicad-cli`) are not installed in this container (`exit code 127`) and remain honestly marked as `BLOCKED` until run on an external EDA workstation via `make verilator-lint && make iverilog-sim`.
