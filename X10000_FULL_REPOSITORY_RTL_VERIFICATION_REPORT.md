# X10000 (RV10K-340G) — FULL REPOSITORY RTL VERIFICATION REPORT (`FINAL_VERIFICATION_REPORT.md`)

## 1. Executive Summary & Required 12-Row Verification Status Table

The uploaded `x10000_verified_engineering_package.zip` archive (`309,527` bytes compressed, `1,592,318` bytes uncompressed across `147` files, `SHA-256: 0a070c580ece75afb2b94e60af30c984ea5ca9f468c84c13cbbf25b8f1090a11`) was extracted into an isolated working repository while preserving the original archive untouched. Every SystemVerilog package, design module, testbench, C/C++ software reference model, C11 firmware driver, Python verification script, `Makefile` recipe, and KiCad PCB artifact was inspected against the actual source files and executed with the tools genuinely available in the execution sandbox.

**Critical Distinction**: C++17 and C11 software-model tests (`reproduce_baseline_defects`, `x10000_phase2_3_rtl_verifier`, `x10000_cycle_accurate_rtl_sim`, `rv10k_self_test_bin`, and `rv10k_eth100g_runtime_test`) are **software reference models** (`actual_rtl_simulation: false`), **not** live SystemVerilog RTL simulations. Because no HDL simulator binary (`iverilog`, `vvp`, `verilator`, `yosys`) is installed in the container (`exit 127`) and package installation is blocked (`exit 100`), all live SystemVerilog compilation and simulation checks remain **`BLOCKED`**.

| Category | Status | Evidence | Notes |
| :--- | :--- | :--- | :--- |
| **Repository inventory** | `PASS` | `x10000_verification_results/repository_inventory.txt`, `source_dependency_map.txt`, `sim_reports/verification_report.json` | 147 baseline archive files inventoried; 31 active `.sv` files under `rtl/` (`2` guarded package headers, `13` design modules, `16` SystemVerilog testbenches), `13` legacy Commit #1 `.sv` files, `12` pre-fix `.sv` snapshots, `5` C/C++ software model binaries, `4` Python verification scripts, `11` `.kicad_pcb` board files (`pcb_node_01..10.kicad_pcb` + `pcb_node_01_eth100g_ref.kicad_pcb`). |
| **SystemVerilog compilation** | `BLOCKED` | `x10000_verification_results/rtl_compile_results.txt`, `logs/iverilog_sim.log`, `logs/iverilog_compile_*.log` | `iverilog`, `vvp`, `verilator`, and `yosys` binaries are absent (`exit 127`) and `apt-get` is blocked (`exit 100`). All 19 explicit top targets (3 design tops + 16 testbench tops) pass static topological dependency closure and port-binding checks (`0` errors) in `x10000_sv_linter.py`. |
| **RTL lint** | `PASS` (static Python structural/port/closure lint) / `BLOCKED` (`verilator` / `verible` binary lint) | `x10000_verification_results/lint_results.txt`, `logs/sv_linter.log`, `logs/synth_feasibility_audit.log`, `logs/verilator_lint.log` | `python3 sim_reports/x10000_sv_linter.py` (`exit 0`) verified all 31 active `.sv` files (`29` unique modules, `1` guarded `rv10k_pkg` namespace, `19` explicit top targets, `0` errors). Binary `verilator --lint-only` is `BLOCKED` (`exit 127` / `make verilator-lint` `exit 2`). |
| **Unit testbenches** | `BLOCKED` (live HDL simulation) / `PASS` (static elaboration closure only) | `x10000_verification_results/testbench_execution_matrix.csv`, `logs/iverilog_compile_*.log` | 11 unit-level `.sv` testbenches (`tb_x10000_phase2_core`, `tb_x10000_single_cu`, `tb_x10000_single_cu_corrected`, `tb_rv10k_eth100g_mac_pcs_dma`, `tb_rv10k_eth100g_mac_pcs_dma_corrected`, `tb_rv10k_riscv_alu_fpu`, `tb_rv10k_rvv_1024b_tensor_unit`, `tb_rv10k_l1_mesi_cache`, `tb_rv10k_hbm3e_36gb_ctrl_ecc`, `tb_rv10k_cxl3_hdm_directory`, `tb_rv10k_gb300_copper_mesh_router`) pass static dependency/port elaboration; actual HDL simulation is `BLOCKED` (`exit 127`). |
| **Integration testbenches** | `BLOCKED` (live HDL simulation) / `PASS` (static elaboration closure only) | `x10000_verification_results/testbench_execution_matrix.csv`, `logs/iverilog_compile_*.log` | 5 multi-core/cluster `.sv` testbenches (`tb_x10000_phase3_cluster_2_4`, `tb_x10000_phase3_cluster_2_4_corrected`, `tb_x10000_multi_cu_cluster`, `tb_x10000_multi_cu_cluster_corrected`, `tb_rv10k_10board_cluster`) pass static dependency/port elaboration; actual HDL simulation is `BLOCKED` (`exit 127`). |
| **CPU and compute units** | `BLOCKED` (live HDL simulation) / `PASS` (source audit + C++ software model defect reproduction/verification) | `x10000_verification_results/known_defects.md`, `fixes_applied.md`, `logs/phase2_3_rtl_verifier.log` | Verified in `rtl/core/rv10k_riscv_rvv_core.sv` (`368` lines), `rv10k_riscv_alu_fpu.sv` (`67` lines), and `rv10k_rvv_1024b_tensor_unit.sv` (`84` lines): repaired `SRAI` shift-immediate decode (`DEFECT-P1-02`), `CU_WAIT_WB` writeback state + forwarding muxes (`DEFECT-P1-03`), `is_known_opcode` trap (`DEFECT-P1-05`), and `OPC_MISC_MEM` `FENCE` (`32'h0FF0_000F`) barrier handling (`DEFECT-P5-01`). |
| **Memory and cache** | `BLOCKED` (live HDL simulation) / `PASS` (source audit + C++ software model defect reproduction/verification) | `x10000_verification_results/known_defects.md`, `fixes_applied.md`, `logs/reproduce_baseline_defects.log` | Verified in `rtl/core/rv10k_l1_mesi_cache.sv` (`161` lines), `rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv` (`103` lines), and `rtl/interconnect/rv10k_cxl3_hdm_directory.sv` (`98` lines): 3-state L1 miss/refill FSM (`ST_IDLE`/`ST_MEM_REQ`/`ST_WAIT_RSP`), 4,096-line simulation HBM3E array with SEC-DED syndrome check, and synthesizable 10-slice CXL range comparator (`DEFECT-P1-04`). |
| **Cluster interconnect** | `BLOCKED` (live HDL simulation) / `PASS` (source audit + C++ software model defect reproduction/verification) | `x10000_verification_results/known_defects.md`, `fixes_applied.md`, `logs/phase2_3_rtl_verifier.log` | Verified in `rtl/cluster/rv10k_250core_tile_cluster.sv` (`165` lines) and `rtl/interconnect/rv10k_gb300_copper_mesh_router.sv` (`42` lines): repaired `.barrier_wait` port case (`DEFECT-P1-01`), work-conserving round-robin NoC arbiter, and non-overlapping 4-core ROM base addresses `0x100`/`0x300`/`0x500` (`DEFECT-P5-02`). |
| **100GbE implementation** | `BLOCKED` (live HDL simulation) / `PARTIAL` (RTL module present; PCS lock/CDC/CRC/FEC/ring-DMA incomplete; C11 protocol model `PASS`) | `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`, `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma_corrected.sv`, `logs/eth100g_runtime_test.log` | `rv10k_eth100g_mac_pcs_dma.sv` (`358` lines) is present and implements a 256-bit `X10K-ETH` (`EtherType 0x88B5`, magic `0x5831`) single-beat DMA/CSR/kernel-dispatch FSM, **but** `pcs_block_lock_o`/`pcs_align_status_o`/`fec_aligned_o` are tied to `rst_n` (lines 131–133), `clk_core_2g85` (line 8) is unused with no CDC FIFO, `step_crc32` (lines 100–110) is never called, RS-FEC is `NOT IMPLEMENTED`, ring-base CSRs (`0x0030`/`0x0038`) are unused by DMA, and `pfc_xoff_tx_o` (line 138) is dead logic (`csr_rx_fifo_occ` is stuck at `0`). |
| **Firmware/software models** | `PASS` (Software Models Only — NOT RTL Simulation) | `x10000_verification_results/software_model_results.txt`, `logs/reproduce_baseline_defects.log`, `logs/phase2_3_rtl_verifier.log`, `logs/cycle_accurate_rtl_sim.log`, `logs/fw_self_test.log`, `logs/eth100g_runtime_test.log` | All 5 C++17/C11 host binaries compiled cleanly (`-O3 -Wall -Wextra -Werror`) and passed (`exit 0`): `reproduce_baseline_defects`, `x10000_phase2_3_rtl_verifier` (`8/8 PASS`), `x10000_cycle_accurate_rtl_sim` (`8/8 PASS`), `rv10k_self_test_bin`, and `rv10k_eth100g_runtime_test`. |
| **PCB validation** | `PASS` (static KiCad S-expression audit) / `BLOCKED` (`kicad-cli` DRC) | `x10000_verification_results/hardware_design_review.md`, `logs/pcb_eth100g_audit.log`, `logs/kicad_drc.log` | `python3 sim_reports/x10000_pcb_eth100g_audit.py` (`exit 0`) verified that all 10 baseline boards (`pcb_node_01..10.kicad_pcb`) are preserved untouched and reference board `pcb_node_01_eth100g_ref.kicad_pcb` replaces `J_PCIE1`/`U2_ARIES6` with `J_ETH_QSFP28`/`U2_ETH_CDR`/`U3_CLK_156M25`/`U6_BUCK_3V3` (`306` pads, `64` `ETH100G_*` nets, `16` routed segments). Binary `kicad-cli pcb drc` is `BLOCKED` (`exit 127`). |
| **Physical performance claims** | `NOT IMPLEMENTED` / `NOT VERIFIED` | `x10000_verification_results/hardware_design_review.md`, `logs/synth_feasibility_audit.log` | 10,000-core physical silicon, 340 GB / 1.18 TB/s HBM3E bandwidth, live 100GbE 4×25.78125 GBd optical/copper SerDes + RS(528,514) FEC, TSMC N3E 2.4–2.85 GHz timing closure, and physical PCB manufacturability are **not verified**. |

