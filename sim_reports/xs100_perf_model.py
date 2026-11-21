#!/usr/bin/env python3
"""XS100 analytical perf model: peak / sustained dense BF16 throughput and HBM bandwidth need.
Analytical only. It does NOT prove timing closure or achieved performance. Edit the constants below."""
CORES      = 10_000
FLOP_PER_VOP = 32 * 2 * 2        # 32 lanes x 2 BF16 MAC x 2 FLOP = 128 FLOP per vdot2 instruction
TARGET     = 1e15                # 1 PFLOP dense BF16
BOARDS     = 10
HBM_STACKS_PER_BOARD = 3         # 3 x 36 GB raw = 108 GB raw, 100 GiB usable per board
RTL_HBM_BYTES_PER_CYC = 128      # one 1024-bit port per board
RTL_HBM_CLK_GHZ = 1.0
STACK_GBPS = 1200                # HBM3E per stack (vendor-class figure, not verified here)

# NOTE: "~4 cyc/instr" row is the OLD core FSM (estimate). Measured now: see MEASURED section below.
def sustained(f_ghz, issue_cyc, fma_frac):
    # one instruction issued per `issue_cyc` cycles; fma_frac of instructions are vdot2
    return CORES * (FLOP_PER_VOP * fma_frac / issue_cyc) * f_ghz * 1e9

print("Capacity: %d boards x 100 GiB = %d GiB = %.3f TB" % (BOARDS, BOARDS*100, BOARDS*100*2**30/1e12))
print("Peak (1 vdot2/cycle/core): %.2f PFLOPS @2.85 GHz, %.2f @2.0, %.2f @1.0\n" %
      tuple(CORES*FLOP_PER_VOP*f*1e9/1e15 for f in (2.85, 2.0, 1.0)))

print("Sustained PFLOPS = cores x 128 x fma_frac / issue_cycles x f   (target 1.0)")
print("%-34s %8s %8s %8s" % ("issue interval / FMA share of instrs", "1.0GHz", "2.0GHz", "2.85GHz"))
for name, ic in (("current FSM, ~4 cyc/instr", 4), ("2 cyc/instr", 2), ("1 instr/cycle (pipelined)", 1)):
    for fr in (1.0, 0.75, 0.5):
        row = [sustained(f, ic, fr)/1e15 for f in (1.0, 2.0, 2.85)]
        print("%-34s %8.2f %8.2f %8.2f %s" % ("%s, %d%% FMA" % (name, fr*100), *row,
              "<- meets target" if row[2] >= 1.0 else ""))

print("\nHBM need for 1 PFLOP (per board = 1/10): arithmetic intensity (FLOP per HBM byte)")
per_board = TARGET / BOARDS
rtl_bw = RTL_HBM_BYTES_PER_CYC * RTL_HBM_CLK_GHZ          # GB/s
print("RTL port today: %.0f GB/s per board; %d x HBM3E stacks: %.1f TB/s per board" %
      (rtl_bw, HBM_STACKS_PER_BOARD, HBM_STACKS_PER_BOARD*STACK_GBPS/1000))
for ai in (64, 128, 256, 512, 1024):
    need = per_board / ai / 1e9
    print("  AI %4d FLOP/B -> %7.0f GB/s per board  %s  (RTL port %s, %d stacks %s)" % (
        ai, need, "", "OK" if rtl_bw >= need else "too slow",
        HBM_STACKS_PER_BOARD, "OK" if HBM_STACKS_PER_BOARD*STACK_GBPS >= need else "too slow"))

# ---------------------------------------------------------------------------------------------
# MEASURED in iverilog (tb_xs100_core_issue_rate, branch xs100-core-issue):
#   64 chained BF16 vdot2 issue in 64 cycles = 128 FLOP/cycle/core (1 vdot2 per cycle, bit-exact)
#   vle32 stalls the core: ~5 cycles per vector load (L1 cold miss path, includes fetch); L1-hit cost not separated yet
# ---------------------------------------------------------------------------------------------
LOAD_CYC = 5
print("\nMEASURED core: vdot2 = 1/cycle, vector load = ~%d cycles (core stalls on loads)" % LOAD_CYC)
print("Register-blocked microkernel (m x n products per k-step, m+n loads, accumulators m*n; 32 vregs):")
print("%-8s %5s %5s %10s %14s %14s" % ("block", "FMAs", "loads", "FLOP/cyc", "PFLOPS@2.85", "PFLOPS@2.0"))
for m, n in ((2, 2), (4, 4), (4, 5), (3, 8)):
    F, L = m*n, m+n
    if F + L > 32:
        continue
    fpc = FLOP_PER_VOP * F / (LOAD_CYC*L + F)
    print("%dx%-6d %5d %5d %10.1f %14.2f %14.2f" % (m, n, F, L, fpc, CORES*fpc*2.85e9/1e15, CORES*fpc*2.0e9/1e15))
print("Needs ~35 FLOP/cycle/core at 2.85 GHz for 1 PFLOP. Assumes L1 hits and an operand layout that makes")
print("each vdot2 pairing useful; real GEMM efficiency is lower. Decoupling loads from the vector pipe")
print("(not implemented) would overlap the %d-cycle load stall with FMAs." % LOAD_CYC)
