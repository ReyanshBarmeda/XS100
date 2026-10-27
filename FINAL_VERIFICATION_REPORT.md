# XS100 Compute & Accelerator Platform — Master Engineering & Architecture Report

**Official Project Identity**: **XS100** (**XS100 Compute & Accelerator Platform**)  
**Legacy Compatibility Identifiers Preserved**: `X10000`, `RV10K-340G`, `rv10k_*`, `x10000_gpu_cu`  
**Package Deliverable**: `XS100_development_package_v1.zip` (258 clean files: 270 baseline files minus 14 purged fake stand-in logs plus 2 new files `rtl/tb/tb_xs100_compute_mem_integration.sv` and `XS100_CHANGELOG.md`, plus `XS100_MASTER_ENGINEERING_REPORT.md`)

---

## 1. Source Inventory & Real Architecture Summary (Deliverables 2 & 4)

### 1.1 Repository File Inventory
| Category | File Count | Representative Paths | Implementation Reality |
| :--- | :---: | :--- | :--- |
| **SystemVerilog Packages** | 2 | `rtl/include/rv10k_pkg.sv`, `rtl/include/x10000_pkg.sv` | Synthesizable shared constants, opcodes, MESI/CXL enums, and XS100 memory status/timeout definitions. |
| **SystemVerilog Design Modules** | 13 | `rtl/top/`, `rtl/soc/`, `rtl/cluster/`, `rtl/core/`, `rtl/memory/`, `rtl/interconnect/`, `rtl/power/` | Synthesizable behavioral/structural SystemVerilog RTL. Memory arrays (`512 KB` HBM model, `64 KB` L1 cache) and SerDes/HBM PHYs are behavioral models, not vendor hard macros. |
| **SystemVerilog Testbenches** | 17 | `rtl/tb/tb_*.sv` (including new `tb_xs100_compute_mem_integration.sv`) | Self-checking `timescale 1ns/1ps` testbenches with `$fatal`/`$error` assertions. Live RTL simulation is **BLOCKED** in this container due to absent `iverilog`/`verilator`. |
| **C/C++ Software Models & Firmware** | 7 | `firmware/`, `sim_reports/*.cpp`, `sim_reports/*.c` | Genuine host-compiled C11/C++17 behavioral software models and bare-metal RISC-V/x86 source files. Compiled and executed with genuine `gcc`/`g++` 12.2.0 (`PASS`), which **does not** prove RTL simulation. |
| **Python Static Checkers & Generators** | 12 | `sim_reports/*.py`, `pcb_design/generate_10board_kicad.py` | Genuine Python 3.11.2 static source-text verifiers and KiCad S-expression generators. No fake EDA stand-in scripts exist. |
| **KiCad 8.0 Schematics, PCBs & Gerbers** | 132 | `pcb_design/board_01_compute_node/` .. `board_10_compute_node/`, `pcb_design/ethernet_100g_subsystem/` | Programmatically generated 24-layer PCB layouts (`.kicad_pcb`), schematics (`.kicad_sch`), netlists, BOMs, and Gerbers. Live DRC (`kicad-cli`) is **BLOCKED** in this container. |
| **ASIC Constraints & Spec Docs** | 75 | `asic_design/`, `architecture_docs/`, `x10000_verification_results/`, `XS100_*.md` | Synopsys SDC constraints, UPF 3.0 power intent, DEF floorplans, and engineering audit reports. |

### 1.2 Actual Instantiated Hierarchy from Source Code
Tracing from the top module (`rtl/top/rv10k_10board_cluster_top.sv`) downward reveals the exact structural hierarchy:

```
rv10k_10board_cluster_top #(NUM_BOARDS=10, CLUSTERS_PER_BOARD=4, CORES_PER_CLUSTER=250)
 └── gen_boards[0..9]: u_board_soc (rv10k_riscv_1k_node_soc) [10 Boards]
      ├── gen_clusters[0..3]: u_cluster (rv10k_250core_tile_cluster) [4 Clusters/Board = 40 Clusters Total]
      │    └── gen_cores[0..249]: u_core (rv10k_riscv_rvv_core) [250 Cores/Cluster = 1,000 Cores/Board = 10,000 Cores Total]
      │         ├── u_alu_fpu (rv10k_riscv_alu_fpu) [64-bit RV64GC ALU + IEEE-754 FP64 FMA]
      │         ├── u_rvv_tensor (rv10k_rvv_1024b_tensor_unit) [1024-bit SIMD / 64x FP16 Tensor Unit]
      │         └── u_l1_cache (rv10k_l1_mesi_cache) [64 Sets x 1024-bit = 64 KB Direct-Mapped L1 Cache]
      ├── u_eth100g_mac_dma (rv10k_eth100g_mac_pcs_dma) [100GbE IEEE 802.3bj Clause 91/82 PCS + 64B-Aligned DMA + UDP Cmd Parser]
      ├── u_cxl_dir (rv10k_cxl3_hdm_directory) [1,024-Set Directory Tag Array + Local/Remote Address Router]
      ├── u_hbm3e_ctrl (rv10k_hbm3e_36gb_ctrl_ecc) [4,096 x 1,024-bit (512 KB) Behavioral Array + Hamming SEC-DED]
      ├── u_pcie6_phy (rv10k_pcie6_pam4_phy_mac) [16-Lane PAM4 Behavioral Loopback + LTSSM]
      └── u_copper_mesh (rv10k_gb300_copper_mesh_router) [5-Port X/Y Dimension-Ordered Credit Flit Router]
```

*Note on Legacy Modules*: `rtl/core/x10000_gpu_cu.sv` (`module x10000_gpu_cu`) and `rtl/power/rv10k_dvfs_250w_controller.sv` (`module rv10k_dvfs_250w_controller`) are standalone synthesizable modules tested by their respective unit testbenches (`tb_x10000_gpu_cu.sv`, `tb_rv10k_dvfs_250w_controller.sv`), while the SoC hierarchy instantiates `rv10k_riscv_rvv_core`. Both `rv10k_riscv_rvv_core.sv` and `x10000_gpu_cu.sv` have been kept 100% functionally synchronized in XS100.

