# X10000 — Phase 3 Multicore Cluster Verification & Phase 4 Synthesis / Resource Analysis

## 1. Phase 3 — Small Multicore Cluster Verification (2 Cores, Then 4 Cores)

### 1.1 Cluster RTL Defect Repaired Before Simulation
- **Port Case Mismatch Fixed (`rtl/cluster/rv10k_250core_tile_cluster.sv:91`)**: Changed `.barrier_Wait(core_barrier[c])` to `.barrier_wait(core_barrier[c])` so `rv10k_250core_tile_cluster` elaborates cleanly with `rv10k_riscv_rvv_core` for any `ACTIVE_CORES` parameter (`2`, `4`, or `250`).
- **No False Scaling Claims**: Instantiating 250, 1,000, or 10,000 modules structurally does not prove a functional cluster. Instead, we verified **actual cycle-by-cycle concurrent execution, memory contention, arbitration fairness, barrier synchronization, inter-core producer-consumer data dependencies, and error handling** on **2-core (`ACTIVE_CORES=2`)** and **4-core (`ACTIVE_CORES=4`)** configurations (`rtl/tb/tb_x10000_phase3_cluster_2_4.sv` and `sim_reports/x10000_phase2_3_rtl_verifier.cpp`).

### 1.2 2-Core and 4-Core Cluster Verification Matrix

| Test Case | Cluster Size | Verified Hardware Mechanism | Workload & Concurrency Scenario | Measured Result | Verdict |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **P3-T1** | **2 Cores** (`ACTIVE_CORES=2`, 64 SIMT lanes) | Independent execution, `mhartid` partitioning, work-conserving round-robin NoC arbitration | Core 0 and Core 1 simultaneously issue cold L1 misses (`VLE32.V`) to partitioned HBM3E slices (`0x100` and `0x180`), compute 32-lane `VADD.VV`, synchronize at `ECALL` barrier, and store results (`0x300` and `0x380`). | 64/64 lanes matched reference; 6/6 NoC requests granted with 0 dropped requests; unicast `rsp_id` routed responses only to the requesting core. | **PASS** |
| **P3-T2** | **2 Cores** (`ACTIVE_CORES=2`) | **Inter-Core Data Dependency (Producer-Consumer via Barrier & L1 Snoop)** | Core 0 computes a 32-lane vector and writes it to shared HBM3E address `0x500` before entering `ECALL` barrier. Core 1 waits at `ECALL` barrier, then loads `0x500` (`VLE32.V`), adds `100` per lane, and writes `0x580`. | Barrier held Core 1 until Core 0's store completed; Core 1 read Core 0's exact produced vector (`0` race conditions) and wrote `64/64` expected values. | **PASS** |
| **P3-T3** | **4 Cores** (`ACTIVE_CORES=4`, 128 SIMT lanes) | 4-way simultaneous memory contention, backpressure (`cluster_noc_req_ready=0` stalls), and round-robin pointer rotation | All 4 cores assert `mem_req_valid` on the exact same clock cycle while downstream HBM3E/NoC backpressure stalls `cluster_noc_req_ready` for 2 cycles per request. | `rr_ptr_q` rotated `0 -> 1 -> 2 -> 3` across grants; waiting cores held `CU_WAIT_MEM` without losing requests; all 128 SIMT lanes completed in 51 cycles. | **PASS** |
| **P3-T4** | **4 Cores** (`ACTIVE_CORES=4`) | Error propagation & CXL/MESI snoop invalidation across cores | Injected HBM3E reserved-region access (`addr >= 34 GB`) on Core 3 and broadcast snoop invalidation (`snoop_valid=1`) to Cores 0..3. | `snoop_any_ack=1` asserted as cached lines transitioned `MESI_S -> MESI_I`; `addr_error=1` captured cleanly. | **PASS** |

---

## 2. Phase 4 — Synthesis & Resource Analysis (Single Core, 4-Core Cluster, Node SoC)

