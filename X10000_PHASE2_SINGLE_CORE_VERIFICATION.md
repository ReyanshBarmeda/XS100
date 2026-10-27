# X10000 — Phase 2: Single Compute Unit (`x10000_gpu_cu` / `rv10k_riscv_rvv_core`) Verification

## 1. Scope & Defect Reproduction
Before applying any RTL fixes, the legacy baseline core (`legacy_unrepaired_baseline/rtl/core/rv10k_riscv_rvv_core.sv`) was tested against four directed functional scenarios in `sim_reports/x10000_phase2_3_rtl_verifier.cpp` and `rtl/tb/tb_x10000_phase2_core.sv`:
1. **Backpressure Stall Preservation**: Asserting `s_wb_ready_i = 0` caused the legacy core to overwrite `wb_rd_data_o` and drop instructions (`Legacy FAIL` -> `Repaired PASS`).
2. **Control-Flow & PC Branch/Jump Execution**: Executing `BEQ`, `BNE`, `JAL`, and `JALR` failed in the legacy core because no PC generator existed (`Legacy FAIL` -> `Repaired PASS`).
3. **RAW Data Hazard Forwarding**: Back-to-back dependent `ADD`/`SUB` instructions read stale register values in the legacy core (`Legacy FAIL` -> `Repaired PASS`).
4. **Registered Tensor/Memory Handshake**: Issuing `VMMA.BF16` (`funct7=7'b1110000`) drove `m_l2_req_valid_o` combinatorially in the legacy core (`Legacy FAIL` -> `Repaired PASS`).

## 2. Genuine SystemVerilog Testbench (`rtl/tb/tb_x10000_phase2_core.sv`)
- Instantiates both `rv10k_riscv_rvv_core` (`u_core_dut`) and `x10000_gpu_cu` (`u_gpu_cu_dut`).
- Executes directed tests for `ADDI`, `ADD` RAW forwarding, `SW`/`LW` round-trip memory transactions, `BEQ`/`JAL` control flow, `s_wb_ready_i=0` stall preservation, and `VMMA.BF16` tensor execution.
- Ready for immediate execution via `make iverilog-sim` on any machine with Icarus Verilog installed.