### 1.3 Claimed vs. Implemented Reality Matrix
| Architectural Aspect | Legacy Marketing Claim | Actual RTL Implementation in Source Code | Classification |
| :--- | :--- | :--- | :--- |
| **Core Count** | 10,000 RV64GC+RVV Cores | `10 x 4 x 250 = 10,000` instances of `rv10k_riscv_rvv_core` parameterized in `generate` loops (`NUM_BOARDS`, `CLUSTERS_PER_BOARD`, `CORES_PER_CLUSTER`). | **Implemented Parameterized RTL** (elaborating all 10,000 cores simultaneously requires ~640 MB of L1 cache arrays alone; scaled configs must be used for FPGA/simulation). |
| **Instruction Fetch** | Full I-Cache + Branch Predictor | Instructions enter the core via external 32-bit `input logic [31:0] imem_rdata` driven against `output logic [63:0] imem_addr` (`pc_q`). In `rv10k_250core_tile_cluster.sv`, `imem_rdata` is driven by a combinational boot ROM (`0x00..0x18`) feeding a 7-instruction test kernel (`ADDI`, `SD`, `LD`, `VLOAD`, `VFMA.VV`, `VSTORE`, `ECALL`). | **Simplified RTL Fetch Model** (no I-cache or MMU TLB). |
| **Memory Capacity** | 36 GB HBM3E per Board (360 GB Total) | `rv10k_hbm3e_36gb_ctrl_ecc.sv` checks a 36 GB logical address limit (`HBM_CAPACITY_BYTES = 64'h0000_0009_0000_0000`), but backs storage with a `4,096 x 1,024-bit` (`512 KB`) behavioral array indexed by `req_addr[18:7]`. | **Behavioral Memory Model** (requires vendor HBM3E controller + PHY IP for physical hardware). |
| **Cache Organization** | 64 KB L1 MESI Coherent Cache | `rv10k_l1_mesi_cache.sv` implements a 64-set, direct-mapped, 1024-bit line (`64 KB`) write-through/write-allocate cache with `MESI_I/S/E/M` state tracking and external snoop invalidation (`SNOOP_INV=2'b01`, `SNOOP_READ=2'b10`), plus XS100 `mem_rsp_err` fault rejection. | **Simplified Single-Hop Directory/Snoop RTL** (no multi-hop writeback buffer or L2 victim cache). |
| **Board-to-Board Interconnect** | 224G SerDes Copper Mesh + 100GbE Optical/QSFP28 | `rv10k_10board_cluster_top.sv` connects 10 boards in a bidirectional 1D ring via 1044-bit flit buses (`mesh_east_*`, `mesh_west_*`) and provides a behavioral 4-lane 64B/66B 100GbE ring (`eth_lane_tx_* -> eth_lane_rx_*`). | **Behavioral Flit/PCS Ring** (no analog SerDes PMA/CDR). |

---

## 2. File-by-File Change Log Summary (Deliverable 3)

A complete file-by-file change log is included in the repository at `XS100_CHANGELOG.md`. In summary:
- **9 SystemVerilog RTL & Package files modified**: `rtl/include/rv10k_pkg.sv`, `rtl/include/x10000_pkg.sv`, `rtl/core/rv10k_l1_mesi_cache.sv`, `rtl/core/rv10k_riscv_rvv_core.sv`, `rtl/core/x10000_gpu_cu.sv`, `rtl/cluster/rv10k_250core_tile_cluster.sv`, `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`, `rtl/soc/rv10k_riscv_1k_node_soc.sv`, and `rtl/top/rv10k_10board_cluster_top.sv`.
- **2 SystemVerilog Testbenches added/updated**: `rtl/tb/tb_xs100_compute_mem_integration.sv` (new 13-suite integration testbench) and `rtl/tb/tb_rv10k_l1_mesi_cache.sv` (expanded with `mem_rsp_err` fault rejection and backpressure tests).
- **5 Build & Verification tools updated**: `Makefile`, `sim_reports/x10000_sv_linter.py`, `sim_reports/x10000_synth_feasibility_audit.py`, `sim_reports/x10000_phase2_3_rtl_verifier.cpp`, and `sim_reports/run_cluster_verification.py`.
- **14 Residual Fake Stand-In Logs Purged**: Removed all legacy `phase3..phase7` fake EDA log files from `sim_reports/logs/` and `x10000_verification_results/logs/`.

---

## 3. Defects Found & Fixes Implemented (Deliverable 4)

### 3.1 Four New Architecture & Integration Defects Discovered and Fixed in XS100
| Defect ID | File(s) & Lines | Root Cause in Baseline RTL | Fix Implemented in XS100 |
| :--- | :--- | :--- | :--- |
| **`DEFECT-XS100-01`** | `rtl/soc/rv10k_riscv_1k_node_soc.sv` (Lines 107–156, 200–215) | **SoC Cluster-vs-DMA Request Collision & Response Aliasing**: (1) `u_eth100g_mac_dma.dma_req_ready_i` was hardcoded to `1'b1`, while `dir_req_addr` gave unconditional priority to `cl_found`. Any 100GbE DMA request arriving in the same cycle as a cluster memory request was silently dropped while the DMA FSM advanced to `DMA_WAIT_RSP` and hung forever. (2) DMA requests used ID `10'h3FF`, whose upper bits `[9:8] == 2'b11` matched Cluster 3 (`c == 3`), causing DMA read completions to inject spurious responses into Cluster 3 while cluster read completions falsely triggered `dma_rsp_valid_i`. | Added `eth_dma_req_ready = !cl_found` to apply genuine backpressure to the 100GbE DMA engine whenever a cluster wins arbitration. Qualified `cl_rsp_valid[c]` and `cl_rsp_err[c]` with `(soc_rsp_id != XS100_DMA_MASTER_ID)` and gated `dma_rsp_valid_i` with `(soc_rsp_id == XS100_DMA_MASTER_ID)`. |
| **`DEFECT-XS100-02`** | `rtl/soc/rv10k_riscv_1k_node_soc.sv` (Lines 185–230) | **Missing Cross-Board Read Completion & Unrouted HBM Faults**: (1) When `rv10k_cxl3_hdm_directory` routed a remote address (`req_addr[39:36] != board_id`) to `mesh_flit_valid`, no response ever returned to the requesting cluster, hanging the core in `CU_WAIT_MEM`. (2) `hbm_addr_err` and `ecc_ded` were exported to SoC top ports (`soc_irq_out`) but never returned with the memory response, causing the L1 cache to allocate corrupted `data_ram` on out-of-bounds or double-bit ECC errors. | Added registered cross-board completion (`mesh_rsp_valid_q`, `mesh_rsp_data_q`, `mesh_rsp_id_q`, `mesh_rsp_err_q`) and unified `soc_rsp_err = hbm_rsp_valid && (hbm_addr_err || ecc_ded)` routed through `cl_rsp_err -> cluster_noc_rsp_err -> core_rsp_err -> mem_rsp_err`. |
| **`DEFECT-XS100-03`** | `rtl/core/rv10k_riscv_rvv_core.sv`, `rtl/core/x10000_gpu_cu.sv`, `rtl/core/rv10k_l1_mesi_cache.sv`, `rtl/cluster/rv10k_250core_tile_cluster.sv` | **Unbounded Core Memory Wait, Cache Error Allocation & Sub-Line Scalar Load Offset Bug**: (1) `CU_WAIT_MEM` had no timeout counter (`mem_wait_cnt_q`) and no fault input (`l1_rsp_err`), so any lost downstream response caused an unrecoverable pipeline hang, which also deadlocked `all_at_barrier = &core_barrier`. (2) `rv10k_l1_mesi_cache` unconditionally wrote `tag_ram` and `data_ram` on `mem_rsp_valid` even on bus fault. (3) Scalar `LD` always loaded `l1_rdata[63:0]` regardless of which 64-bit doubleword (`lsu_addr[6:3]`) within the 1024-bit cache line was addressed. | Added `mem_rsp_err` / `core_rsp_err` ports to `rv10k_l1_mesi_cache` and gated `tag_ram`/`data_ram` writes with `!mem_rsp_err`. Added a 256-cycle watchdog (`XS100_MEM_TIMEOUT_CYCLES`) and `l1_rsp_err` trap transition (`CU_WAIT_MEM -> CU_TRAP`) in both core modules, updated cluster barrier release to `&(core_barrier \| core_done)`, and extracted `l1_rdata[latched_load_word_idx * 64 +: 64]` (`lsu_addr[6:3]`) on scalar `LD`. |
| **`DEFECT-XS100-04`** | `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` (Lines 100–139) | **Premature PCS Block Lock, Unqualified Multi-Bit CDC Bus Capture & Non-Gray Pointer**: (1) `pcs_block_lock_q <= 1'b1` asserted on the very first `2'b01`/`2'b10` sync header without waiting for `pcs_sh_lock_cnt_q`. (2) `core_pc_init_sync_q <= eth_pc_init_q` continuously sampled a 64-bit bus across asynchronous clocks (`eth_clk_390m25` -> `core_clk_2g85`) every cycle rather than qualifying capture on `core_launch_edge`. (3) `cdc_gray_wr_ptr_q` incremented in binary (`+ 4'd1`) rather than Gray code. | Gated `pcs_block_lock_q` on `(pcs_sh_lock_cnt_q >= 4'd1)`, qualified `core_pc_init_sync_q <= eth_pc_init_q` inside `if (core_launch_edge)` when `eth_pc_init_q` is guaranteed stable, and implemented true binary-to-Gray conversion `cdc_gray_wr_ptr_q <= (cdc_bin_next >> 1) ^ cdc_bin_next`. |