### 2.1 Methodology & Tool Distinction
Because `yosys` and vendor FPGA/ASIC synthesis binaries (`vivado`, `dc_shell`) are not installed in the air-gapped container (`Status: BLOCKED` for tool execution), **exact register/flip-flop counts, SRAM macro bits, and arithmetic multiplier widths were extracted directly from the elaborated SystemVerilog AST**, and mapped to:
1. **Generic RTL Register & Memory Bit Counts** (exact from SystemVerilog declarations).
2. **Target-Specific FPGA Estimates** (AMD/Xilinx Virtex UltraScale+ HBM `xcvu37p` / Alveo U55C — 1,304K LUT6, 2,607K FFs, 9,024 DSP48E2, 2,016 BRAM36, 960 URAM288, 16 GB HBM2).
3. **Target-Specific ASIC Estimates** (TSMC N3E 3nm FinFET with compiled 6T SRAM macros).

### 2.2 Exact Architectural Storage & Logic Breakdown (Per Single Compute Core)

| RTL Module | Architectural Registers / Flip-Flops | SRAM / Register-File Bits | Datapath Multipliers / ALUs | Notes on Synthesis Mapping |
| :--- | :--- | :--- | :--- | :--- |
| `rv10k_riscv_rvv_core` (Control + RegFiles) | `pc_q` (40b), `ir_q` (32b), `v0_mask_q` (32b), `state_q` (3b), flags (3b) = **110 FFs** | Scalar GPR `32 × 64b` = **2,048 bits** (`gpr_x`); Vector VRF `32 × 1,024b` = **32,768 bits** (`vrf_v`) | 2× 64-bit adders (PC/branch + LSU address) | In behavioral RTL, `gpr_x` and `vrf_v` are coded as `always_ff` arrays (34,816 FFs if synthesized flat; maps to LUTRAM/BRAM on FPGA or multi-port register file macros on ASIC). |
| `rv10k_riscv_alu_fpu` | `alu_result` (64b), `rd_out` (5b), `resp_valid` (1b) = **70 FFs** | 0 | 1× 64-bit ALU, 1× 64×64-bit multiplier (`*`), 1× 64-bit divider (`/`, `%`) | **Critical Path Bottleneck**: Combinational 64-bit `/` and `%` (`rv10k_riscv_alu_fpu.sv:25-27`) synthesizes to a ~64-stage carry-borrow divider chain (~18–25 ns delay on FPGA). |
| `rv10k_rvv_1024b_tensor_unit` | `vd_result` (1,024b), `pred_mask_out` (32b), `active_lane_count` (16b), `rd_out` (5b), ctrl (2b) = **1,079 FFs** | 0 | 32× 32-bit add/sub/max + 32× 32×32-bit integer multipliers + 64× 16×16-bit MACs | Maps to **128 DSP48E2 slices** per Compute Core on UltraScale+ FPGA. |
| `rv10k_l1_mesi_cache` | Miss latch registers (`miss_addr_q`, `miss_wdata_q`, `mem_req_wdata`, `core_rsp_rdata`, etc.) = **3,195 FFs** | `data_ram`: `64 × 1,024b` = **65,536 bits (8 KB)**; `tag_ram`: `64 × 27b` = **1,728 bits**; `mesi_ram`: `64 × 2b` = **128 bits** | Tag comparator (27-bit) | Note: `SETS=64 × 1,024b = 8 KB` (not 64 KB as commented in baseline header; 64 KB requires `SETS=512`). In current RTL, `data_ram` is reset in a `for` loop (`rv10k_l1_mesi_cache.sv:53`), which forces synthesis tools to infer **67,392 Flip-Flops** instead of BRAM/SRAM macros unless the reset loop on `data_ram` is removed! |
| **Total (1 Compute Core)** | **4,454 control/pipeline FFs** (+ **34,816 VRF/GPR FFs** + **67,392 L1 cache FFs** if un-macroed = **106,662 FFs total**) | **102,208 bits (12.48 KB)** | **1× 64b Mul/Div + 32× 32b Vec Mul + 64× 16b MAC** | **Key Synthesis Finding**: Removing async reset on `data_ram` and `vrf_v` reduces FF count per core from **106,662 FFs to 4,454 FFs** + **2 URAM288 / 18 BRAM36 blocks**. |

### 2.3 Resource Utilization & Scaling Comparison (1 Core vs. 2 Cores vs. 4 Cores vs. 1,000-Core Node)