---

## 2. Reconciliation of Stale `sim_reports/verification_report.json`

### 2.1 Why `sim_reports/verification_report.json` in the Uploaded Archive Was Stale
Inspection of the uploaded archive (`x10000_verified_engineering_package.zip`) revealed three distinct historical layers that caused the inconsistency flagged in `sim_reports/verification_report.json`:
1. **Commit #1 Unrepaired Baseline (`legacy_unrepaired_baseline/sim_reports/verification_report.json`)**: Contained a fabricated static report (`"status": "ALL_CHECKS_PASSED"`, claiming `total_active_riscv_cores: 10000`, `aggregate_hbm3e_bw_tbps: 11.8`, and `max_silicon_junction_temp_c: 51.09`).
2. **Phase 1 Snapshot (`sim_reports/verification_report.json` in the uploaded archive, now preserved at `legacy_unrepaired_baseline/phase3_pre_fix_snapshot/sim_reports/verification_report.json`)**:
   - Was generated during **Phase 1** (`"project": "X10000 — Phase 1 Verification Repair"`), when the repository contained only 19 `.sv` files and before `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`, `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv`, and `firmware_driver/rv10k_eth100g_runtime_test.c` were added in Phases 5–8.
   - Consequently, its first and eleventh entries still contained the stale Phase 1 messages:
     - `"[LINT PASS] Checked 19 SystemVerilog files (17 active modules verified, 0 structural/port errors)."`
     - `"[LINT INFO] Deferred module status — rv10k_eth100g_mac_pcs_dma: NOT IMPLEMENTED (deferred to Phase 5-8 Ethernet migration; no fake placeholder created)"`
     - `"reason": "rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv and firmware_driver/rv10k_eth100g_runtime_test.c are absent in baseline; per Phase 1 rules, no placeholder modules were created."`
   - Furthermore, when Phases 5–8 added `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`, `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv`, and `firmware_driver/rv10k_eth100g_runtime_test.c`, `sim_reports/run_cluster_verification.py` was written to print command outputs to `stdout` without updating `sim_reports/verification_report.json`.
   - Finally, Check #3 in the Phase 1 JSON captured a `stdout_tail` line from `x10000_cycle_accurate_rtl_sim` reading `"ALL 8 RTL SIMULATION & COHERENCY TEST SUITES PASSED (EXIT CODE 0)"`, which blurred the distinction between the C++17 software reference model and actual SystemVerilog RTL simulation.