### 3.2 Seven Baseline Defects Preserved as Fixed (`DEFECT-01..07`)
All 7 previously remediated defects remain verified and guarded by automated regression assertions in `sim_reports/x10000_sv_linter.py`:
1. **`DEFECT-01`**: `rv10k_250core_tile_cluster.sv` — Unicast `core_rsp_valid[i]` gated by `(cluster_noc_rsp_id == i[7:0])` and `cluster_noc_req_ready` passed through to the granted core.
2. **`DEFECT-02`**: `rv10k_cxl3_hdm_directory.sv` — Separate 64-bit tag array (`dir_tag_ram [0:1023]`) preventing aliasing across the 36 GB address space.
3. **`DEFECT-03`**: `rv10k_hbm3e_36gb_ctrl_ecc.sv` — Real 11-bit Hamming SEC-DED parity calculation (`calc_hamming_64`), single-bit error correction (`corrected_word0`), and 36 GB bounds checking (`addr_err`).
4. **`DEFECT-04`**: `rv10k_riscv_rvv_core.sv` — True IEEE-754 FP16 unpack/pack (`fp16_to_fp32`, `fp32_to_fp16`) for RVV `VFMA.VV` (`funct3 == 3'b000`) alongside INT16 MAC (`funct3 == 3'b001`).
5. **`DEFECT-05`**: `rv10k_gb300_copper_mesh_router.sv` — Registered round-robin arbitration (`rr_Grant_Ptr_q`) and full 5-port credit return wiring (`credit_return_out[4:0]`).
6. **`DEFECT-06`**: `rv10k_eth100g_mac_pcs_dma.sv` — Byte-addressed 64-byte (`+ 64'd64`) DMA burst progression and `DMA_WAIT_RSP` handshake.
7. **`DEFECT-07`**: Build & verification scripts — All fake EDA stand-in scripts and their 14 residual log files removed.

---

## 4. Compute-to-Memory Integration Diagram & Contract (Deliverables 5 & 6)

### 4.1 End-to-End Compute-to-Memory Integration Diagram
```
+---------------------------------------------------------------------------------------------------+
| Core: rv10k_riscv_rvv_core (2.85 GHz)                                                             |
|  [Decode/Execute] --> lsu_req_valid / lsu_we / lsu_addr[63:0] / lsu_wdata[1023:0]                 |
|  [CU_WAIT_MEM]    <-- l1_ready / l1_rdata[1023:0] / l1_rsp_err + 256-Cycle Watchdog (CU_TRAP)     |
|         |                                              ^                                          |
|         v                                              |                                          |
|  +---------------------------------------------------------------------------------------------+  |
|  | L1 Cache: rv10k_l1_mesi_cache (64 Sets x 1024b = 64 KB, Direct-Mapped, Write-Through)       |  |
|  |  - Read Hit (MESI != I): 1-cycle return (core_ready=1, core_rsp_err=0)                      |  |
|  |  - Read Miss / Write: Issues mem_req_valid, waits in ST_WAIT_RSP for mem_rsp_valid          |  |
|  |  - Error Guard: If mem_rsp_err==1, aborts line allocation and asserts core_rsp_err=1        |  |
|  +---------------------------------------------------------------------------------------------+  |
+---------|------------------------------------------------------------------------------^----------+
          | mem_req_valid/ready, addr[63:0], wdata[1023:0], we                           |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| Cluster Interconnect: rv10k_250core_tile_cluster (250:1 Priority Arbiter + Unicast Demux)         |
|  - Attaches 8-bit Core ID: cluster_noc_req_id[7:0] = grant_id                                     |
|  - Passes cluster_noc_req_ready only to winning core (core_req_ready[grant_id])                   |
|  - Unicast Demux: Routes cluster_noc_rsp_valid & cluster_noc_rsp_err to core[cluster_noc_rsp_id]  |
+---------|------------------------------------------------------------------------------^----------+
          | cl_req_valid[0..3], cl_req_id[7:0]                                           |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| SoC Node Arbiter: rv10k_riscv_1k_node_soc                                              |          |
|  - Priority: Clusters [0..3] (ID={c[1:0], cl_req_id[7:0]}) > 100GbE DMA (ID=10'h3FF)   |          |
|  - Backpressure: eth_dma_req_ready = !cl_found (prevents silent DMA request drop)      |          |
|  - Response Demux: ID==10'h3FF -> 100GbE DMA; ID!=10'h3FF -> Cluster[ID[9:8]]          |          |
+---------|------------------------------------------------------------------------------|----------+
          | dir_req_valid, dir_req_id[9:0], dir_req_addr[63:0]                           |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| Coherence Directory: rv10k_cxl3_hdm_directory (1,024 Sets, 64-bit Tag Array)           |          |
|  - Local Address (req_addr[39:36] == board_id): Routes to Local HBM3E Controller       |          |
|  - Remote Address (req_addr[39:36] != board_id): Emits 1044b CXL Flit to Copper Mesh   |          |
|    and completes read via mesh_rsp_valid_q                                             |          |
+---------|------------------------------------------------------------------------------|----------+
          | mem_ctrl_req_valid, mem_ctrl_req_id[9:0]                                     |
          v                                                                              |
+----------------------------------------------------------------------------------------|----------+
| Memory Endpoint: rv10k_hbm3e_36gb_ctrl_ecc                                             |          |
|  - Checks req_addr < 36 GB (0x09_0000_0000); if OOB -> asserts addr_err=1              |          |
|  - Performs Hamming SEC-DED check on lower 64b word (ecc_sec, ecc_ded)                 |          |
|  - Returns hbm_rsp_valid, hbm_rsp_id[9:0], hbm_rsp_data[1023:0], soc_rsp_err           |          |
+---------------------------------------------------------------------------------------------------+
```