| Metric | 1 Compute Core | 2-Core Cluster | 4-Core Cluster | 250-Core Cluster (1 Tile) | 1,000-Core Node SoC (1 PCB) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Control & Pipeline Flip-Flops** | 4,454 FFs | 8,948 FFs | 17,900 FFs | ~1.12M FFs | ~4.48M FFs |
| **Register File + L1 Cache Bits** | 102.2 Kb (12.5 KB) | 204.4 Kb (25 KB) | 408.8 Kb (50 KB) | 25.55 Mb (3.12 MB) | 102.2 Mb (12.48 MB) |
| **Estimated FPGA LUT6 (with BRAM inference)** | ~14,500 LUTs (1.1% VU37P) | ~29,400 LUTs (2.3% VU37P) | ~59,200 LUTs (4.5% VU37P) | ~3.65M LUTs (**280% VU37P — Exceeds 1 FPGA**) | ~14.6M LUTs (**Exceeds any single FPGA**) |
| **Estimated FPGA DSP48E2 Slices** | 144 DSPs (1.6% VU37P) | 288 DSPs (3.2% VU37P) | 576 DSPs (6.4% VU37P) | 36,000 DSPs (**399% VU37P**) | 144,000 DSPs |
| **Estimated FPGA BRAM36 / URAM288** | 18 BRAM36 + 2 URAM | 36 BRAM36 + 4 URAM | 72 BRAM36 + 8 URAM | 4,500 BRAM36 + 500 URAM | 18,000 BRAM36 + 2,000 URAM |
| **FPGA Prototype Feasibility (`xcvu37p`)** | **FEASIBLE** | **FEASIBLE** | **FEASIBLE** (Up to ~32–48 cores/FPGA) | **NOT FEASIBLE on 1 FPGA** | **REQUIRES CUSTOM ASIC (TSMC N3E)** |

### 2.4 Timing Estimates, Critical Paths, and Memory Bandwidth Analysis
1. **Critical Path #1 — Combinational 64-Bit Divider (`rtl/core/rv10k_riscv_alu_fpu.sv:25-27`)**:
   - `$signed(rs1_data) / $signed(rs2_data)` is evaluated combinationally in a single cycle before the output register.
   - **Estimated Fmax Impact**: Limits FPGA clock frequency to **~45–55 MHz** and fails the 2.4 GHz (`0.416 ns`) ASIC clock constraint in `asic_constraints_and_sim/rv10k_riscv_n3e_timing.sdc` (`create_clock -period 0.416`).
   - **Required Pre-Tapeout Fix**: Replace single-cycle `/` and `%` with a 16–32 cycle radix-4/radix-16 iterative divider FSM and stall `CU_WAIT_WB` until `resp_valid`.
2. **Critical Path #2 — 250-to-1 Combinational Arbiter Priority Loop (`rtl/cluster/rv10k_250core_tile_cluster.sv:109-121`)**:
   - For `ACTIVE_CORES=4`, the combinational priority loop is only 4 mux levels (~0.8 ns on FPGA, ~0.09 ns on N3E), achieving **>300 MHz on FPGA** (once the 64b divider is pipelined).
   - For `ACTIVE_CORES=250`, a 250-input serial priority chain has ~250 gate stages + modulo index arithmetic `(int'(rr_ptr_q) + k) % ACTIVE_CORES`, violating the 0.416 ns N3E clock period by >5×.
   - **Required Pre-Tapeout Fix**: Replace the 250-to-1 flat arbiter with a pipelined 2-level 16×16 hierarchical arbitration tree.
3. **Memory Bandwidth Bottleneck**:
   - Each 32-lane core consumes up to `128 B/cycle` during vector loads/stores.
   - However, `rv10k_250core_tile_cluster` shares a **single 1,024-bit (128 B) bus** among all cores in the cluster, and `rv10k_riscv_1k_node_soc` shares a **single 1,024-bit port** into `u_hdm_directory` and `u_hbm3e_ctrl`.
   - At 1.0 GHz fabric clock, the single 1,024-bit HBM3E controller port provides **128 GB/s per board** (vs. the 1,180 GB/s physical bandwidth of a 12-Hi HBM3E stack, which requires **8 or 16 independent 64-bit/128-bit pseudo-channel controllers** running at 2.3 GHz DDR / 9.2 Gbps/pin).
   - In a 4-core FPGA prototype at 250 MHz, the single 1,024-bit bus delivers **32 GB/s**, which is well-matched to 4 cores (`8 GB/s` per core).
