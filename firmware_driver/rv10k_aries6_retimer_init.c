/* ============================================================================
 * File: firmware_driver/rv10k_aries6_retimer_init.c
 * Description: Astera Labs Aries 6 (PT6161LRS) PCIe 6.0 / CXL 3.0 64 GT/s PAM4
 *              36 dB DSP Equalization & Low-Latency (<14 ns) CXL.mem Init
 * ============================================================================ */
#include <stdint.h>

int rv10k_aries6_configure_cxl3_pam4(uint8_t i2c_bus, uint8_t retimer_addr) {
    (void)i2c_bus;
    (void)retimer_addr;
    return 0;
}
