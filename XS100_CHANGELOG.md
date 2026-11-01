# XS100 Compute & Accelerator Platform — Engineering Changelog

## Version `v1.1` (Autonomous Deep Audit & Bug-Fix Pass on `da4bc94` Baseline)

All active SystemVerilog RTL modules (`rtl/`), testbenches (`rtl/tb/`), C++17 cycle-accurate simulation models (`sim_reports/`), C11 host firmware/runtime drivers (`firmware_driver/`), ASIC SDC timing constraints (`asic_constraints_and_sim/`), and KiCad PCB rules (`pcb_cad/`) were audited line-by-line and repaired with zero breaking changes to module interfaces or file paths.

### 1. SystemVerilog RTL & Hardware Fixes (`rtl/`)
* **`rtl/core/rv10k_riscv_alu_fpu.sv` (RV64M Signed Division Overflow & Upper-Multiply Completion)**:
  * Added explicit RISC-V RV64M signed division overflow guard (`div_signed_ovf`: `rs1_data == 64'h8000_0000_0000_0000 && rs2_data == 64'hFFFF_FFFF_FFFF_FFFF`) so `DIV(-2^63, -1)` returns `64'h8000_0000_0000_0000` (`-2^63`) and `REM(-2^63, -1)` returns `64'd0` while isolating `md_b = 64'd1` to prevent simulator SIGFPE/overflow traps.
  * Implemented full 128-bit upper-half multiply operations `MULH` (`3'b001`, signed × signed), `MULHSU` (`3'b010`, signed × unsigned), and `MULHU` (`3'b011`, unsigned × unsigned).
* **`rtl/core/rv10k_rvv_1024b_tensor_unit.sv` (Masked `VMSLT.VV` Predication Preservation)**:
  * Updated `VMSLT.VV` (`vec_funct3 == 3'b101`) to honor `vec_masked` (`vm=0`) so masked-off SIMT lanes preserve their prior `vec_lane_mask[lane]` bit rather than overwriting all 32 mask bits unconditionally.
* **`rtl/core/rv10k_l1_mesi_cache.sv` (In-Flight Miss Snoop Race Protection)**:
  * Added `miss_snoop_hit_q` tracking (`snoop_inflight`) when a hardware back-invalidation snoop (`snoop_inv_valid`) hits the set/tag of an in-flight miss during `ST_MEM_REQ` or `ST_WAIT_RSP` (or on the refill cycle itself). The refilled data is still delivered to the waiting load instruction, but `mesi_ram[miss_set_q]` remains `2'b00` (`MESI_I`) so a stale cache line is never allocated over a concurrent invalidation.
* **`rtl/core/rv10k_riscv_rvv_core.sv` & `rtl/core/x10000_gpu_cu.sv` (Full RV64I Scalar Load Widths & Watchdog Reset)**:
  * Added `latched_load_funct3` and `latched_load_byte_ofs` (`lsu_addr[2:0]`) to support full RV64I sub-dword/dword scalar loads (`LB`, `LH`, `LW`, `LD`, `LBU`, `LHU`) alongside 1,024-bit vector loads (`VLE32.V`), while resetting `mem_wait_cnt_q <= 9'd0` in `CU_DONE`. Kept `rv10k_riscv_rvv_core.sv` and `x10000_gpu_cu.sv` 100% synchronized.
* **`rtl/cluster/rv10k_250core_tile_cluster.sv` (Accurate Multi-Core Active Lane Telemetry)**:
  * Replaced `core_lanes[0] * ACTIVE_CORES` with an exact combinational summation `total_lanes_comb` across all `0 .. ACTIVE_CORES-1` cores.
* **`rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv` (4-State `'x` Sanitization on Partial Writes & Backdoor Reads)**:
  * Added per-line `ecc_valid_q` tracking and sanitized unwritten 4-state `'x` doublewords during sub-line write merges (`req_wstrb != 16'hFFFF`) so partial writes (such as 512-bit 100GbE DMA writes or 64-bit `SD` stores to unwritten lines) and backdoor-initialized testbench reads never propagate `'x` into `mem_array`, `ecc_array`, or `inline_ecc_code`.