### 2.2 How the Inconsistency Was Resolved
1. **Updated `sim_reports/run_cluster_verification.py`**: Now executes all build, lint, static synthesis, static PCB, C++17 software model, C11 firmware/100GbE protocol model, and HDL toolchain availability checks and dynamically writes `sim_reports/verification_report.json` (and `x10000_verification_results/verification_report.json`) from the live results.
2. **Updated `sim_reports/x10000_cycle_accurate_rtl_sim.cpp` Banner**: Changed the final banner from `"ALL 8 RTL SIMULATION & COHERENCY TEST SUITES PASSED"` to `"ALL 8 C++ SOFTWARE REFERENCE MODEL & COHERENCY SUITES PASSED (EXIT CODE 0)"`, and added `"actual_rtl_simulation": false` to every non-HDL entry in `verification_report.json` and `testbench_execution_matrix.csv`.
3. **Preserved All Historical Snapshots**: The original Phase 1 `verification_report.json` and `x10000_cycle_accurate_rtl_sim.cpp` are preserved in `legacy_unrepaired_baseline/phase3_pre_fix_snapshot/sim_reports/`.

---

## 3. Repository Inventory, File Counts & Dependency Map

### 3.1 Preserved Original Archive & Active Workspace Inventory
- **Original Uploaded Archive Preserved Unchanged**: `/tmp/x10000_mission_work/original_archive_preserved/x10000_verified_engineering_package.zip` (`309,527` bytes, `147` files, `SHA-256: 0a070c580ece75afb2b94e60af30c984ea5ca9f468c84c13cbbf25b8f1090a11`).
- **Active SystemVerilog Files (`rtl/`, `31` files total)**:
  - **Package Header Files (`2` files, `1` guarded package namespace `rv10k_pkg`)**:
    1. `rtl/include/rv10k_pkg.sv` (`package rv10k_pkg`, guarded by `` `ifndef RV10K_PKG_SV ``)
    2. `rtl/include/x10000_pkg.sv` (legacy alias file declaring `package rv10k_pkg`, guarded by `` `ifndef RV10K_PKG_SV ``)
  - **Active Design Modules (`13` files, `13` unique design modules)**:
    1. `rtl/core/rv10k_riscv_alu_fpu.sv` (`module rv10k_riscv_alu_fpu`)
    2. `rtl/core/rv10k_rvv_1024b_tensor_unit.sv` (`module rv10k_rvv_1024b_tensor_unit`)
    3. `rtl/core/rv10k_l1_mesi_cache.sv` (`module rv10k_l1_mesi_cache`)
    4. `rtl/core/rv10k_riscv_rvv_core.sv` (`module rv10k_riscv_rvv_core`)
    5. `rtl/core/x10000_gpu_cu.sv` (`module x10000_gpu_cu` — standalone alias of `rv10k_riscv_rvv_core`)
    6. `rtl/cluster/rv10k_250core_tile_cluster.sv` (`module rv10k_250core_tile_cluster`)
    7. `rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv` (`module rv10k_hbm3e_36gb_ctrl_ecc`)
    8. `rtl/interconnect/rv10k_cxl3_hdm_directory.sv` (`module rv10k_cxl3_hdm_directory`)
    9. `rtl/interconnect/rv10k_gb300_copper_mesh_router.sv` (`module rv10k_gb300_copper_mesh_router`)
    10. `rtl/interconnect/rv10k_pcie6_pam4_phy_mac.sv` (`module rv10k_pcie6_pam4_phy_mac`)
    11. `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` (`module rv10k_eth100g_mac_pcs_dma`)
    12. `rtl/soc/rv10k_riscv_1k_node_soc.sv` (`module rv10k_riscv_1k_node_soc`)
    13. `rtl/top/rv10k_10board_cluster_top.sv` (`module rv10k_10board_cluster_top`)
  - **Active SystemVerilog Testbenches (`16` files, `16` testbench top modules)**:
    - **Original Archive Testbenches (`6`)**:
      1. `rtl/tb/tb_x10000_phase2_core.sv` (`tb_x10000_phase2_core`)
      2. `rtl/tb/tb_x10000_single_cu.sv` (`tb_x10000_single_cu`)
      3. `rtl/tb/tb_x10000_phase3_cluster_2_4.sv` (`tb_x10000_phase3_cluster_2_4`)
      4. `rtl/tb/tb_x10000_multi_cu_cluster.sv` (`tb_x10000_multi_cu_cluster`)
      5. `rtl/tb/tb_rv10k_10board_cluster.sv` (`tb_rv10k_10board_cluster`)
      6. `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv` (`tb_rv10k_eth100g_mac_pcs_dma`)
    - **Corrected / Strengthened Testbenches (`4`, preserving originals in `legacy_unrepaired_baseline/phase3_pre_fix_snapshot/`)**:
      7. `rtl/tb/tb_x10000_single_cu_corrected.sv` (`tb_x10000_single_cu_corrected` — implements all 5 single-CU test cases with cycle timeouts)
      8. `rtl/tb/tb_x10000_phase3_cluster_2_4_corrected.sv` (`tb_x10000_phase3_cluster_2_4_corrected` — disjoint `2+cu`, `6+cu`, `10+cu` cachelines)
      9. `rtl/tb/tb_x10000_multi_cu_cluster_corrected.sv` (`tb_x10000_multi_cu_cluster_corrected` — disjoint `2+cu`, `6+cu`, `10+cu` cachelines + 2,000-cycle timeout)
      10. `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma_corrected.sv` (`tb_rv10k_eth100g_mac_pcs_dma_corrected` — 7 self-checking test suites with cycle timeouts covering reset lock, broadcast discovery, DMA write addr/data/strb/ACK + busy backpressure, DMA readback, kernel launch pulse/PC/grid, host CSR read/write, and bad-magic error counting)
    - **Isolated Leaf-Module Unit Testbenches (`6`)**:
      11. `rtl/tb/tb_rv10k_riscv_alu_fpu.sv` (`tb_rv10k_riscv_alu_fpu`)
      12. `rtl/tb/tb_rv10k_rvv_1024b_tensor_unit.sv` (`tb_rv10k_rvv_1024b_tensor_unit`)
      13. `rtl/tb/tb_rv10k_l1_mesi_cache.sv` (`tb_rv10k_l1_mesi_cache`)
      14. `rtl/tb/tb_rv10k_hbm3e_36gb_ctrl_ecc.sv` (`tb_rv10k_hbm3e_36gb_ctrl_ecc`)
      15. `rtl/tb/tb_rv10k_cxl3_hdm_directory.sv` (`tb_rv10k_cxl3_hdm_directory`)
      16. `rtl/tb/tb_rv10k_gb300_copper_mesh_router.sv` (`tb_rv10k_gb300_copper_mesh_router`)