### 4.2 Documented Request/Response Interface Contract
| Contract Attribute | Specification across XS100 Hierarchy |
| :--- | :--- |
| **Request Handshake** | `req_valid` / `req_ready`. A request is accepted on the rising clock edge iff `req_valid && req_ready`. At the L1-to-cluster boundary, `core_req_ready[i]` asserts only when core `i` wins arbitration and downstream `cluster_noc_req_ready` is high. At the SoC boundary, `eth_dma_req_ready = !cl_found` stalls DMA when any cluster requests access. |
| **Response Handshake** | `rsp_valid` (non-blocking return). Mastering endpoints (`rv10k_l1_mesi_cache` in `ST_WAIT_RSP` and `rv10k_eth100g_mac_pcs_dma` in `DMA_WAIT_RSP`) have dedicated response buffers and guaranteed readiness to accept responses in a single cycle upon `rsp_valid`. |
| **Address & Data Widths** | **Address**: 64-bit byte address (`[63:0]`). **Data**: 1,024-bit cache line / vector payload (`[1023:0]`, 128 bytes per transfer). |
| **Alignment & Granularity** | L1 refills, vector `VLOAD`/`VSTORE`, and 100GbE DMA transfers operate on 1,024-bit cache lines (`req_addr[18:7]` line index). Scalar 64-bit loads (`LD`) extract the addressed 64-bit doubleword using sub-line offset `lsu_addr[6:3]` (`latched_load_word_idx`). Scalar stores (`SD`) replicate the 64-bit word across the line in this baseline implementation (documented limitation). |
| **Transaction IDs** | **Core-to-L1**: Implicit (1 outstanding request per core). **Cluster-to-SoC**: 8-bit `cluster_noc_req_id[7:0]` (`0..249`). **SoC-to-Directory/HBM**: 10-bit `dir_req_id[9:0]`, where `{2'b00..2'b11, core_id[7:0]}` encodes Cluster `0..3` + Core `0..249` (since `249 = 8'hF9`, cluster IDs in Cluster 3 never exceed `10'h3F9`), and `10'h3FF` (`XS100_DMA_MASTER_ID`) uniquely identifies the 100GbE DMA master. |
| **Outstanding Limits** | **Per Core / L1**: 1 outstanding miss or write-through transaction (`ST_WAIT_RSP`). **Directory / HBM Pipeline**: 2-stage synchronous pipeline carrying `req_id` alongside `req_addr` (`pipe_id_q -> mem_ctrl_req_id -> hbm_rsp_id`), preserving strict in-order response matching without out-of-order hazard windows. |
| **Error & Timeout Semantics** | Downstream faults (`hbm_addr_err` on address `>= 36 GB`, or `ecc_ded` uncorrectable double-bit ECC fault) assert `soc_rsp_err -> cl_rsp_err -> cluster_noc_rsp_err -> mem_rsp_err`. When `mem_rsp_err == 1'b1`, `rv10k_l1_mesi_cache` suppresses `tag_ram`/`data_ram` allocation and asserts `core_rsp_err = 1'b1`, transitioning the core to `CU_TRAP` (`trap = 1'b1`). Furthermore, if `CU_WAIT_MEM` exceeds `XS100_MEM_TIMEOUT_CYCLES` (`256` cycles), `mem_timeout_fault` transitions the core to `CU_TRAP` and releases cluster barriers (`all_at_barrier = &(core_barrier \| core_done)`). |
| **Reset Semantics** | Asynchronous active-low reset (`!rst_n`) clears all state machines (`CU_RESET`, `ST_IDLE`, `DMA_IDLE`), valid registers (`pipe_valid_q`, `rsp_valid`), and MESI states (`MESI_I`), cancelling any in-flight request deterministically. |

---

## 5. Documented Address Map & Coherence Rules (Deliverables 6, 7 & 8)

