# XS100 Compute & Accelerator Platform

**Official Project Name:** `XS100` (`XS100 Compute & Accelerator Platform`)  
**Previous Project Identifiers:** `X10000` / `RV10K-340G` (retained in legacy file paths, package/module identifiers, and historical baseline snapshots to preserve build and testbench compatibility).

## 1. Project Overview & Platform-Neutral Strategy

**XS100** is a modular, hardware-platform-neutral compute and accelerator architecture designed around a 64-bit RISC-V scalar control pipeline (`RV64IM` subset) tightly coupled to a 32-lane (`1,024-bit`) SIMT vector/tensor execution engine, a `64 KB` direct-mapped L1 data/vector cache with hardware snoop invalidation, a parameterized multi-core tile cluster, a 10-slice global address directory, a behavioral HBM3E memory controller with inline SEC-DED parity, and a packetized `100 GbE` (`X10K-ETH`, `EtherType 0x88B5`) DMA and kernel-dispatch controller.

The XS100 engineering strategy separates portable, synthesizable SystemVerilog RTL from target-specific physical IP:
1. **Incremental RTL & Compute-to-Memory Integration**: Deterministic request/response handshakes, explicit transaction IDs (`0..999` for compute cores, `10'h3FF` for Ethernet DMA), downstream fault propagation (`mem_rsp_err`), and a bounded `256`-cycle memory watchdog (`XS100_MEM_TIMEOUT_CYCLES`) prevent core deadlocks.
2. **Scalable Hierarchy for FPGA Prototyping**: Top-level parameters (`NUM_BOARDS`, `CLUSTERS_PER_BOARD`, `CORES_PER_CLUSTER`, `ACTIVE_CORES`) scale cleanly from a single-core or 2-core FPGA prototype up to the full 10-board architectural topology (`10 boards x 4 clusters x 250 cores = 10,000 cores` nominal).
3. **Future Custom ASIC Path**: Preserves floorplanning (`cowos_s_interposer_floorplan.def`), timing constraint templates (`rv10k_riscv_n3e_timing.sdc`), and 16-layer PCB design artifacts (`pcb_cad/`) while documenting all required third-party physical IP blocks (HBM3E DFI/PHY, 100G SerDes PMA/RS-FEC, and SRAM compilers).

## 2. Old-to-New Naming Transition (`X10000 / RV10K-340G` -> `XS100`)

| Scope | Naming Policy Applied | Rationale |
| :--- | :--- | :--- |
| **User-Facing Documentation & Reports** | Updated to **XS100 (`XS100 Compute & Accelerator Platform`)** | Establishes accurate, platform-neutral project identity without implying unverified core counts or silicon process claims. |
| **New Integration Artifacts** | Named `rtl/tb/tb_xs100_compute_mem_integration.sv`, `XS100_MASTER_ENGINEERING_REPORT.md`, `XS100_CHANGELOG.md`, `XS100_development_package_v1.zip` | Clearly identifies new XS100 engineering deliverables. |
| **Existing RTL Modules & Package Identifiers** | Preserved (`rv10k_pkg`, `rv10k_riscv_rvv_core`, `x10000_gpu_cu`, `rv10k_l1_mesi_cache`, `rv10k_250core_tile_cluster`, `rv10k_riscv_1k_node_soc`, `rv10k_10board_cluster_top`, etc.) | Prevents breaking module instantiations, scripts, Makefiles, and regression testbenches. |
| **Historical Snapshots** | Preserved untouched in `legacy_unrepaired_baseline/` | Maintains full traceability for Commit #1 and Phase 3 defect reproduction harnesses. |

## 3. Build & Verification Commands

| Make Target / Command | Category | Description & Environment Status |
| :--- | :--- | :--- |
| `make clean && make all` | **Host C/C++ Build** | Compiles all 5 C++17 and C11 software reference models using `g++` / `gcc` (`-O3 -Wall -Wextra -Werror`). |
| `make sv-lint` | **Static Source Checker** | Runs `python3 sim_reports/x10000_sv_linter.py` across all `32` `.sv` files (`30` modules, `20` top targets). |
| `make synth-audit` | **Static Source Checker** | Runs `python3 sim_reports/x10000_synth_feasibility_audit.py` across all `13` design modules; reports `yosys` status. |
| `make pcb-audit` | **Static Source Checker** | Runs `python3 sim_reports/x10000_pcb_eth100g_audit.py` on `pcb_node_01_eth100g_ref.kicad_pcb`; reports `kicad-cli` status. |
| `make repro-sim` / `make phase23-sim` / `make cpp-sim` | **C++17 Software Models** | Runs host C++ software models (`Actual_RTL_Simulation = false`). |
| `make fw-test` / `make eth100g-sim` | **C11 Software Models** | Runs host C11 firmware and `X10K-ETH` protocol models (`Actual_RTL_Simulation = false`). |
| `make iverilog-sim` | **Genuine HDL Simulation** | Compiles and simulates all `17` SystemVerilog testbenches with `iverilog` / `vvp` (**`BLOCKED`** if `iverilog` is not installed). |
| `make verilator-lint` | **Genuine HDL Elaboration** | Runs `verilator --lint-only -Wall` across top-level design modules (**`BLOCKED`** if `verilator` is not installed). |
| `make yosys-synth` | **Genuine RTL Synthesis** | Runs `yosys` gate-level synthesis (**`BLOCKED`** if `yosys` is not installed). |
| `make kicad-drc` | **Genuine PCB DRC** | Runs `kicad-cli pcb drc` (**`BLOCKED`** if `kicad-cli` is not installed). |