- **Preserved Historical RTL Snapshots (`25` `.sv` files)**:
  - `legacy_unrepaired_baseline/rtl/`: `13` original Commit #1 `.sv` files.
  - `legacy_unrepaired_baseline/phase3_pre_fix_snapshot/rtl/`: `12` pre-fix `.sv` files from the uploaded archive prior to Phase 3–5 repairs.
- **C++17 & C11 Software Reference Models & Firmware (`11` source/header files, `5` compiled binaries)**:
  - `sim_reports/reproduce_baseline_defects.cpp` -> `sim_reports/reproduce_baseline_defects`
  - `sim_reports/x10000_phase2_3_rtl_verifier.cpp` -> `sim_reports/x10000_phase2_3_rtl_verifier`
  - `sim_reports/x10000_cycle_accurate_rtl_sim.cpp` -> `sim_reports/x10000_cycle_accurate_rtl_sim`
  - `firmware_driver/rv10k_hardware_self_test.c`, `rv10k_cxl3_unified_driver.c`, `rv10k_bmc_cooling_pmbus.c`, `rv10k_aries6_retimer_init.c`, `rv10k_tensor_runtime.h`, `rv10k_riscv_bootrom.S` -> `firmware_driver/rv10k_self_test_bin`
  - `firmware_driver/rv10k_eth100g_runtime_test.c`, `rv10k_eth100g_runtime.h` -> `firmware_driver/rv10k_eth100g_runtime_test`
- **PCB, Mechanical & Constraints Files (`33` active files)**:
  - `pcb_cad/boards/pcb_node_01.kicad_pcb` .. `pcb_node_10.kicad_pcb` (`10` baseline board files) + `pcb_cad/boards/pcb_node_01_eth100g_ref.kicad_pcb` (`1` 100GbE reference board)
  - `pcb_cad/rv10k_riscv_node.kicad_pcb`, `rv10k_riscv_node.kicad_sch`, `rv10k_riscv_node.kicad_pro`, `rv10k_riscv_node_rules.kicad_dru`, `gb300_10slot_copper_backplane.kicad_pcb`, `fp-lib-table`, `sym-lib-table`
  - `pcb_cad/fab_outputs/` (`4` CSVs) and `pcb_cad/node_configs/` (`10` JSON strap maps)
  - `asic_constraints_and_sim/` (`cowos_s_interposer_floorplan.def`, `rv10k_riscv_n3e_timing.sdc`) and `thermal_mechanical/` (`3` files)

---

## 4. Sandbox Tool Availability & Simulator Installation Check

Every HDL, synthesis, PCB, and host compiler tool was probed in the sandbox (`x10000_verification_results/tool_versions.txt`):

| Tool / Action | Command Executed | Exit Code | Status | Observed Output / Explanation |
| :--- | :--- | :--- | :--- | :--- |
| **Verilator** | `verilator --version` | `127` | `BLOCKED` | `/bin/sh: 1: verilator: not found` |
| **Icarus Verilog** | `iverilog -V` | `127` | `BLOCKED` | `/bin/sh: 1: iverilog: not found` |
| **Icarus VVP** | `vvp -V` | `127` | `BLOCKED` | `/bin/sh: 1: vvp: not found` |
| **Yosys** | `yosys -V` | `127` | `BLOCKED` | `/bin/sh: 1: yosys: not found` |
| **Verible** | `verible-verilog-lint --version` | `127` | `BLOCKED` | `/bin/sh: 1: verible-verilog-lint: not found` |
| **KiCad CLI** | `kicad-cli --version` | `127` | `BLOCKED` | `/bin/sh: 1: kicad-cli: not found` |
| **Filesystem Binary Search** | `find / -name "iverilog" -o -name "verilator" -o -name "yosys" -o -name "vvp"` | `0` | `BLOCKED` | `0` simulator binaries or cached `.deb` archives exist anywhere on the container filesystem (`/var/cache/apt/archives/` is empty). |
| **APT Package Install Attempt** | `apt-get install -y iverilog verilator` | `100` | `BLOCKED` | `E: Could not open lock file /var/lib/dpkg/lock-frontend - open (13: Permission denied)` (`sudo` requires password and outbound internet is disabled). |
| **GNU Make** | `make --version` | `0` | `PASS` | `GNU Make 4.3` |
| **Python 3** | `python3 --version` | `0` | `PASS` | `Python 3.11.2` |
| **GCC (C11)** | `gcc --version` | `0` | `PASS` | `gcc (Debian 12.2.0-14+deb12u1) 12.2.0` |
| **G++ (C++17)** | `g++ --version` | `0` | `PASS` | `g++ (Debian 12.2.0-14+deb12u1) 12.2.0` |

---

## 5. Deep Source Audit of `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` & Ethernet Testbenches

Every architectural claim and potential defect in `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` (`358` lines) was verified directly against the SystemVerilog source:

### 5.1 Line-by-Line Findings in `rv10k_eth100g_mac_pcs_dma.sv`

