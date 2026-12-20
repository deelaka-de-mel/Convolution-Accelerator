# 256 × 256 PicoRV32 + 3×3 Convolution Accelerator

Target: **Terasic DE2-115**, Cyclone IV E EP4CE115F29C7, 50 MHz, Quartus Lite 22.1.

This is a full *integration source package* for one 3×3 filter operating on an
entire 256×256 unsigned 8-bit grayscale image. It produces a 254×254 unsigned
8-bit feature map (valid convolution, stride 1, no padding). Nine kernel weights
are signed 8-bit; a run-time 5-bit quantization shift controls rounding/scaling.
The algorithm is **not** a full multi-layer CNN.

**Verification status:** The datapath source is copied from the user's earlier
reviewed standalone modules, for which a 5×5 nine-result simulation passed.
The newly added SoC, UART, firmware, and testbenches are **not yet compiled or
hardware-verified** here because this execution environment has no HDL
simulator or RISC-V cross-compiler. Do not treat this as a guaranteed-ready
bitstream. Run the included tests, Quartus Analysis & Synthesis, timing analysis,
and hardware tests before relying on it.

## Block diagram

```text
 PC/Host serial tool  <---- RS-232 at 115200 baud ---->
                           DE2-115 UART
                                 |
                        MMIO registers
                                 |
                           PicoRV32 RV32I
                                 |
                     PicoRV32 native memory bus
                                 |
                         soc_interconnect
                                 |
        +-------------+----------+---------+---------------+
        |             |          |         |               |
  program_ram    image_ram    result_ram  accel_regs    uart_mmio
    64KiB          64KiB        64KiB       weights/       serial
                                 ^          SHIFT/start
      image_ram ----> window_generator ----> conv_pe ----> quantizer
                                        (9 multipliers)        |
                                              result_writer <- FIFO
```

The CPU loads pixels and kernel registers, writes START, polls STATUS, then
reads all output pixels and sends them back over RS-232. Hardware streams
windows through elastic valid/ready stages without CPU-per-pixel MAC operations.

## Memory map (PicoRV32 **byte** addresses)

| Address range | Size | Slave | CPU access |
|---|---:|---|---|
| `0x0000_0000`–`0x0000_FFFF` | 64 KiB | program/data RAM | read/write |
| `0x0010_0000`–`0x0010_FFFF` | 64 KiB | input image RAM | read/write while idle |
| `0x0020_0000`–`0x0020_FFFF` | 64 KiB | result RAM | read/write while idle |
| `0x0030_0000`–`0x0030_00FF` | 256 B | accelerator registers | MMIO |
| `0x0040_0000`–`0x0040_00FF` | 256 B | UART registers | MMIO |

The RAM CPU interfaces use **14-bit 32-bit word addresses** `mem_addr[15:2]`.
`mem_wstrb[3:0]` selects individual byte lanes; little-endian byte order.
The accelerator ports access individual **byte addresses** rather than CPU
word indexes.

### Accelerator register offsets (base `0x0030_0000`)

| Offset | Purpose | Access |
|---|---|---|
| `0x00`..`0x20` stepping by 4 | WEIGHT[0]..WEIGHT[8], low 8 bits, signed readback | RW, idle only |
| `0x24` | QUANT_SHIFT[4:0], 0..31 | RW, idle only |
| `0x28` | IMAGE_WIDTH = 256 | RO |
| `0x2C` | IMAGE_HEIGHT = 256 | RO |
| `0x30` | CONTROL.bit0 = write 1 to pulse START | WO, idle only |
| `0x34` | STATUS.bit0 BUSY, bit1 DONE, bit2 ERROR | RO |

Writes are stalled while BUSY=1. Reads are available during computation.
`DONE` stays asserted until the next START. The reset values of all weights
and shift are zero. Configuration must remain stable throughout a frame.

### UART registers (base `0x0040_0000`)

