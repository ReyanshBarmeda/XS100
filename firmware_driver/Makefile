CC = gcc
CFLAGS = -O3 -Wall -Wextra -Werror -std=c11

all: rv10k_self_test_bin

rv10k_self_test_bin: rv10k_hardware_self_test.c rv10k_bmc_cooling_pmbus.c rv10k_aries6_retimer_init.c rv10k_cxl3_unified_driver.c rv10k_tensor_runtime.h
	$(CC) $(CFLAGS) -o rv10k_self_test_bin rv10k_hardware_self_test.c rv10k_bmc_cooling_pmbus.c rv10k_aries6_retimer_init.c rv10k_cxl3_unified_driver.c
	chmod +x rv10k_self_test_bin

clean:
	rm -f *.o rv10k_self_test_bin