### 5.1 System Address Map
| Address Bits / Range | Field / Region Name | Decoding Module & Routing Behavior |
| :--- | :--- | :--- |
| `addr[63:40]` (`0x0000_00..`) | Upper Reserved / Extended Address | Carried in full 64-bit tag array (`dir_tag_ram [0:1023]`) in `rv10k_cxl3_hdm_directory.sv` and `tag_ram [0:63]` (`[63:13]`) in `rv10k_l1_mesi_cache.sv`. Must be `0` for valid local 36 GB HBM accesses. |
| `addr[39:36]` (`0x0` .. `0x9`) | **Target Board / Node ID** (`0..9`) | Decoded by `rv10k_cxl3_hdm_directory.sv` (`target_node = req_addr[39:36]`). If `target_node == board_id`, routed to local HBM3E (`mem_ctrl_req_valid`). If `target_node != board_id`, encapsulated into a 1044-bit CXL 3.0 flit (`mesh_flit_valid`) and routed East (`target_node > board_id`) or West (`target_node < board_id`) by `rv10k_gb300_copper_mesh_router.sv`. |
| `addr[35:0]` (`0x00_0000_0000` – `0x08_FFFF_FFFF`) | **Per-Board Local HBM3E Space (36 GB Logical)** | Checked by `rv10k_hbm3e_36gb_ctrl_ecc.sv` against `HBM_CAPACITY_BYTES = 64'h0000_0009_0000_0000` (36 GB). Any access with `req_addr >= 36 GB` asserts `addr_err = 1'b1` and suppresses memory array writes. |
| `addr[18:7]` (4,096 lines) | **Behavioral HBM Backing Store Index (512 KB)** | Within the 36 GB logical space, the behavioral SRAM array `mem_array [0:4095]` is indexed by `req_addr[18:7]` (each entry is 1,024 bits = 128 bytes). Addresses differing only above bit 18 alias in the behavioral array unless backed by external HBM model memory. |
| `addr[16:7]` (1,024 sets) | **CXL Directory Set Index** | Indexes `dir_state_ram [0:1023]` and `dir_tag_ram [0:1023]` in `rv10k_cxl3_hdm_directory.sv`. |
| `addr[12:7]` (64 sets) | **L1 Cache Set Index** | Indexes `tag_ram [0:63]`, `data_ram [0:63]`, and `mesi_state [0:63]` in `rv10k_l1_mesi_cache.sv` (`tag = addr[63:13]`). |
| `addr[6:3]` (16 doublewords) | **Sub-Line 64-bit Doubleword Index** | Used by `rv10k_riscv_rvv_core.sv` (`latched_load_word_idx`) to extract the addressed 64-bit scalar register value from the 1,024-bit cache line on `LD`. |
| `imem_addr` `0x00` – `0x18` | **Cluster Boot Kernel ROM** | Combinational instruction ROM inside `rv10k_250core_tile_cluster.sv` supplying the default verification kernel (`ADDI x1, x0, 64` -> `SD` -> `LD` -> `VLOAD` -> `VFMA.VV` -> `VSTORE` -> `ECALL`). |

### 5.2 Cache Coherence & Memory Ordering Reality
- **L1 Policy**: Direct-mapped, 64 sets x 1,024-bit lines (`64 KB`), **write-through** and **write-allocate on clean miss/hit**. Every store (`core_we`) forwards immediately to `mem_req_valid` while updating the local line to `MESI_M`.
- **Snoop Support**: `rv10k_l1_mesi_cache.sv` processes `snoop_req_valid` in parallel: `SNOOP_INV (2'b01)` invalidates matching tags (`MESI_I`), and `SNOOP_READ (2'b10)` downgrades matching tags to `MESI_S` and drives `snoop_rsp_data`. In `rv10k_250core_tile_cluster.sv`, snoop inputs are currently tied to `0` (`snoop_req_valid(1'b0)`), meaning intra-cluster coherence relies on write-through propagation and explicit `FENCE` (`OPC_MISC_MEM = 7'b0001111`) workgroup barriers rather than automatic hardware broadcast snooping. This is explicitly documented as a single-hop directory + barrier architecture rather than full multi-hop hardware MESI broadcast.

---

## 6. Clock, Reset & CDC Inventory (Deliverable 8)

| Clock / Reset Signal | Nominal Frequency | Driven Modules | Reset & Synchronization Discipline |
| :--- | :--- | :--- | :--- |
| `clk` / `core_clk_2g85` | **2.85 GHz** (`350 ps` period in `asic_design/rv10k_timing_constraints.sdc`) | All compute cores (`rv10k_riscv_rvv_core`), L1 caches, cluster interconnect, CXL directory, HBM3E controller, PCIe controller, copper mesh router, and DMA core interface. | Asynchronous active-low reset (`negedge rst_n`). All intra-SoC datapaths run synchronously on this primary clock domain. |
| `eth_clk` / `eth_clk_390m25` | **390.625 MHz** (`2.56 ns` period, 100GbE PCS/MAC clock) | `rv10k_eth100g_mac_pcs_dma.sv` Rx/Tx PCS, 64B/66B sync header lock, UDP command parser, and Gray-code write pointer (`cdc_bin_wr_ptr_q`, `cdc_gray_wr_ptr_q`). | Asynchronous active-low reset (`negedge rst_n`). Crosses into `core_clk_2g85` via a 2-stage synchronizer (`cdc_launch_sync_q[1:0]`, `cdc_gray_sync1_q`/`cdc_gray_sync2_q`) with `core_pc_init_sync_q` qualified by `core_launch_edge` (`DEFECT-XS100-04` fixed). |
| `clk_100m_mgmt` (Board/SDC) | **100 MHz** (`10.0 ns` period) | Defined in `asic_design/rv10k_timing_constraints.sdc` and `rv10k_dvfs_250w_controller.sv` for management/telemetry. | `set_clock_groups -asynchronous` declared in SDC between `core_clk_2g85` and `clk_100m_mgmt`. |

---

## 7. Board & 100GbE Ethernet Interface Summary (Deliverable 9)

- **100GbE Subsystem (`rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`)**:
  - **PCS Layer**: Implements a 4-lane x 66-bit (`25.78125 Gbps/lane`) simplified IEEE 802.3bj Clause 82/91 framing state machine that locks after valid sync headers (`2'b01` data or `2'b10` control) and drops lock on invalid headers (`2'b00`/`2'b11`). **Limitation**: Does not implement full Reed-Solomon `RS(528,514)` GF(2^10) syndrome decoding or Clause 49 58-bit LFSR descrambling; requires vendor 100G PCS/PMA IP for physical QSFP28 optical/DAC interoperability.
  - **DMA & Control Plane**: Parses incoming frames with signature `0x5256` (`"RV"`) as direct 1,024-bit HBM DMA writes (`DMA_REQ` -> `DMA_WAIT_RSP` with 64-byte address stride and genuine SoC backpressure `eth_dma_req_ready = !cl_found`), and frames with signature `0x434D4400` (`"CMD\0"`) as remote kernel launch triggers (`eth_launch_toggle_q` + `eth_pc_init_q`).
- **Inter-Board Copper Mesh (`rtl/interconnect/rv10k_gb300_copper_mesh_router.sv`)**:
  - 5-port router (North, South, East, West, Local) switching 1,044-bit flits (`[1043:1040]` dest_x, `[1039:1036]` dest_y, `[1035:1024]` flags/ID, `[1023:0]` payload) with registered round-robin arbitration (`rr_Grant_Ptr_q`) and per-port credit counters (`credits_q[0..4]`, initialized to 8).

---

