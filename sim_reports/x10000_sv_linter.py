#!/usr/bin/env python3
"""
x10000_sv_linter.py — XS100 Whole-Repository SystemVerilog Static Structural,
Port-Binding & Dependency-Closure Linter (Static Source Checker — NOT an HDL Simulator)
Checks:
  1. Balanced module/endmodule and package/endpackage keywords + `timescale directives
  2. Duplicate package protection (`ifndef RV10K_PKG_SV on rv10k_pkg.sv & x10000_pkg.sv)
  3. Exact case-sensitive port connection names on all module instantiations across all design & TB files
  4. Per-target topological compilation order & dependency closure for all 20 explicit top targets
  5. Phase 1–5 & XS100 RTL defect regressions:
     - DEFECT-P1-01: .barrier_wait port case in rv10k_250core_tile_cluster.sv
     - DEFECT-P1-02: SRAI arithmetic right shift immediate decoding
     - DEFECT-P1-03: CU_WAIT_WB writeback synchronization state & forwarding muxes
     - DEFECT-P1-04: No `break;` or 40-bit `/` `%` in rv10k_cxl3_hdm_directory.sv always_comb
     - DEFECT-P1-05: is_known_opcode illegal instruction trap
     - DEFECT-P3-04: Normalized snake_case .kernel_launch_pulse_o in rv10k_eth100g_mac_pcs_dma.sv
     - DEFECT-P5-01: OPC_MISC_MEM (FENCE 32'h0FF0_000F) barrier support in rv10k_riscv_rvv_core.sv
     - DEFECT-P5-02: Disjoint multi-core ROM base addresses (0x100, 0x300, 0x500) in rv10k_250core_tile_cluster.sv
     - DEFECT-XS100-01..05 & v2 Hardening: Compute-to-memory error propagation (`mem_rsp_err`), bounded watchdog
       (`mem_wait_cnt_q`), cluster-vs-DMA arbitration (`eth_dma_req_ready`), Gray-code CDC (`cdc_bin_wr_ptr_q`),
       RV64M signed division overflow guard (`div_signed_ovf`), L1 snoop-during-miss guard (`miss_snoop_hit_q`),
       HBM3E 4-state ECC tracking (`ecc_valid_q`), and configurable `SINGLE_SHOT_CORE_DMA`.
"""
import re
import sys
from pathlib import Path

RTL_FILES = sorted(Path("rtl").rglob("*.sv"))
if not RTL_FILES:
    print("[FAIL] No SystemVerilog files found under rtl/", file=sys.stderr)
    sys.exit(1)

modules = {}
packages = {}
errors = []

# First pass: collect package and module declarations, ports, imports, and instantiations
for f in RTL_FILES:
    txt = f.read_text()
    clean = re.sub(r"//.*", "", txt)
    if clean.count("`timescale") == 0:
        errors.append(f"{f}: missing `timescale directive")
    if len(re.findall(r"\bmodule\b", clean)) != len(re.findall(r"\bendmodule\b", clean)):
        errors.append(f"{f}: unbalanced module/endmodule keywords")
    if len(re.findall(r"\bpackage\b", clean)) != len(re.findall(r"\bendpackage\b", clean)):
        errors.append(f"{f}: unbalanced package/endpackage keywords")

    for p_match in re.finditer(r"\bpackage\s+(\w+)\s*;", clean):
        pname = p_match.group(1)
        has_guard = ("`ifndef RV10K_PKG_SV" in clean and "`define RV10K_PKG_SV" in clean)
        packages.setdefault(pname, []).append({"file": str(f), "guarded": has_guard})
        if not has_guard:
            errors.append(f"{f}: package '{pname}' lacks `ifndef RV10K_PKG_SV include guard (DEFECT-P3-01)")

    imports = set(re.findall(r"\bimport\s+(\w+)::", clean))

    for m_portless in re.finditer(r"\bmodule\s+(\w+)\s*;", clean):
        mod_name = m_portless.group(1)
        modules[mod_name] = {
            "file": str(f),
            "ports": set(),
            "imports": imports,
            "instantiates": set(),
            "is_tb": mod_name.startswith("tb_"),
        }

    for m in re.finditer(
        r"\bmodule\s+(\w+)\s*(?:#\s*\((.*?)\)\s*)?\((.*?)\)\s*;",
        clean,
        flags=re.DOTALL,
    ):
        mod_name = m.group(1)
        port_block = m.group(3)
        ports = set()
        for decl in port_block.split(","):
            decl_clean = decl.strip()
            if not decl_clean:
                continue
            # Strip optional default value assignment (e.g., `= 1'b0`) before extracting port identifier
            decl_no_def = re.sub(r"=.*$", "", decl_clean).strip()
            decl_no_arr = re.sub(r"\[.*?\]", " ", decl_no_def).strip()
            tokens = re.findall(r"\b[A-Za-z_]\w*\b", decl_no_arr)
            if tokens:
                ports.add(tokens[-1])
        modules[mod_name] = {
            "file": str(f),
            "ports": ports,
            "imports": imports,
            "instantiates": set(),
            "is_tb": mod_name.startswith("tb_"),
        }