| Subsystem / Feature | Source Lines | Implementation Status | Exact Source Code Evidence & Technical Finding |
| :--- | :--- | :--- | :--- |
| **1. PCS Block Lock, Alignment & FEC Lock Signals** | `lines 25–27, 131–133` | **DEFECT / HARDWIRED TO RESET** | Lines 131–133 state:<br>`assign pcs_block_lock_o   = rst_n;`<br>`assign pcs_align_status_o = rst_n;`<br>`assign fec_aligned_o      = rst_n;`<br>All three status outputs are combinational wires tied directly to `rst_n`. They assert `1'b1` immediately upon reset release without any IEEE 802.3bj Clause 82 64B/66B sync-header lock state machine or alignment marker deskew logic. |
| **2. Core Clock (`clk_core_2g85`) & Clock-Domain Crossing (CDC)** | `line 8, line 146` | **DEFECT / UNUSED CLOCK & MISSING CDC** | `input logic clk_core_2g85` is declared at line 8 and **never referenced anywhere in the module**. All flip-flops are clocked solely by `always_ff @(posedge clk_eth_390m625 or negedge rst_n)` (line 146). The HBM3E DMA master interface (`dma_req_*`/`dma_rsp_*`, lines 34–42), host CSR bus (`csr_req_*`/`csr_rsp_*`, lines 45–50), and kernel dispatch/completion signals (`kernel_launch_pulse_o`, `kernel_pc_init_o`, `kernel_busy_i`, `kernel_done_irq_i`, `perf_cycle_cnt_i`, lines 53–59) cross between `390.625 MHz` (`clk_eth_390m625`) and `2.85 GHz` (`clk_core_2g85`) with **zero** dual-clock asynchronous FIFOs, gray-coded pointers, or 2-FF pulse/level synchronizers. |
| **3. Ethernet FCS CRC-32 Function (`step_crc32`)** | `lines 100–110, 259–260, 296–298` | **DEFECT / UNREFERENCED FUNCTION** | `function automatic logic [31:0] step_crc32(input logic [31:0] crc_in, input logic [63:0] data_word);` is defined at lines 100–110 (using polynomial `32'h04C1_1DB7`), but **`step_crc32` is never called anywhere in the module**. Instead, `csr_crc_err_count` (line 297) increments only when `(dst_mac == csr_mac_addr \|\| dst_mac == 48'hFFFF_FFFF_FFFF) && eth_type == ETHERTYPE_X10K && magic == X10K_MAGIC` evaluates false in `ETH_IDLE`. Bit errors in the payload, address, or FCS field are never detected by RTL CRC calculation. |
| **4. IEEE 802.3bj Clause 91 RS(528,514) FEC** | `lines 27–29, 92–93, 133–135, 156–157, 223` | **`NOT IMPLEMENTED`** | `fec_aligned_o` is tied to `rst_n` (line 133), and `csr_fec_corr_count` (`fec_corrected_cw_o`) and `csr_fec_uncorr_count` (`fec_uncorrectable_cw_o`) are reset to `32'd0` at lines 156–157 and **never incremented** anywhere in the RTL. No Reed-Solomon transcoding, syndrome computation, or codeword error correction exists. |
| **5. Packet Validation (`X10K-ETH` Frame Parser)** | `lines 249–260, 296–298` | **`PARTIALLY IMPLEMENTED` (Header-Only Check)** | In `ETH_IDLE` (lines 249–260), the parser checks only `dst_mac` (`csr_mac_addr` or broadcast `48'hFFFF_FFFF_FFFF`), `eth_type == 16'h88B5`, and `magic == 16'h5831`. It does **not** check protocol version (`qsfp28_rx_data_i[135:128] == 8'h01`), `qsfp28_rx_keep_i`, `qsfp28_rx_last_i`, sequence ordering (`active_seq_q`), or FCS CRC-32. On header mismatch (line 297), it increments `csr_crc_err_count` and stays in `ETH_IDLE` without transmitting a NACK packet (whereas the C11 software model `rv10k_eth100g_runtime_test.c:88` transmits `X10K_PKT_DMA_NACK_RETX`). |
| **6. Ring-Buffer DMA Engine (`ETH_DMA_WRITE` / `ETH_DMA_READ`)** | `lines 88–89, 206–207, 265–295, 302–351` | **`PARTIALLY IMPLEMENTED` (Single-Beat 48-Bit Immediate Only)** | 1. **Ring-Buffer CSRs Unused**: `csr_dma_rx_ring_base` (`0x0030`) and `csr_dma_tx_ring_base` (`0x0038`) are writable/readable via the CSR bus (lines 206–207, 219–220) but are **never read or indexed by the DMA FSM**.<br>2. **Single-Beat 48-Bit Payload**: `X10K_PKT_DMA_WRITE` (`8'h05`, lines 272–279) zero-extends a 48-bit slice (`{464'd0, qsfp28_rx_data_i[255:208]}`) onto the 512-bit `dma_req_wdata_o` bus with `dma_req_wstrb_o <= 64'hFFFF_FFFF_FFFF_FFFF`, waits in `ETH_DMA_WRITE` for `dma_req_ready_i`, and sends `X10K_PKT_DMA_ACK` (`8'h08`). `X10K_PKT_DMA_READ` (`8'h06`, lines 280–285, 310–322) requests `dma_req_addr_o`, latches `dma_rsp_rdata_i` in `ETH_DMA_READ_WAIT` (ignoring `dma_rsp_err_i`), and returns only `active_payload_q[47:0]` in `X10K_PKT_DMA_READ_RSP` (`8'h07`, line 336).<br>3. **Unimplemented Network CSR Ops**: `X10K_PKT_CSR_WRITE` (`8'h03`) and `X10K_PKT_CSR_READ` (`8'h04`) are defined at lines 72–73 but omitted from `case (msg_type)` (lines 268–295), falling into `default: state_q <= ETH_TX_RSP` (`X10K_PKT_DMA_ACK`).<br>4. **TX Ready Handshake Gap**: In `ETH_TX_RSP` (lines 347–350), `qsfp28_tx_valid_o <= 1'b1` and `state_q <= ETH_IDLE` unconditionally without waiting for `qsfp28_tx_ready_i`. |
| **7. Backpressure & IEEE 802.1Qbb PFC (`qsfp28_rx_ready_o`, `pfc_xoff_tx_o`)** | `lines 95, 138–139, 159` | **`PARTIALLY IMPLEMENTED` (FSM Busy Ready Only; PFC Dead Logic)** | Line 139 (`assign qsfp28_rx_ready_o = (state_q == ETH_IDLE) && !pfc_xoff_tx_o;`) deasserts `qsfp28_rx_ready_o` whenever the FSM leaves `ETH_IDLE`. However, line 138 (`assign pfc_xoff_tx_o = (csr_rx_fifo_occ >= 16'd49152);`) compares `csr_rx_fifo_occ`, which is reset to `16'd0` at line 159 and **never written or incremented anywhere in the module** (there is no RX FIFO in `rv10k_eth100g_mac_pcs_dma.sv`). Thus `pfc_xoff_tx_o` is permanently `1'b0`. |