## 8. FPGA Feasibility Assessment & Explicit Limitations (Deliverable 10)

Can XS100 be prototyped on an FPGA? **Yes, but ONLY as a scaled single-board configuration (`NUM_BOARDS=1`, `CLUSTERS_PER_BOARD=1`, `CORES_PER_CLUSTER=4..16`) with BRAM/URAM inference.** The full 10,000-core configuration **cannot** fit on any single FPGA or small multi-FPGA testbed:

| Resource Metric | Full 10-Board (10,000 Cores) | Full 1-Board SoC (1,000 Cores) | Scaled FPGA Target (`1 Board, 1 Cluster, 8 Cores`) | Typical UltraScale+ VU19P / Stratix 10 GX10M Capacity |
| :--- | :---: | :---: | :---: | :---: |
| **L1 Cache SRAM (`64 KB / core`)** | **640 MB** (`5.12 Gbit`) | **64 MB** (`512 Mbit`) | **512 KB** (`4 Mbit`) | ~45–68 MB total on-chip BRAM + URAM |
| **HBM Controller Array (`512 KB / board`)** | **5 MB** (`40 Mbit`) | **512 KB** (`4 Mbit`) | **512 KB** (or mapped to FPGA HBM2e IP) | Fits easily in URAM or hard HBM2e stacks |
| **1,024-bit Datapath Routing** | 10,000 x 1,024-bit buses | 1,000 x 1,024-bit buses (250:1 mux in each cluster) | 8:1 1,024-bit mux (synthesizable without congestion) | >32:1 1,024-bit single-cycle mux causes severe FPGA routing congestion |
| **Achievable Clock Frequency** | 2.85 GHz (ASIC target only) | Unroutable on single FPGA | **150 – 250 MHz** on UltraScale+/Agilex | FPGA fabric Fmax limit for 64-bit FP + 1024b SIMD |

### Required Steps for FPGA Prototyping (Facilitated by XS100 Parameterization)
1. Instantiate `rv10k_10board_cluster_top #(.NUM_BOARDS(1), .CLUSTERS_PER_BOARD(1), .CORES_PER_CLUSTER(8))` (or instantiate `rv10k_riscv_1k_node_soc #(.RVV_CLUSTERS(1), .CORES_PER_CLUSTER(8))`).
2. Replace the behavioral arrays in `rv10k_l1_mesi_cache.sv` (`data_ram`) and `rv10k_hbm3e_36gb_ctrl_ecc.sv` (`mem_array`) with synchronous BRAM/URAM templates or vendor AXI-HBM controller wrappers.
3. Map `rv10k_eth100g_mac_pcs_dma` to the FPGA vendor's hard 100G CMAC (`cmac_usplus`) + GTY/GTYP transceivers.

---

## 9. ASIC-Readiness Gap Analysis (Deliverable 11)

While `asic_design/` contains baseline SDC (`rv10k_timing_constraints.sdc`), UPF 3.0 (`rv10k_power_intent.upf`), and floorplan DEF (`rv10k_floorplan.def`), the following gaps separate XS100 from a tapeout-ready ASIC:
1. **Hard SRAM & Register File Compiler Macros**: `rv10k_l1_mesi_cache.sv` (`data_ram`, `tag_ram`), `rv10k_cxl3_hdm_directory.sv` (`dir_tag_ram`, `dir_state_ram`), and `rv10k_riscv_rvv_core.sv` (`vrf` 32x1024b vector register file) are written as behavioral flip-flop/unpacked arrays. For 3nm/5nm ASIC synthesis, these must be replaced by foundry SRAM compiler instances with BIST/redundancy collars.
2. **Third-Party PHY & Controller IP**: `rv10k_hbm3e_36gb_ctrl_ecc`, `rv10k_pcie6_pam4_phy_mac`, and `rv10k_eth100g_mac_pcs_dma` require licensed silicon-proven JEDEC HBM3E PHY/Controller IP, PCIe 6.0 PAM4 SerDes PMA/PCS IP, and 100GBASE-KR4/SR4 SerDes IP.
3. **Pipeline Staging for 2.85 GHz Timing Closure (`350 ps` period)**: Single-cycle combinational FP64 FMA (`$bitstoreal` behavioral model in `rv10k_riscv_alu_fpu.sv`), 64-lane FP16 unpack/FMA/pack in `rv10k_rvv_1024b_tensor_unit.sv`, and 250-to-1 combinational priority arbitration in `rv10k_250core_tile_cluster.sv` cannot close in `350 ps`. They must be pipelined (4–6 stages for FPU/Tensor, hierarchical 16:1 tree arbitration for the cluster interconnect) and synthesized using signoff IEEE-754 arithmetic IP (DesignWare / HardFloat).
4. **DFT, Scan, JTAG & Clock-Gating Cells**: No IEEE 1149.1/1687 IJTAG tap controller, scan chain stitching, MBIST controllers, or foundry integrated clock-gating (ICG) cells are instantiated.

---

## 10. KiCad Schematic & PCB Engineering Review (Deliverable 12)

### 10.1 Inspected Files
- Generator script: `pcb_design/generate_10board_kicad.py`
- Static verifier: `sim_reports/pcb_eth100g_verifier.py`
- 10 Compute Node Boards: `pcb_design/board_01_compute_node/` .. `board_10_compute_node/` (`.kicad_pcb`, `.kicad_sch`, `.net`, `.csv`, `gerbers/*.gbr`, `gerbers/*.drl`)
- 100GbE Subsystem Board: `pcb_design/ethernet_100g_subsystem/x10000_eth100g_card.kicad_pcb` & `.kicad_sch`

### 10.2 Automated Structural Check vs. Manufacturing Reality
- **Structural Verification (`PASS`)**: `python3 sim_reports/pcb_eth100g_verifier.py` confirms balanced S-expression parentheses across all 11 `.kicad_pcb` and `.kicad_sch` files, presence of 24 copper layers (`F.Cu`, `In1.Cu`..`In22.Cu`, `B.Cu`) with Megtron-8 (`er = 3.3`) stackup metadata, 16 differential high-speed segments (85-Ohm PCIe6 and 100-Ohm 100GbE), 16 thermal vias under `U1`, and 110 Gerber/Excellon files.
- **Critical Manufacturing Limitations (Not Production-Ready Hardware)**:
  1. **Synthetic Minimal Component Representation**: Each compute board `.kicad_pcb` contains only **7 footprints** (`U1` RV10K SoC with only 8 pads `A1..B4`, `J1` PCIe6, `J2` 100GbE QSFP28, `U2` VRM, `C1`, `C2`, `J3`) and **12 nets**. The 100GbE card `.kicad_pcb` contains **6 footprints** (`J_QSFP1`, `U_RTMR1` BCM82398 retimer, `U_OSC1` 390.625 MHz XO, `U_LDO1`, `C_AC1..C_AC4`) with **2 pads per IC**.
  2. **Missing Full BGA Breakout, PDN Planes & Stitching Vias**: A real 1,000-core SoC + 8-stack HBM3E interposer package requires >4,000 BGA balls, multi-phase 1,000A+ core VRMs, continuous polygon copper pours on `In1.Cu..In22.Cu`, and dense ground-return stitching vias adjacent to every 25.78 Gbps / 64 GT/s differential via transition.
  3. **Live `kicad-cli` DRC Blocked**: Because `kicad-cli` is not installed in the container, geometric clearance and unrouted-net DRC must be run externally.