# Second pass: check module instantiations for case-sensitive port mismatches and build dependency graph
for f in RTL_FILES:
    txt = f.read_text()
    clean = re.sub(r"//.*", "", txt)
    parent_mods = re.findall(r"\bmodule\s+(\w+)", clean)
    parent_mod = parent_mods[0] if parent_mods else None

    for mod_name, mod_info in modules.items():
        pattern = (
            r"(?<!module\s)\b"
            + re.escape(mod_name)
            + r"\s+(?:#\s*\([^;]*?\)\s*)?(\w+)\s*\(([^;]*?)\)\s*;"
        )
        for inst in re.finditer(pattern, clean, flags=re.DOTALL):
            inst_name = inst.group(1)
            conn_block = inst.group(2)
            if parent_mod and parent_mod in modules:
                modules[parent_mod]["instantiates"].add(mod_name)
            if not mod_info["ports"]:
                continue
            for conn in re.finditer(r"\.([A-Za-z_]\w*)\s*\(", conn_block):
                port_conn = conn.group(1)
                if port_conn not in mod_info["ports"]:
                    errors.append(
                        f"{f}: instantiation '{inst_name}' of '{mod_name}' connects non-existent or case-mismatched port '.{port_conn}' (valid ports: {sorted(mod_info['ports'])})"
                    )

    if str(f) == "rtl/interconnect/rv10k_cxl3_hdm_directory.sv":
        if "/ 40'h" in clean or "% 40'h" in clean:
            errors.append(f"{f}: unsynthesizable 40-bit '/' or '%' operator present")
        if re.search(r"\bbreak\s*;", clean):
            errors.append(f"{f}: non-portable 'break;' inside combinational always_comb loop (DEFECT-P1-04)")

    if str(f) == "rtl/core/rv10k_riscv_alu_fpu.sv":
        if "div_signed_ovf" not in clean or "prod_ss" not in clean:
            errors.append(f"{f}: missing RV64M signed division overflow guard or 128-bit MULH/MULHSU/MULHU products")

    if str(f) in ("rtl/core/rv10k_riscv_rvv_core.sv", "rtl/core/x10000_gpu_cu.sv"):
        if "funct7[5] & is_alu_reg" in clean:
            errors.append(f"{f}: broken SRAI immediate decoding 'funct7[5] & is_alu_reg' present (DEFECT-P1-02)")
        if "CU_WAIT_WB" not in clean:
            errors.append(f"{f}: missing CU_WAIT_WB writeback synchronization state (DEFECT-P1-03)")
        if "is_known_opcode" not in clean:
            errors.append(f"{f}: missing illegal-instruction opcode trap (DEFECT-P1-05)")
        if "OPC_MISC_MEM" not in clean or "is_fence" not in clean:
            errors.append(f"{f}: missing OPC_MISC_MEM (FENCE) barrier decode (DEFECT-P5-01)")
        if "mem_wait_cnt_q" not in clean or "l1_rsp_err" not in clean or "scalar_load_ext" not in clean:
            errors.append(f"{f}: missing XS100 compute-to-memory watchdog, error propagation, or scalar load width mux")

    if str(f) == "rtl/cluster/rv10k_250core_tile_cluster.sv":
        if "32'h2000_0213" in clean:
            errors.append(f"{f}: overlapping Base B address 0x200 in fetch_kernel_rom (DEFECT-P5-02)")
        if "total_lanes_comb" not in clean:
            errors.append(f"{f}: missing per-core active lane summation total_lanes_comb")

    if str(f) == "rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv":
        if "kernel_launch_Pulse_o" in clean:
            errors.append(f"{f}: mixed-case port kernel_launch_Pulse_o present (DEFECT-P3-04)")
        if "cdc_bin_wr_ptr_q" not in clean or "core_launch_edge" not in clean or "SINGLE_SHOT_CORE_DMA" not in clean:
            errors.append(f"{f}: missing XS100 Gray-code CDC pointer, toggle-qualified launch capture, or SINGLE_SHOT_CORE_DMA")

    if str(f) == "rtl/soc/rv10k_riscv_1k_node_soc.sv":
        if "eth_dma_req_ready" not in clean or "DMA_MASTER_ID" not in clean:
            errors.append(f"{f}: missing XS100 cluster-vs-DMA arbitration or response demux (DEFECT-XS100-01)")
        if "copper_flit_out}}" in clean:
            errors.append(f"{f}: fake address-replication loopback '{{16{{24\'d0, copper_flit_out}}}}' still present on remote reads")
        if "rem_fifo_cnt_q" not in clean or "fabric_tx_rsp_valid_o" not in clean or "dma_wins" not in clean or "soc_snoop_valid" not in clean:
            errors.append(f"{f}: missing remote response FIFO, fabric response port, DMA-vs-cluster arbitration, or unified snoop broadcast")

    if str(f) == "rtl/core/rv10k_l1_mesi_cache.sv":
        if "core_req_abort" not in clean or "miss_snoop_hit_q" not in clean:
            errors.append(f"{f}: missing core_req_abort watchdog recovery or miss_snoop_hit_q snoop-during-miss guard in L1 cache")

    if str(f) == "rtl/memory/rv10k_hbm3e_36gb_ctrl_ecc.sv":
        if "ecc_valid_q" not in clean:
            errors.append(f"{f}: missing 4-state ecc_valid_q tracking in HBM3E controller")

    if str(f) == "rtl/tb/tb_xs100_compute_mem_integration.sv":
        if "rv10k_10board_cluster_top" not in clean:
            errors.append(f"{f}: integration testbench must instantiate real rv10k_10board_cluster_top DUT")
        if "XS100_DMA_MASTER_ID" in clean:
            errors.append(f"{f}: integration testbench must not duplicate SoC XS100_DMA_MASTER_ID arbitration glue")