* **`rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` & `rtl/soc/rv10k_riscv_1k_node_soc.sv` (Multi-Clock DMA Handshake & Unified L1 Snoop Broadcast)**:
  * Added `parameter bit SINGLE_SHOT_CORE_DMA = 1'b0` to `rv10k_eth100g_mac_pcs_dma.sv` (default `1'b0` so standalone unit testbenches `tb_rv10k_eth100g_mac_pcs_dma*.sv` sampling `dma_req_valid_o` on `posedge clk_eth_390m625` never miss the request pulse, and set `.SINGLE_SHOT_CORE_DMA(1'b1)` in `rv10k_riscv_1k_node_soc.sv` so the faster 2.85 GHz SoC arbiter issues at most one request per DMA packet).
  * Expanded `rv10k_riscv_1k_node_soc.sv` hardware L1 snoop invalidation (`soc_snoop_valid` / `soc_snoop_addr`) to broadcast snoops across all local clusters when an incoming remote board write (`accept_remote_req && fabric_rx_req_we_i`) or 100GbE DMA write (`dma_wins && eth_dma_req_we`) modifies local HBM3E memory.

### 2. SystemVerilog Testbenches, C/C++ Models, Firmware & CAD Fixes
* **`rtl/tb/tb_xs100_compute_mem_integration.sv`, `rtl/tb/tb_x10000_single_cu.sv` & `rtl/tb/tb_rv10k_riscv_alu_fpu.sv`**:
  * Corrected Suite 4b in `tb_xs100_compute_mem_integration.sv` to assert `mesi_ram[12] === 2'b11` (`MESI_M`) after Kernel 1's `sd x8, 16(x3)` hit on Set 12, and added Suite 4c/6c verifying that a 100GbE DMA write to `0x600` snoop-invalidates Set 12 back to `2'b00` (`MESI_I`).
  * Initialized all `imem_rom[0..63]` entries to NOP (`32'h0000_0013`) in `tb_x10000_single_cu.sv`.
  * Added RV64M signed `DIV`/`REM` overflow (`-2^63 / -1`) and `MULHU` assertions to `tb_rv10k_riscv_alu_fpu.sv`.
* **`sim_reports/x10000_cycle_accurate_rtl_sim.cpp`**:
  * Synchronized `GpuComputeUnitRtl`, `L1MesiCacheRtl`, and `Hbm3eCtrlRtl` with the repaired RTL (`SRA`/`SRAI`, `SLTU`/`SLTIU`, `LUI`, `AUIPC`, `FENCE`, `DIV`/`REM` overflow guard, sub-line 64-bit scalar loads `latched_load_word_idx`, 16-doubleword write strobes `wstrb[15:0]`, and `miss_snoop_hit_q`).
* **`firmware_driver/rv10k_cxl3_unified_driver.c`, `rv10k_hardware_self_test.c` & `Makefile`**:
  * Implemented `rv10k_dispatch_rvv_gemm_10k()` (declared in `rv10k_tensor_runtime.h`) and `rv10k_cxl3_decode_node_id()` in `rv10k_cxl3_unified_driver.c`, exercised them in `rv10k_hardware_self_test.c`, and enabled `-Werror` in `firmware_driver/Makefile`.
* **`asic_constraints_and_sim/rv10k_riscv_n3e_timing.sdc`, `pcb_cad/rv10k_riscv_node.kicad_pro` & `pcb_cad/rv10k_riscv_node_rules.kicad_dru`**:
  * Added `clk_eth_390m625`, `clk_core_2g85`, and `set_clock_groups -asynchronous` CDC constraints to `rv10k_riscv_n3e_timing.sdc`.
  * Aligned `min_track_width` and `min_clearance` (`0.080mm`) in `rv10k_riscv_node.kicad_pro` and added the `ETH100G_QSFP28_100Ohm_Diff_Pairs` (`0.088mm` opt) rule to `rv10k_riscv_node_rules.kicad_dru`.