### 5.2 Audit of the Existing Ethernet Testbench (`rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv`) & Strengthened Variant (`rtl/tb/tb_rv10k_eth100g_mac_pcs_dma_corrected.sv`)
1. **What the Existing `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv` Does**:
   - Instantiates the real DUT `rv10k_eth100g_mac_pcs_dma #(.BOARD_ID(4'd0)) u_dut` (`lines 55–100`).
   - Checks `if (!pcs_block_lock || !pcs_align_status || !fec_aligned) $fatal(1);` after reset release (`lines 135–138`).
   - Drives a valid 256-bit `X10K_PKT_DMA_WRITE` (`8'h05`) frame to `48'h0000_1000_0040` with 48-bit payload `48'hCAFE_BEEF_1234` (`lines 141–158`).
   - Waits for `dma_req_valid && dma_req_we` (`line 160`), latches `sim_hbm_line = dma_req_wdata` (`line 161`), waits for `qsfp28_tx_valid` (`line 162`), and checks `if (sim_hbm_line[47:0] !== 48'hCAFE_BEEF_1234) $fatal(1);` (`lines 163–166`).
2. **Deficiencies Found in the Existing Testbench (`DEFECT-TB-03`)**:
   - Uses unbounded `wait (dma_req_valid && dma_req_we);` and `wait (qsfp28_tx_valid);` without cycle-timeout watchdogs.
   - Does not assert `dma_req_addr === 48'h0000_1000_0040` or `dma_req_wstrb === 64'hFFFF_FFFF_FFFF_FFFF`, and does not inspect `qsfp28_tx_data` (MAC swap, EtherType `0x88B5`, magic `0x5831`, response type `0x08` `X10K_PKT_DMA_ACK`, or sequence number `0x0001`).
   - Does not exercise `X10K_PKT_DISCOVER_REQ` (`0x01`), `X10K_PKT_DMA_READ` (`0x06`), `X10K_PKT_KERNEL_LAUNCH` (`0x09`), Host CSR bus reads/writes, FSM busy backpressure (`qsfp28_rx_ready_o == 1'b0`), or invalid-header rejection (`crc32_error_cnt_o`).
3. **Strengthened Testbench Created (`rtl/tb/tb_rv10k_eth100g_mac_pcs_dma_corrected.sv`)**:
   - Preserves `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv` (and its pre-fix snapshot in `legacy_unrepaired_baseline/phase3_pre_fix_snapshot/rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv`) while adding `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma_corrected.sv` with cycle-timeout watchdogs and explicit self-checking assertions across all 7 test cases (reset lock state, broadcast discovery `0x01 -> 0x02`, DMA write `0x05 -> 0x08` + address/strobe/backpressure check, DMA read `0x06 -> 0x07` payload readback, kernel launch `0x09 -> 0x0A` + `kernel_launch_pulse_o`/`kernel_pc_init_o`/`kernel_grid_dim_o`, malformed-magic error counter increment, and CSR `PERF_PKT_COUNTERS` `0x0048` readback).

---

## 6. Verification of All Reported RTL Fixes Against Current Source (`rtl/`)

Every reported defect and fix was cross-checked against the exact current source files in `rtl/`, `legacy_unrepaired_baseline/rtl/`, and `legacy_unrepaired_baseline/phase3_pre_fix_snapshot/`:

