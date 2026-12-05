TOOLPREFIX ?= riscv64-unknown-elf-
CC := $(TOOLPREFIX)gcc
OBJCOPY := $(TOOLPREFIX)objcopy
CFLAGS := -march=rv32i -mabi=ilp32 -O2 -ffreestanding -fno-builtin -fno-pic -msmall-data-limit=0 -mno-relax -Wall -Wextra
LDFLAGS := -nostdlib -nostartfiles -Wl,--no-relax -Wl,-T,firmware/linker.ld -Wl,-Map,firmware.map
SRC := firmware/start.S firmware/main.c

.PHONY: all clean fetch test
all: firmware.hex firmware.mif

firmware.elf: $(SRC) firmware/linker.ld
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRC) -o $@

firmware.bin: firmware.elf
	$(OBJCOPY) -O binary $< $@

firmware.hex: firmware.bin scripts/bin_to_hex.py
	python3 scripts/bin_to_hex.py $< $@

firmware.mif: firmware.bin scripts/bin_to_mif.py
	python3 scripts/bin_to_mif.py firmware.bin firmware.mif

# PicoRV32 is an upstream YosysHQ component. Fetch it explicitly on a
# machine with GitHub access; retain its upstream license and attribution.
fetch:
	bash scripts/fetch_picorv32.sh

# Requires Icarus Verilog (iverilog/vvp), including SystemVerilog support.
test:
	iverilog -g2012 -s tb_soc_interconnect -o tb_soc_interconnect.vvp tb/tb_soc_interconnect.sv rtl/soc_interconnect.sv rtl/accelerator_regs.sv rtl/program_ram.sv
	vvp tb_soc_interconnect.vvp
	iverilog -g2012 -s tb_conv_smoke -o tb_conv_smoke.vvp tb/tb_conv_smoke.sv rtl/conv_accelerator_core.sv rtl/image_ram.sv rtl/result_ram.sv rtl/window_generator.sv rtl/conv_pe.sv rtl/quantizer.sv rtl/sync_fifo.sv rtl/result_writer.sv
	vvp tb_conv_smoke.vvp
	iverilog -g2012 -s tb_uart_loopback -o tb_uart_loopback.vvp tb/tb_uart_loopback.sv rtl/uart_mmio.sv rtl/uart_rx.sv rtl/uart_tx.sv
	vvp tb_uart_loopback.vvp

clean:
	rm -f firmware.elf firmware.bin firmware.map tb_soc_interconnect.vvp tb_conv_smoke.vvp tb_uart_loopback.vvp