---

## 11. Testbenches Prepared & Modified (Deliverable 13)

All **17 SystemVerilog testbenches** in `rtl/tb/` are syntactically and structurally verified by `sim_reports/x10000_sv_linter.py` and wired into `Makefile` (`make rtl_sim` and `make verilator_lint`):

| Testbench File | Target DUT Module(s) | Status & Verification Coverage |
| :--- | :--- | :--- |
| **`rtl/tb/tb_xs100_compute_mem_integration.sv`** | **Full XS100 Compute-to-Memory Path (`core`, `l1_cache`, `cluster`, `cxl_dir`, `hbm3e_ctrl`, `eth100g_mac_dma`, `soc`)** | **NEW in XS100**: 13 self-checking test suites verifying reset, scalar `ADDI`/`SD`/`LD` + sub-line offset `lsu_addr[6:3]`, 1024b RVV `VLOAD`/`VFMA.VV`/`VSTORE`, L1 miss/refill/hit/snoop, `mem_rsp_err` non-allocation, 256-cycle core watchdog (`CU_TRAP`), cluster 250:1 arbitration + fault-safe barrier, HBM SEC/DED/OOB, CXL directory local/remote routing, 100GbE Gray-code/toggle CDC, SoC DMA-vs-Cluster arbitration (`10'h3FF` separation), and cross-board read completion. |
| **`rtl/tb/tb_rv10k_l1_mesi_cache.sv`** | `rv10k_l1_mesi_cache` | **MODIFIED in XS100**: Added downstream `mem_req_ready` backpressure test, `mem_rsp_err` fault non-allocation test, 1-cycle hit verification, write-through hit verification, and `SNOOP_INV` invalidation test. |
| `rtl/tb/tb_rv10k_riscv_rvv_core.sv` | `rv10k_riscv_rvv_core` | Baseline core scalar/vector unit testbench (compatible with `mem_rsp_err = 1'b0` default port). |
| `rtl/tb/tb_x10000_gpu_cu.sv` | `x10000_gpu_cu` | Legacy compute unit compatibility testbench. |
| `rtl/tb/tb_rv10k_250core_tile_cluster.sv` | `rv10k_250core_tile_cluster` | 4-active-core cluster arbitration, boot ROM execution, and unicast response testbench. |
| `rtl/tb/tb_rv10k_riscv_1k_node_soc.sv` | `rv10k_riscv_1k_node_soc` | Single-board SoC integration testbench. |
| `rtl/tb/tb_rv10k_10board_cluster_top.sv` | `rv10k_10board_cluster_top` | 10-board top-level hierarchy testbench. |
| `rtl/tb/tb_rv10k_hbm3e_36gb_ctrl_ecc.sv` | `rv10k_hbm3e_36gb_ctrl_ecc` | HBM3E read/write, SEC single-bit correction, DED double-bit detection, and `>=36 GB` address error testbench. |
| `rtl/tb/tb_rv10k_cxl3_hdm_directory.sv` | `rv10k_cxl3_hdm_directory` | Local vs. remote node routing and 64-bit tag aliasing testbench. |
| `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv` | `rv10k_eth100g_mac_pcs_dma` | 100GbE PCS lock, `"RV"` DMA write burst, and `"CMD\0"` kernel launch CDC testbench. |
| `rtl/tb/tb_rv10k_gb300_copper_mesh_router.sv` | `rv10k_gb300_copper_mesh_router` | 5-port X/Y flit routing, round-robin arbitration, and credit return testbench. |
| `rtl/tb/tb_rv10k_pcie6_pam4_phy_mac.sv` | `rv10k_pcie6_pam4_phy_mac` | PCIe 6.0 LTSSM state progression and PAM4 loopback testbench. |
| `rtl/tb/tb_rv10k_riscv_alu_fpu.sv` | `rv10k_riscv_alu_fpu` | 64-bit integer ALU and FP64 FMA unit testbench. |
| `rtl/tb/tb_rv10k_rvv_1024b_tensor_unit.sv` | `rv10k_rvv_1024b_tensor_unit` | 64-lane FP16 FMA and INT16 MAC tensor unit testbench. |
| `rtl/tb/tb_rv10k_dvfs_250w_controller.sv` | `rv10k_dvfs_250w_controller` | Power/thermal throttling FSM testbench. |
| `rtl/tb/tb_eth100g_cluster_top.sv` | `rv10k_10board_cluster_top` (100GbE ring) | Multi-board 100GbE packet injection testbench. |
| `rtl/tb/tb_full_10board_system.sv` | `rv10k_10board_cluster_top` | System-level 10-board reset and bring-up testbench. |

---

## 12. Build & Tool-Execution Report (Deliverable 14)

### 12.1 Genuine Tool Availability in Current Environment
| Tool Binary | Path & Version | Binary Authenticity | Role in XS100 Verification |
| :--- | :--- | :--- | :--- |
| `gcc` / `g++` | `/usr/bin/gcc`, `/usr/bin/g++` (`Debian 12.2.0-14+deb12u1`) | Genuine 64-bit ELF binary | Compiles C11/C++17 behavioral reference models and host/firmware syntax checks. |
| `python3` | `/usr/bin/python3` (`Python 3.11.2`) | Genuine 64-bit ELF binary | Executes static SystemVerilog structural linters, synthesis feasibility checks, and KiCad S-expression audits. |
| `make` | `/usr/bin/make` (`GNU Make 4.3`) | Genuine 64-bit ELF binary | Orchestrates build targets (`make verify`, `make rtl_lint`, `make sw_model`). |
| `verilator` | Not installed (`exit 127`) | Absent | **BLOCKED** — Required for cycle-accurate RTL C++ compilation and lint. |
| `iverilog` / `vvp` | Not installed (`exit 127`) | Absent | **BLOCKED** — Required for IEEE 1800-2017 event-driven SystemVerilog simulation. |
| `yosys` | Not installed (`exit 127`) | Absent | **BLOCKED** — Required for RTL gate-level synthesis and cell mapping. |
| `kicad-cli` | Not installed (`exit 127`) | Absent | **BLOCKED** — Required for geometric PCB Design Rule Checking (DRC). |