| Defect ID | Target File(s) & Exact Lines | Root Cause in Baseline / Pre-Fix Source | Verified Fix in Current Active Source (`rtl/`) | Verification Status |
| :--- | :--- | :--- | :--- | :--- |
| **`DEFECT-P1-01`** | `rtl/cluster/rv10k_250core_tile_cluster.sv:102` (vs. `legacy_unrepaired_baseline/rtl/cluster/rv10k_250core_tile_cluster.sv:75`) | Connected `.barrier_Wait(core_barrier[c])` (capital `W`) to `rv10k_riscv_rvv_core` port `output logic barrier_wait`. | Line 102 connects `.barrier_wait(core_barrier[c])`. | **Static Lint & C++ Model `PASS`**; Live SV Sim `BLOCKED` |
| **`DEFECT-P1-02`** | `rtl/core/rv10k_riscv_rvv_core.sv:135–137` & `rtl/core/x10000_gpu_cu.sv:135–137` | `SRAI` gated `funct7[5]` with `is_alu_reg` only and passed full 12-bit `imm_i` instead of 6-bit `shamt`, causing `SRAI x2, x1, 4` (`0x4040D113`) on `-64` to perform logical shift right (`+1152921504606846972`) instead of `-4`. | Lines 135–137 define `is_shift_imm`, `alu_sub_sra = (is_alu_reg && funct7[5]) \|\| (is_alu_imm && (funct3 == 3'b101) && funct7[5])`, and `alu_imm_operand = is_shift_imm ? {58'd0, ir_q[25:20]} : imm_i`. | **Source Audit & C++ Model `PASS`**; Live SV Sim `BLOCKED` |
| **`DEFECT-P1-03`** | `rtl/core/rv10k_riscv_rvv_core.sv:62, 124–132, 323–332` | Single-cycle `CU_EXECUTE -> CU_FETCH` transition sampled stale register values on back-to-back dependent instructions because `u_alu_fpu` and `u_tensor_unit` register their outputs (`alu_done`/`vec_done` delayed 1 cycle) and Commit #1 lacked `rd_in -> rd_out` pipelining. | Added `rd_in -> rd_out` in `rv10k_riscv_alu_fpu.sv:12,18,63` and `rv10k_rvv_1024b_tensor_unit.sv:22,30,56`, added `CU_WAIT_WB` (`state_q == 3'd6`, lines 327–332), and added combinational forwarding muxes (`rs1_val`, `rs2_val`, `vs1_forwarded`, `vs2_forwarded`, `vd_forwarded`, lines 124–132). | **Source Audit & C++ Model `PASS`**; Live SV Sim `BLOCKED` |
| **`DEFECT-P1-04`** | `rtl/interconnect/rv10k_cxl3_hdm_directory.sv:48–57` (vs. `legacy_unrepaired_baseline/rtl/interconnect/rv10k_cxl3_hdm_directory.sv:34–49`) | Commit #1 used unsynthesizable 40-bit `/` and `%` division by `40'h08_8000_0000` (`34 GB`), and Phase 1 used a non-portable `break;` inside `always_comb`. | Lines 48–57 use a clean ascending `for (int n = 0; n < 10; n++)` range comparison against `40'(n) * SLICE_BYTES` with no `/` or `%` and no `break;`. | **Source Audit & C++ Model `PASS`**; Live SV Sim `BLOCKED` |
| **`DEFECT-P1-05`** | `rtl/core/rv10k_riscv_rvv_core.sv:92–97, 270–273` | Unknown opcodes (`32'hFFFF_FFFF`) fell through `CU_EXECUTE` without setting `exception_flag` or halting. | Lines 92–97 define `is_known_opcode` and lines 270–273 assert `exception_flag <= 1'b1; state_q <= CU_DONE;` when `!is_known_opcode`. | **Source Audit & C++ Model `PASS`**; Live SV Sim `BLOCKED` |
| **`DEFECT-P1-06` / `Commit #1 #3–#6`** | `rv10k_l1_mesi_cache.sv:45–158`, `rv10k_hbm3e_36gb_ctrl_ecc.sv:35–101`, `rv10k_250core_tile_cluster.sv:125–162` | Commit #1 baseline had hardcoded `imem_instr_in = 32'h0200_00D7`, L1 refill priority masking (`if (core_req_valid) ... else if (mem_rsp_valid)`), blind free-running `rr_ptr` arbiter, stateless HBM3E controller returning `req_wdata ^ calc_ecc`, and 16-bit CXL mesh address truncation. | Repaired across active `rtl/`: 3-state L1 cache FSM with latched `miss_set_q`/`miss_tag_q`/`miss_rd_q`, 4,096-line `mem_array`/`ecc_array` in HBM3E controller, work-conserving round-robin NoC arbiter with `cluster_noc_req_id`/`rsp_id`, and full 1,024-bit `mesh_flit_wdata` routing. | **Source Audit & C++ Model `PASS`**; Live SV Sim `BLOCKED` |
| **`DEFECT-P3-01`** | `rtl/include/rv10k_pkg.sv:13–14,65` & `rtl/include/x10000_pkg.sv:13–14,65` | Both files declared `package rv10k_pkg;` without include guards, causing duplicate package errors if both files were compiled together. | Wrapped both files in `` `ifndef RV10K_PKG_SV `` / `` `define RV10K_PKG_SV `` / `` `endif ``. | **Static Lint `PASS`** (`x10000_sv_linter.py` exit `0`) |
| **`DEFECT-P3-02` & `DEFECT-P3-03`** | `Makefile:26–43, 80–139` | Pre-fix `Makefile` omitted `rv10k_hbm3e_36gb_ctrl_ecc.sv` and `rv10k_cxl3_hdm_directory.sv` from `iverilog-sim`, compiled uninstantiated alias `x10000_gpu_cu.sv` into testbench targets without `-s <top>`, and lacked recipes for 13 testbenches. | Defined closed topological source sets (`SV_PKG_SRCS`, `SV_CORE_SRCS`, `SV_MEM_SRCS`, `SV_CLUSTER_SRCS`, `SV_TOP_10BOARD_SRCS`, `SV_ETH100G_SRCS`) and added explicit `-s <top>` / `--top-module <top>` rules for all 16 testbenches and 3 design tops. | **Static Closure Lint `PASS`** (`19/19` targets verified) |
| **`DEFECT-P3-04`** | `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv:53,141` & `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv:93` | Mixed-case port name `kernel_launch_Pulse_o` violated lowercase `snake_case` convention. | Normalized to `kernel_launch_pulse_o` in module declaration, continuous assignment, and testbench instantiation. | **Static Lint & C++ Model `PASS`** |
| **`DEFECT-P5-01`** | `rtl/include/rv10k_pkg.sv:30`, `rtl/core/rv10k_riscv_rvv_core.sv:93,110,302–304`, `rtl/tb/tb_x10000_phase2_core.sv:110` | `tb_x10000_phase2_core.sv:110` issues standard RISC-V `FENCE` (`32'h0FF0_000F`, opcode `7'b0001111`), which was missing from `riscv_opcode_e` and `is_known_opcode` in pre-fix `rv10k_riscv_rvv_core.sv`, causing `exception_flag <= 1'b1` instead of `barrier_wait <= 1'b1`. | Added `OPC_MISC_MEM = 7'b0001111` to `rv10k_pkg.sv:30`, included `(opcode == OPC_MISC_MEM)` in `is_known_opcode` (`line 93`), defined `wire is_fence = execute_fire && (opcode == OPC_MISC_MEM);` (`line 110`), and added `else if (is_fence) state_q <= CU_BARRIER;` (`lines 302–304`). | **Source Audit & C++ Model `PASS`** (`x10000_phase2_3_rtl_verifier` Test 6); Live SV Sim `BLOCKED` |
| **`DEFECT-P5-02`** | `rtl/cluster/rv10k_250core_tile_cluster.sv:68–70`, `rtl/tb/tb_x10000_phase3_cluster_2_4.sv:130–131,160`, `rtl/tb/tb_x10000_multi_cu_cluster.sv:79–80,99` | Each core indexes `base + (mhartid << 7)` (`128 B` = 1 cacheline/core). For 4 cores (`cu = 0..3`), `Base A = 0x100` (lines `2..5`), `Base B = 0x200` (lines `4..7`), and `Base C = 0x300` (lines `6..9`) overlapped, causing `A[2..3]` to overwrite `B[0..1]`. | Updated cluster ROM (`lines 68–70`) and testbenches to non-overlapping bases `Base A = 0x100` (`lines 2+cu`), `Base B = 0x300` (`lines 6+cu`), and `Base C = 0x500` (`lines 10+cu`). | **Source Audit & C++ Model `PASS`** (`x10000_phase2_3_rtl_verifier` Test 7); Live SV Sim `BLOCKED` |

---

## 7. Complete Summary of What Compiled, What Ran, What Passed/Failed, and What Remains Blocked

