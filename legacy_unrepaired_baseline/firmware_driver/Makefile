# RV10K-340G RISC-V Firmware, BootROM & CXL 3.0 Driver Build System
CROSS_RISCV ?= riscv64-unknown-elf-
CC_HOST     ?= gcc
CFLAGS      := -O3 -Wall -Wextra -std=c11

all: bmc_check driver_check

bmc_check:
	$(CC_HOST) $(CFLAGS) -c rv10k_bmc_cooling_pmbus.c -o rv10k_bmc_cooling_pmbus.o
	$(CC_HOST) $(CFLAGS) -c rv10k_aries6_retimer_init.c -o rv10k_aries6_retimer_init.o

driver_check:
	$(CC_HOST) $(CFLAGS) -c rv10k_cxl3_unified_driver.c -o rv10k_cxl3_unified_driver.o

clean:
	rm -f *.o