# Third pass: verify topological dependency closure for every top-level target
TARGETS = [
    "rv10k_10board_cluster_top",
    "rv10k_eth100g_mac_pcs_dma",
    "x10000_gpu_cu",
    "tb_xs100_compute_mem_integration",
    "tb_x10000_phase2_core",
    "tb_xs100_core_issue_rate",
    "tb_xs100_peer_store_snoop",
    "tb_x10000_single_cu",
    "tb_x10000_single_cu_corrected",
    "tb_x10000_phase3_cluster_2_4",
    "tb_x10000_phase3_cluster_2_4_corrected",
    "tb_x10000_multi_cu_cluster",
    "tb_x10000_multi_cu_cluster_corrected",
    "tb_rv10k_10board_cluster",
    "tb_rv10k_eth100g_mac_pcs_dma",
    "tb_rv10k_eth100g_mac_pcs_dma_corrected",
    "tb_rv10k_riscv_alu_fpu",
    "tb_rv10k_rvv_1024b_tensor_unit",
    "tb_rv10k_l1_mesi_cache",
    "tb_rv10k_hbm3e_36gb_ctrl_ecc",
    "tb_rv10k_cxl3_hdm_directory",
    "tb_rv10k_gb300_copper_mesh_router",
    "tb_rv10k_bf16_dot2_lane_pipe",
]

def get_topo_order(top_mod):
    visited = set()
    order = []
    pkgs_needed = set()
    def dfs(m):
        if m in visited:
            return
        visited.add(m)
        if m not in modules:
            errors.append(f"Target '{top_mod}' references undefined module '{m}'")
            return
        for p in modules[m]["imports"]:
            pkgs_needed.add(p)
        for child in sorted(modules[m]["instantiates"]):
            dfs(child)
        order.append(m)
    dfs(top_mod)
    pkg_files = ["rtl/include/rv10k_pkg.sv"] if "rv10k_pkg" in pkgs_needed else []
    mod_files = [modules[m]["file"] for m in order if m in modules]
    return pkg_files + mod_files

target_compile_orders = {}
for t in TARGETS:
    if t not in modules:
        errors.append(f"Missing expected target module '{t}'")
    else:
        target_compile_orders[t] = get_topo_order(t)


# Fourth pass: verify Makefile iverilog-sim target commands, .vvp outputs, and dependency closure
makefile_path = Path("Makefile")
if makefile_path.exists():
    mk_txt = makefile_path.read_text()
    iv_lines = [line.strip() for line in mk_txt.splitlines() if line.strip().startswith("iverilog -g2012")]
    if len(iv_lines) != 20:
        errors.append(f"Makefile: expected 20 iverilog commands in iverilog-sim, found {len(iv_lines)}")
    for line in iv_lines:
        m_iv = re.search(r"-s\s+(\w+)\s+(?:-P\S+\s+)*-o\s+(sim_reports/\w+\.vvp)\s+.*?&&\s+vvp\s+(\S+)", line)
        if not m_iv:
            errors.append(f"Makefile: malformed iverilog-sim command line: {line}")
        else:
            top_m, out_vvp, run_vvp = m_iv.group(1), m_iv.group(2), m_iv.group(3)
            if out_vvp != run_vvp:
                errors.append(f"Makefile: iverilog output '{out_vvp}' does not match vvp argument '{run_vvp}' for {top_m}")
            if f"sim_reports/{top_m}.vvp" != out_vvp:
                errors.append(f"Makefile: top module '{top_m}' output mismatch '{out_vvp}'")

if errors:
    for e in errors:
        print(f"[LINT FAIL] {e}", file=sys.stderr)
    sys.exit(1)

print(f"[STATIC LINT PASS] Checked {len(RTL_FILES)} SystemVerilog files ({len(modules)} modules, {len(packages)} package namespace, 0 structural/port/dependency errors).")
print(f"[STATIC LINT INFO] Verified closed topological compilation order for {len(target_compile_orders)} explicit top targets:")
for t, files in target_compile_orders.items():
    print(f"  - {t:40s}: {len(files):2d} files -> {' '.join(files)}")
