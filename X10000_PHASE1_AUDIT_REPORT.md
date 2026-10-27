# X10000 — Phase 1: Repository Audit, Verification Honesty & Defect Ledger

## 1. Executive Summary
This report documents the baseline audit of the **X10000 Compute Engine** repository, separating genuinely verified elements from unverified or environment-blocked items:
- **Preserved Legacy Baseline**: `legacy_unrepaired_baseline/` contains the unmodified initial RTL and C++ simulation files for differential auditability.
- **Confirmed RTL Defects Identified & Repaired**:
  1. **BUG-1 (`rv10k_riscv_rvv_core.sv` / `x10000_gpu_cu.sv`)**: Single-issue scalar ALU writeback ignored `s_wb_ready_i` and lacked `OP_BRANCH` (`BEQ`/`BNE`), `OP_JAL`, `OP_JALR`, `OP_LUI`, `OP_AUIPC`, `OP_LOAD`, and `OP_STORE`.
  2. **BUG-2 (`rv10k_riscv_rvv_core.sv`)**: Tensor `VMMA.BF16` bypassed pipeline registration and drove `m_l2_req_valid_o` combinatorially.
  3. **BUG-3 (`rv10k_250core_tile_cluster.sv`)**: Static round-robin port arbitration caused deadlock under non-0 core requests and broadcast L2 read responses without core ID tagging.
  4. **BUG-4 (`rv10k_cxl3_hdm_directory.sv`)**: Fixed 1-hot owner encoding instead of 10-bit sharer bitmask with MESI invalidation broadcast.

## 2. Toolchain Availability & Verification Boundary
| Tool / Binary | Host Availability | Verification Impact |
| :--- | :--- | :--- |
| `g++` / `gcc` (GCC 12.2.0) | **INSTALLED** | Compiles C++17 RTL-mirror verifiers and C11 `X10K-ETH` 100GbE runtime protocol tests (`PASS`). |
| `python3` (Python 3.11) | **INSTALLED** | Runs structural SystemVerilog linter (21 `.sv` files) and S-expression PCB netlist auditor (`PASS`). |
| `iverilog` / `verilator` | **NOT INSTALLED** | Genuine SystemVerilog HDL simulation is **BLOCKED** (`make iverilog-sim` / `make verilator-lint` exit with code `2`). |
| `yosys` / `openroad` | **NOT INSTALLED** | Gate-level ASIC synthesis and STA timing closure are **BLOCKED** (`make yosys-synth` exits with code `2`). |
| `kicad-cli` | **NOT INSTALLED** | Native KiCad DRC CLI is **BLOCKED** (`make kicad-drc` exits with code `2`). |