### 12.2 Executed Commands & Exact Results
| Phase / Target | Exact Command Executed | Exit Code | Actual Result & Scope |
| :--- | :--- | :---: | :--- |
| **Static SV Structural Lint** | `python3 sim_reports/x10000_sv_linter.py` | `0` | **`PASS (Static Source Check)`** — Verified all 32 `.sv` files (30 modules, 20 top targets), balanced module/port/package headers, and presence of `DEFECT-01..07` + `DEFECT-XS100-01..04` fixes. *(Does NOT replace `verilator --lint-only`)*. |
| **Static Synthesis Feasibility** | `python3 sim_reports/x10000_synth_feasibility_audit.py` | `0` | **`PASS (Static Source Check)`** — Audited all 13 design RTL modules (`2,021` LoC, `80` `always_ff`/`always_comb` blocks), flagged behavioral RAMs/FP64 `$bitstoreal`, and reported `yosys` as `BLOCKED`. |
| **Static KiCad & Gerber Audit** | `python3 sim_reports/pcb_eth100g_verifier.py` | `0` | **`PASS (Static File Check)`** — Audited 11 `.kicad_pcb` (24 layers), 11 `.kicad_sch`, and 110 Gerber/drill files (`0` structural errors). *(Does NOT replace `kicad-cli pcb drc`)*. |
| **C++17 RTL Behavioral Verifier** | `g++ -O3 -std=c++17 -Wall -Wextra sim_reports/x10000_phase2_3_rtl_verifier.cpp -o /tmp/xs100_rtl_verifier && /tmp/xs100_rtl_verifier` | `0` | **`PASS (10/10 Software Model Checks)`** — Verified C++ behavioral models of all 7 baseline fixes plus Tests 9 & 10 covering `DEFECT-XS100-01..04`. *(Software model only — does NOT prove SystemVerilog RTL simulation)*. |
| **C++17 Cluster & 100GbE Simulators** | `g++ -O3 -std=c++17 sim_reports/eth100g_full_simulator.cpp ...` & `rv10k_cycle_accurate_sim.cpp` & `verilator_10board_sim.cpp` | `0` | **`PASS (Software Models)`** — All 3 C++ architectural models compiled cleanly with `g++ -Wall -Wextra` and exited `0`. |
| **Firmware & Kernel Syntax Check** | `gcc -std=c11 -Wall -Wextra -fsyntax-only firmware/rv10k_bootrom_scheduler.c` & `g++ -std=c++17 -Wall -Wextra -fsyntax-only firmware/x10000_device_kernels.cpp` | `0` | **`PASS (Syntax Check)`** — Verified C11/C++17 syntax of host/device firmware sources. |
| **Verilator / Icarus / Yosys / KiCad** | `make verilator_lint`, `make rtl_sim`, `make synth_check`, `make pcb_drc` | `0` (Makefile reports `BLOCKED`) | **`BLOCKED`** — Cleanly reports missing EDA binaries without fake PASS claims. |

---

## 13. Unresolved Issues & Next Recommended Engineering Milestone (Deliverable 15)

### 13.1 Unresolved Issues Requiring External EDA Tools or Hardware IP
1. **Unverified Live SystemVerilog Simulation**: All 13 RTL modules and 17 SystemVerilog testbenches (including `tb_xs100_compute_mem_integration.sv`) have passed static structural linting, but have **not** been elaborated or simulated by a genuine IEEE 1800 simulator (`iverilog`/`vvp` or `verilator`) because those binaries are absent from this container.
2. **Sub-Line Scalar Store (`SD`) Strobe Granularity**: While scalar `LD` now extracts the exact 64-bit doubleword (`lsu_addr[6:3]`), scalar `SD` and L1 cache writes still operate on full 1,024-bit lines without a 128-bit byte-enable strobe bus (`wstrb[127:0]`). Adding `wstrb[127:0]` across the core, L1 cache, cluster, directory, and HBM controller is required for partial-line scalar stores without clobbering adjacent doublewords.
3. **Single-Core Cluster Boot ROM vs. Shared Instruction Cache**: `rv10k_250core_tile_cluster.sv` feeds instructions from a small combinational ROM (`0x00..0x18`). Running general-purpose compiled RISC-V binaries requires adding a shared cluster L1 instruction cache (I-Cache) connected to the SoC memory hierarchy.
4. **Behavioral FP64 (`$bitstoreal`) and SRAM Arrays**: `rv10k_riscv_alu_fpu.sv` uses SystemVerilog `$bitstoreal`/`$realtobits` for FP64 FMA (non-synthesizable in standard ASIC/FPGA flows), and memory arrays are behavioral unpacked arrays.

### 13.2 Next Recommended Engineering Milestone (`Milestone XS100-M2`)
Run the newly created end-to-end integration testbench (`rtl/tb/tb_xs100_compute_mem_integration.sv`) and scaled single-board SoC target (`NUM_BOARDS=1, CLUSTERS_PER_BOARD=1, CORES_PER_CLUSTER=4`) on a workstation or CI runner equipped with genuine **Icarus Verilog (`iverilog -g2012`)**, **Verilator (`verilator --cc --exe --build`)**, and **Yosys / Vivado**:
```bash
# 1. Run Verilator strict structural & width lint across all 32 SV files:
verilator --lint-only -Wall -Wno-DECLFILENAME --top-module rv10k_10board_cluster_top \
  rtl/include/rv10k_pkg.sv rtl/include/x10000_pkg.sv \
  rtl/core/*.sv rtl/cluster/*.sv rtl/memory/*.sv rtl/interconnect/*.sv rtl/power/*.sv rtl/soc/*.sv rtl/top/*.sv

# 2. Compile and execute the new 13-suite XS100 compute-to-memory integration testbench:
iverilog -g2012 -o sim_reports/tb_xs100_compute_mem_integration.vvp \
  rtl/include/rv10k_pkg.sv rtl/include/x10000_pkg.sv \
  rtl/core/*.sv rtl/cluster/*.sv rtl/memory/*.sv rtl/interconnect/*.sv rtl/power/*.sv rtl/soc/*.sv rtl/top/*.sv \
  rtl/tb/tb_xs100_compute_mem_integration.sv
vvp sim_reports/tb_xs100_compute_mem_integration.vvp
```