### 7.1 Actual SystemVerilog RTL Modules & Testbenches (`31` Active `.sv` Files)
- **Compiled or Simulated by a Genuine HDL Compiler/Simulator (`iverilog`, `vvp`, `verilator`, `yosys`)**: **`0` modules compiled / `0` testbenches simulated (`BLOCKED`)** because no HDL simulator or synthesis binary is installed in the sandbox (`exit 127`) and package installation is blocked (`exit 100`).
- **Statically Verified by `python3 sim_reports/x10000_sv_linter.py` (`exit 0`)**: **`31 / 31` `.sv` files (`2` package headers, `13` design modules, `16` testbenches; `19 / 19` explicit top targets)** passed syntax structure, include-guard, case-sensitive port-binding, defect-regression, and topological dependency-closure verification with **`0` errors**.
- **Statically Analyzed by `python3 sim_reports/x10000_synth_feasibility_audit.py` (`exit 0`)**: **`13 / 13` design modules** analyzed for flip-flop bits, array bits, latch inference (`0` latches), SRAM reset hazards, single-cycle 64-bit divider timing hazards, and missing CDC FIFOs.

### 7.2 Host C++17 & C11 Software Reference Models (Compiled & Executed via `g++` / `gcc` — NOT RTL Simulation)
All 5 host software binaries compiled with `0` warnings/errors (`exit 0`) and passed all assertions (`exit 0`):
1. `./sim_reports/reproduce_baseline_defects` (`exit 0`): Reproduces all 6 Commit #1 baseline defects (`PASS` — C++17 software model).
2. `./sim_reports/x10000_phase2_3_rtl_verifier` (`exit 0`): Reproduces pre-fix failures and verifies post-fix behavior across all 8 Phase 1–5 checks (`DEFECT-P1-01`..`P1-05`, `DEFECT-P5-01`, `DEFECT-P5-02`, `DEFECT-P3-04` / ETH100G DMA mirror) (`PASS` — C++17 software model + static RTL source inspector).
3. `./sim_reports/x10000_cycle_accurate_rtl_sim` (`exit 0`): Passes all 8 single-CU, 4-CU cluster, and 10-board CXL coherency software reference suites (`PASS` — C++17 software reference model).
4. `./firmware_driver/rv10k_self_test_bin` (`exit 0`): Passes 10-board BMC/retimer/CXL host firmware self-test (`PASS` — C11 software model).
5. `./firmware_driver/rv10k_eth100g_runtime_test` (`exit 0`): Passes 10-board `X10K-ETH` discovery, DMA write with Hamming(72,64) SEC-DED ECC, injected FCS CRC-32 error + NACK recovery, kernel launch/IRQ, and 640-float DMA readback (`PASS` — C11 software model).

### 7.3 Remaining Risks & Next Three Engineering Actions
1. **Run Live HDL Lint, Elaboration, and Event-Driven Simulation in a Tool-Equipped Environment**: Execute `make verilator-lint` and `make iverilog-sim` on a host with `verilator >= 5.0` and `iverilog >= 12.0` to run all 16 SystemVerilog testbenches (including `tb_rv10k_eth100g_mac_pcs_dma_corrected.sv`).
2. **Complete `rv10k_eth100g_mac_pcs_dma.sv` Physical/CDC/CRC/Ring-DMA Logic**:
   - Add dual-clock asynchronous gray-coded CDC FIFOs and pulse synchronizers between `clk_eth_390m625` and `clk_core_2g85` (currently unused at line 8).
   - Wire `step_crc32` (lines 100–110) into the RX frame validator, implement `X10K_PKT_CSR_WRITE`/`X10K_PKT_CSR_READ` (`0x03`/`0x04`), hold `ETH_TX_RSP` until `qsfp28_tx_ready_i` is high, and connect an actual RX FIFO occupancy counter to `csr_rx_fifo_occ` so `pfc_xoff_tx_o` functions.
3. **Resolve ASIC Synthesis & 2.4 GHz Timing Blockers**: Remove `data_ram` (`rv10k_l1_mesi_cache.sv:72`) and `vrf_v` (`rv10k_riscv_rvv_core.sv:239`) from asynchronous reset loops so SRAM macros infer cleanly, and replace the single-cycle 64-bit combinational `/` and `%` in `rv10k_riscv_alu_fpu.sv:29–31` with a multi-cycle iterative divider.

---

## 8. Exact Commands Executed & Exit Codes

```bash
# 1. Run full verification runner and regenerate sim_reports/verification_report.json
python3 sim_reports/run_cluster_verification.py                  # Exit Code: 0

# 2. Run Makefile build & verification suite
make clean && make all                                           # Exit Code: 0
make verify                                                      # Exit Code: 0

# 3. Individual static audit & software reference model commands
python3 sim_reports/x10000_sv_linter.py                          # Exit Code: 0 (31 SV files, 29 modules, 19 targets PASS)
python3 sim_reports/x10000_synth_feasibility_audit.py            # Exit Code: 0 (13 design modules audited)
python3 sim_reports/x10000_pcb_eth100g_audit.py                  # Exit Code: 0 (pcb_node_01_eth100g_ref.kicad_pcb PASS)
./sim_reports/reproduce_baseline_defects                         # Exit Code: 0 (C++17 software model)
./sim_reports/x10000_phase2_3_rtl_verifier                       # Exit Code: 0 (8/8 PASS — C++17 software model)
./sim_reports/x10000_cycle_accurate_rtl_sim                      # Exit Code: 0 (8/8 PASS — C++17 software model)
./firmware_driver/rv10k_self_test_bin                            # Exit Code: 0 (C11 software model)
./firmware_driver/rv10k_eth100g_runtime_test                     # Exit Code: 0 (C11 software model)

# 4. Genuine HDL / EDA tool targets (honestly report BLOCKED with Exit Code 2 when binaries are absent)
make verilator-lint                                              # Exit Code: 2 (BLOCKED: verilator not found, exit 127)
make iverilog-sim                                                # Exit Code: 2 (BLOCKED: iverilog not found, exit 127)
make yosys-synth                                                 # Exit Code: 2 (BLOCKED: yosys not found, exit 127)
make kicad-drc                                                   # Exit Code: 2 (BLOCKED: kicad-cli not found, exit 127)
```