| Offset | Name | Purpose |
|---|---|---|
| `0x00` | DATA | read pops an RX byte; write low byte transmits one byte |
| `0x04` | STATUS | bit0 RX_AVAIL; bit1 TX_READY; bit2 RX_OVERRUN |

The UART has a **one-byte receive mailbox**, no flow control, and no interrupt.
Firmware polls it. This design assumes CPU service keeps up with a 115200-baud
UART: do not overclock serial traffic or interrupt firmware while receiving.

## Obtaining the CPU

PicoRV32 source code is an external upstream dependency (not reproduced in this
archive). From the project root, on a computer with GitHub access:

```bash
make fetch
```

This downloads the official [`picorv32.v`](https://github.com/YosysHQ/picorv32/blob/main/picorv32.v)
into `vendor/`. Review the upstream [project README](https://github.com/YosysHQ/picorv32)
and licenses if redistributing. **The HDL top level cannot compile without
`vendor/picorv32.v`.** The bus uses the **native** (not AXI-Lite) PicoRV32
`mem_valid/mem_ready/mem_wstrb` interface.

## Building firmware

Required in WSL/Linux: `riscv64-unknown-elf-gcc`, `riscv64-unknown-elf-objcopy`,
`make`, Python 3. In the project root run:

```bash
make
```

This compiles `firmware/start.S` and `firmware/main.c` for **RV32I**, links
into 64 KiB unified RAM, and produces `firmware.hex`, exactly 16,384 lines of
32-bit hex words. `program_ram.sv` initializes from this file with `$readmemh`.
The linker initializes SP to the end of RAM and clears `.bss`. No OS/libc used.

## FPGA build

1. `make fetch` and `make` first.
2. Open `de2_115.qpf` in Quartus Lite 22.1 (run from this project root).
3. Confirm top `soc_top` and target `EP4CE115F29C7`.
4. Check I/O bank voltage for KEY[0] / JP7 and specify matching I/O standard.
5. Run Analysis & Synthesis and inspect inferred RAM/DSP block resource usage.
6. Run the full compile, timing analysis, and program `.sof` using USB-Blaster.

Pin assignments (from Terasic's DE2-115 manual): CLOCK_50=Y2,
KEY[0]=M23 (pressed = reset), UART_RXD=G12, UART_TXD=G9;
green LEDs E21/E22/E25/E24/H21/G20/G22/G21. LEDG[0] = BUSY,
LEDG[1] = DONE, LEDG[2] = ERROR, LEDG[3] = PicoRV32 TRAP.

**Serial hardware:** use the board's **DB9 RS-232 connector** and a USB-to-RS-232
adapter to the PC. Do **not** connect a USB-to-TTL 3.3V adapter directly to the
RS-232 DB9. The FPGA pins connect to an onboard RS-232 level shifter.

## Sending a real image

Create a **binary 8-bit PGM (P5), 256×256** image on the laptop. Install
`pyserial`:

```bash
python -m pip install pyserial
python host/transfer_image.py input.pgm output.pgm --port COM4 \
  --weights 0 -1 0 -1 5 -1 0 -1 0 --shift 2
```

Change `COM4` to the actual Windows serial port (WSL USB forwarding may require
Windows-native Python). The host sends:

```text
0xA5 | 9 signed coefficient bytes | 1 shift byte | 65536 pixel bytes
```

The FPGA sends `0x5A` on success (`0xEE` on error), followed by exactly
**64,516 output bytes**, row-major. Host creates a 254×254 PGM.

For a local bit-exact reference, run with the same weights and shift:

```bash
python host/reference_filter.py input.pgm golden.pgm \
  --weights 0 -1 0 -1 5 -1 0 -1 0 --shift 2
```

The quantizer rounds a signed sum divided by 2^SHIFT to nearest integer,
ties **away from zero**, then clamps to `[0,255]`.

## Testbenches

```bash
make test
```

Requires `iverilog` / `vvp`; for Questa, compile `rtl/*.sv` and
`tb/tb_soc_interconnect.sv` / `tb/tb_conv_smoke.sv` with `vlog -sv`, then
`vsim -c -do "run -all; quit -f" <testbench>`.
`tb_soc_interconnect` verifies PicoRV32-style bus transactions without a CPU:
weight/shift reads/writes, byte strobes, program and both image RAM regions,
UART mapping, busy stalls. `tb_conv_smoke` verifies all 9 3×3 sums for a
5×5 image with an all-ones filter. The smoke test runs quickly and is independent
of the 256×256 hardware configuration. `tb_uart_loopback` transmits and receives
two bytes through the UART at an accelerated simulation baud rate.

Recommended additional verification before physical deployment: full 256×256
random-frame golden comparison, UART loopback and back-to-back frames,
reset during computation, varying weights/SHIFT, RAM collision checks,
max-clock timing closure, memory initialization after configuring FPGA.

## Important limitations

- This uses the user's **inferred-memory** versions of `image_ram` and
  `result_ram`, not the Intel-generated `image_ram_ip` wrappers from an earlier
  variant. If the target Quartus synthesis cannot infer the required RAM port
  configurations, substitute the generated four-bank M9K IP implementation and
  keep the same CPU/accelerator module ports.
- Two 64 KiB framebuffers plus 64 KiB program RAM consume substantial on-chip
  memory, and RAM multiport inference must be checked in Quartus.
- `soc_interconnect` intentionally has no timeout/error response for unknown
  addresses (PicoRV32 will stall); firmware uses only documented addresses.
- Hardware output is a RAM-backed feature map, **not a live VGA display**.
  PC software converts the returned pixels into a viewable PGM. An actual VGA
  display controller would be a separate enhancement.
- Only one filter, one image, zero padding disabled, stride one, and no pooling.
- UART has no flow-control signals; serial transfer is slow but functional for
  this project size (around 5.7 seconds per 64 KiB direction at 115200 8N1).
- Do not access image/result memory from the CPU while BUSY=1; the interconnect
  stalls those accesses. Keep weights and SHIFT fixed while BUSY=1.
- Quartus timing closure and hardware performance are unverified here.

## Source tree

```text
rtl/          complete custom SoC RTL plus reused convolution datapath
vendor/       upstream picorv32.v goes here (make fetch)
firmware/     RISC-V startup, linker script, application
host/         serial transport and pure Python reference model
tb/           HDL self-checking smoke and interconnect testbenches
board/        50 MHz timing constraint file
de2_115.qsf   Quartus source list / pin assignments
de2_115.qpf   Quartus project
Makefile      build firmware, fetch CPU RTL, run tests
scripts/      image-to-program-hex converter and PicoRV32 fetch
```

Upstream documentation:

- [PicoRV32](https://github.com/YosysHQ/picorv32)
- [Terasic DE2-115 User Manual (PDF)](https://www.terasic.com.tw/attachment/archive/502/DE2_115_User_manual.pdf)

## FPGA seven-segment dashboard (v2)

Select a metric with SW[2:0] (SW2 is the most significant bit).
HEX7 through HEX0 display an eight-digit decimal value.

| SW2 SW1 SW0 | Metric | Units |
|-------------|--------|-------|
| 000 | Image bytes written into RAM | bytes (262144 per image) |
| 001 | Output pixels written by convolution | pixels (260100 per result) |
| 010 | Accelerator busy time | 50 MHz clock cycles |
| 011 | Accelerator busy time | whole milliseconds |
| 100 | Result payload transmitted over UART | bytes (260100 per result) |
| 101 | Completed convolution throughput | output pixels per second |
| 110 | Accelerator busy time | whole microseconds |
| 111 | Successful convolutions since reset | images |

Per-image counters are retained after convolution and transmission until the
next upload begins. The throughput value is calculated after convolution
completes. KEY0 resets all counters. Upload and download exclude protocol
headers. Values above 99999999 saturate on the display. The original firmware
and UART protocol are used unchanged.

Pin assignments assume JP7 = 2.5 V and JP6 = 3.3 V; match these I/O standards
to the jumpers on the physical board before programming.
