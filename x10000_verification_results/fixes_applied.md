# XS100 Compute & Accelerator Platform — File-by-File Engineering Change Log

## Summary of Scope
This change log records every file added, modified, or removed across the baseline `x10000_all_in_one_verified_package (1).zip` (`270` files) and the XS100 engineering upgrades (`263` total files in `XS100_development_package_v1.zip`: `270` baseline files minus `14` purged fake stand-in logs plus `7` new/updated XS100 files).

## 1. SystemVerilog Packages & Design RTL Modified (11 Files)

| File Path | Action | Detailed Engineering Changes |
| :--- | :--- | :--- |
| `rtl/include/rv10k_pkg.sv` | Modified | Added `XS100_MEM_TIMEOUT_CYCLES = 256`, `XS100_DMA_MASTER_ID = 10'h3FF`, and `xs100_mem_status_e` (`MEM_RSP_OK`, `MEM_RSP_ERR_OOB`, `MEM_RSP_ERR_ECC_DED`, `MEM_RSP_ERR_TIMEOUT`) while preserving `package rv10k_pkg;` and `` `ifndef RV10K_PKG_SV `` guards. |
| `rtl/include/x10000_pkg.sv` | Modified | Synchronized compatibility package header with `rv10k_pkg.sv`. |
| `rtl/core/rv10k_l1_mesi_cache.sv` | Modified | (1) Added `mem_rsp_err` and `core_rsp_err`; decoupled `if (mem_rsp_err)` from `if (mem_rsp_valid)` in `ST_WAIT_RSP` so downstream faults always abort allocation and return to `ST_IDLE`. (2) Added `core_req_abort` so 256-cycle core watchdog timeouts cleanly reset the L1 FSM to `ST_IDLE`. (3) Added 16-doubleword sub-line write strobe (`core_req_wstrb[15:0]`, `mem_req_wstrb[15:0]`) and portable SRAM attributes (`ram_style = "block"`, `syn_ramstyle = "block_ram"`). |
| `rtl/core/rv10k_riscv_alu_fpu.sv` | Modified | Added configurable multi-stage pipelined MULDIV parameter (`MULDIV_LATENCY = 1` default for unit TB compatibility; `MULDIV_LATENCY = 4` for multi-GHz ASIC timing closure) and operand isolation (`md_a`, `md_b`) when `!is_muldiv`. |
| `rtl/core/rv10k_riscv_rvv_core.sv` | Modified | (1) Wired `l1_rsp_err` and 256-cycle watchdog (`mem_wait_cnt_q`, `mem_timeout_fault -> core_req_abort`). (2) Added sub-line 64-bit scalar load indexing (`latched_load_word_idx = lsu_addr[6:3]`) and 16-doubleword scalar store write strobe (`core_req_wstrb = (16'h0001 << lsu_addr[6:3])` for `SD`, `16'hFFFF` for `VSE32.V`). |
| `rtl/core/x10000_gpu_cu.sv` | Modified | Synchronized legacy compute unit alias module with `rv10k_riscv_rvv_core.sv` (`mem_rsp_err`, `mem_timeout_fault`, `core_req_abort`, `mem_req_wstrb`, and sub-line scalar `LD`/`SD`). |
| `rtl/cluster/rv10k_250core_tile_cluster.sv` | Modified | (1) Added `cluster_noc_rsp_err` unicast routing, `cluster_noc_req_wstrb[15:0]` propagation, and `cluster_any_exception` output (OR-reduction of `core_exc`). (2) Updated workgroup barrier release to `&(core_barrier OR core_done)` so faulted/halted cores never deadlock active peers. (3) Added built-in integration test kernels (`Kernels 1..4` at PC `0x40`, `0x60`, `0xA0`, `0xB0`, including non-destructive sub-line `SD` at `0x40`) alongside default `Kernel 0` (`0x00`). |
| `rtl/interconnect/rv10k_cxl3_hdm_directory.sv` | Modified | Added `GLOBAL_MAX_BYTES = 40'h55_0000_0000` (`340 GB`) boundary check (`global_oob` routed to local OOB offset `36'h8_8000_0000`) and propagated `req_wstrb[15:0]` to `hbm_wstrb` and `mesh_flit_wstrb`. |
| `rtl/interconnect/rv10k_gb300_copper_mesh_router.sv` | Modified | Propagated 16-doubleword write strobe (`flit_wstrb_in[15:0] -> flit_wstrb_out[15:0]`) alongside 1,024-bit flit payloads. |
| `rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv` | Modified | (1) Added `req_wstrb[15:0]` byte/dword merge logic on writes so partial-line scalar stores (`SD`) update only the addressed 64-bit word and recompute inline SEC-DED parity across the merged 1,024-bit line. (2) Asserted `rsp_valid <= 1'b1` alongside `addr_error <= 1'b1` on `!in_usable_range`. (3) Added portable `ram_style = "ultra"` / `syn_ramstyle = "block_ram"` attributes. |
| `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv` | Modified | (1) Gated `pcs_block_lock_q` on `pcs_sh_lock_cnt_q >= 4'd1`. (2) Qualified 64-bit `core_pc_init_sync_q` capture on `if (core_launch_edge)` and routed to `kernel_pc_init_o`. (3) Implemented true binary-to-Gray conversion `(cdc_bin_next >> 1) ^ cdc_bin_next`. (4) Added sequence-locked cross-domain DMA handshake (`eth_dma_req_seq_q`, `core_dma_ack_seq_q`, `core_dma_rsp_seq_q`) and strict `msg_type` (`0x01..0x0B`) + CRC-32 validation. |
| `rtl/soc/rv10k_riscv_1k_node_soc.sv` | Modified | (1) Implemented fair alternating-priority cluster-vs-DMA arbitration (`dma_wins` vs. `cl_wins` with `dma_prio_q` and `soc_req_pipe_ready`). (2) Separated DMA (`10'h3FF`) vs. cluster responses. (3) Removed fake address-replication loopback and wired full cross-board coherent fabric request/response ports (`fabric_req_*`, `fabric_rx_req_*`, `fabric_tx_rsp_*`, `fabric_rx_rsp_*`) with `wstrb[15:0]` and a 4-entry Remote Response FIFO (`rem_rsp_fifo`). |
| `rtl/top/rv10k_10board_cluster_top.sv` | Modified | Parameterized `NUM_BOARDS = 10`, `CLUSTERS_PER_BOARD = 4`, `CORES_PER_CLUSTER = 250`; wired the full any-to-any coherent backplane request/response crossbar (including `wstrb[15:0]` and `unroutable_rsp_q` fault return for `dest_node >= NUM_BOARDS`). |

## 2. SystemVerilog Testbenches Added & Modified (2 Files)

| File Path | Action | Detailed Engineering Changes |
| :--- | :--- | :--- |
| `rtl/tb/tb_xs100_compute_mem_integration.sv` | Added & Upgraded | Instantiates the **real `rv10k_10board_cluster_top #(.NUM_BOARDS(2), .CLUSTERS_PER_BOARD(2), .CORES_PER_CLUSTER(2))` DUT** with zero testbench arbitration glue and verifies 13 suites including non-destructive sub-line scalar `SD` (`wstrb[15:0]`), sub-line scalar `LD`, L1 cache hit/miss, `FENCE`/`ECALL` barriers, 100GbE local & remote DMA write/readback, concurrent cluster+DMA arbitration, cross-board remote read returning Node 1's actual HBM data & ID, concurrent local+remote read completion (`rem_rsp_fifo`), `SEC`/`DED` ECC, global/node OOB faults, 256-cycle watchdog + L1 `core_req_abort` recovery, and mid-transaction reset recovery. |
| `rtl/tb/tb_rv10k_l1_mesi_cache.sv` | Modified | Added unit tests for downstream backpressure, 1-cycle hit after refill, snoop invalidation, decoupled `mem_rsp_err=1` fault rejection, and `core_req_abort=1` watchdog recovery. |

## 3. Build Scripts, PCB Layout, Static Checkers & C++ Verifiers Modified (6 Files)

| File Path | Action | Detailed Engineering Changes |
| :--- | :--- | :--- |
| `Makefile` | Modified | Fixed all 9 incorrect `vvp sim_reports/tb_*.sv` invocations in `iverilog-sim` to `vvp sim_reports/tb_*.vvp` and updated `tb_xs100_compute_mem_integration` to use `$(SV_TOP_10BOARD_SRCS)`. |
| `pcb_cad/boards/pcb_node_01_eth100g_ref.kicad_pcb` | Modified | Added full 64-net 100-Ohm differential trace routing (`64` segments on `L3_SIG1`/`L14_SIG4`), `32` ground-return stitching vias (`0.45 mm` pad / `0.20 mm` drill), and `4` continuous power/ground copper planes (`GND`, `VDD_CORE_0V75`, `VDDQ_HBM_1V1`, `VDD_ETH_3V3`), while preserving `pcb_node_01..10.kicad_pcb` untouched. |
| `sim_reports/x10000_pcb_eth100g_audit.py` | Modified | Upgraded to perform geometric width/clearance (`>= 0.080 mm`), via drill/pad, copper zone, and 64-net routing verification in the sandbox. |
| `sim_reports/x10000_sv_linter.py` | Modified | Verifies all 32 `.sv` files, 20 top targets, all 17 `Makefile` `iverilog-sim` `.vvp` invocations, real `rv10k_10board_cluster_top` DUT usage in `tb_xs100_compute_mem_integration.sv`, `core_req_abort`, `wstrb[15:0]`, and `rem_fifo_cnt_q`. |
| `sim_reports/x10000_synth_feasibility_audit.py` | Modified | Audits all 13 design RTL modules (`x10000_gpu_cu` included) for synthesizable constructs and SRAM macro attributes. |
| `sim_reports/x10000_phase2_3_rtl_verifier.cpp` | Modified | Verifies all 10 C++ model & static RTL suites including sub-line `SD` `wstrb[15:0]`, `core_req_abort`, `rem_fifo_cnt_q`, `fabric_tx_rsp_valid_o`, and Gray-code/toggle CDC. |
| `sim_reports/run_cluster_verification.py` | Modified | Orchestrates all genuine sandbox build, static lint, geometric PCB audit, and C/C++ model verification suites and updates `testbench_execution_matrix.csv` and `verification_report.json`. |
