/* ============================================================================
 * File: firmware_driver/rv10k_riscv_bootrom.S
 * Description: 64-bit RISC-V RV64GCV BootROM for 1,000 Cores per Node PCB
 *              Reads hardware slot strap (0..9) and enables RVV 1.0 1024-bit Vector
 * ============================================================================ */
.section .text.boot
.global _start
_start:
    csrr    t0, mhartid             /* Read local core ID (0..999 on this PCB) */
    li      t1, 0x00000600          /* Set mstatus.VS = Initial (Enable RVV 1.0) */
    csrs    mstatus, t1
    la      sp, _stack_top
    slli    t2, t0, 12              /* 4 KB stack per RISC-V core */
    sub     sp, sp, t2
    j       rv10k_node_main_loop
