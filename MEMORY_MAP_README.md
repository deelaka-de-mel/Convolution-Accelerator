# PicoRV32 Convolution Accelerator — Memory Map and Addressing

This document specifies the **planned CPU-visible memory map** for a DE2-115 (Cyclone IV E) SoC containing a PicoRV32 processor and one 3×3, single-filter convolution accelerator. The image and result memory wrappers have already been exercised in the standalone accelerator; the complete PicoRV32 interconnect and program RAM are still under construction.

## 1. System overview

```mermaid
flowchart TD
    CPU[PicoRV32 native memory bus] <--> IC[SoC interconnect]
    IC <--> PR[Program / data RAM]
    IC <--> IR[Image RAM CPU port]
    IC <--> RR[Result RAM CPU port]
    IC <--> CR[accelerator_regs]
    IR -->|8-bit pixels| CORE[conv_accelerator_core]
    CORE -->|8-bit results| RR
    CR -->|weights / shift / start| CORE
    CORE -->|busy / done / error| CR
```

All addresses below are **CPU byte addresses**, not word indices. All listed regions are separate; an address is decoded to exactly one target.

## 2. CPU-visible memory allocations (design baseline)

| Start (inclusive) | End (inclusive) | Region | Reserved span | Implementation status |
|---|---|---|---:|---|
| `0x00000000` | `0x0000FFFF` | Program/data RAM | 64 KiB | Planned; sizing is provisional |
| `0x00100000` | `0x0010FFFF` | Input image RAM | 64 KiB | Existing 4-bank IP wrapper; interconnect pending |
| `0x00200000` | `0x0020FFFF` | Output/result RAM | 64 KiB | Existing 4-bank IP wrapper; interconnect pending |
| `0x00300000` | `0x003000FF` | Accelerator configuration/status registers | 256 B | Register RTL drafted; integration pending |

All other addresses are currently **unmapped**. The interconnect must define how unmapped accesses complete or report failure; permanently holding `mem_ready=0` would hang a CPU that accesses such an address. A simple first implementation may return an error sentinel with `mem_ready=1`; PicoRV32's native memory interface has no standard bus-error response signal.

The regions above reserve addresses; they do **not** mean the FPGA already implements a 64 KiB program RAM. CPU instruction fetches and data accesses will both use the same native bus unless that architecture is changed.

## 3. Exact image dimensions and capacities

| Property | Input image | Output feature map |
|---|---:|---:|
| Dimensions | 256 × 256 | 254 × 254 |
| Pixel format | Unsigned 8-bit | Quantized 8-bit |
| Pixel count | 65,536 | 64,516 |
| Bytes actually used | 65,536 | 64,516 |
| 32-bit CPU words needed | 16,384 | 16,129 |
| RAM capacity reserved | 65,536 B | 65,536 B |
| Unused bytes | 0 | 1,020 |

The output calculation assumes a 3×3 kernel, stride 1, **no padding**:

```
output_width  = input_width  - 3 + 1 = 254
output_height = input_height - 3 + 1 = 254
```

The last valid result pixel has byte offset `64515` (`0xFC03`) from the result region's base; the last used 32-bit word has index `16128` (`0x3F00`). The remaining result addresses `0x0020FC04` through `0x0020FFFF` are allocated but outside the logical feature map. Their contents should not be interpreted as output pixels.

**Important FPGA resource note:** each 64 KiB buffer occupies 524,288 bits of physical block RAM if implemented on chip, so the two buffers together require 1,048,576 bits **before** line buffers, CPU RAM, and RAM overhead. Check Quartus RAM utilization and timing; fitting the memories alone does not guarantee the full SoC fits.

## 4. Physical 4-bank layout: 32-bit CPU words, 8-bit accelerator pixels

Each generated `image_ram_ip` instance is a fixed **16,384 × 8-bit** true-dual-port RAM. Four parallel instances form one 16,384 × 32-bit CPU-visible RAM (64 KiB total). The result RAM uses the same banking approach.

| Bank / lane | CPU word bits | Byte offset within word | Accelerator pixel index |
|---|---|---:|---|
| Bank 0 | `[7:0]` | 0 | `4*w+0` |
| Bank 1 | `[15:8]` | 1 | `4*w+1` |
| Bank 2 | `[23:16]` | 2 | `4*w+2` |
| Bank 3 | `[31:24]` | 3 | `4*w+3` |

Here `w` is the word index. This is **little-endian byte ordering**, matching RV32's expected typical memory layout. Example input write:

```systemverilog
// CPU word 0 gets pixels 1,2,3,4 in ascending byte addresses.
image_cpu_addr  = 14'd0;
image_cpu_wdata = 32'h04030201;
image_cpu_wstrb = 4'b1111;
```

The accelerator sees pixel bytes `8'h01`, `8'h02`, `8'h03`, `8'h04` at byte indices 0, 1, 2, 3 respectively.

The accelerator's **byte-addressed index** maps to RAM internals as follows:

```systemverilog
word_index = accel_addr >> 2;  // 0..16383
lane       = accel_addr[1:0];  // 0..3
```

For an image at row `r`, column `c`, the linear pixel index is `r*256+c` (row-major). For the output map it is `r*254+c`.

### CPU byte addresses versus wrapper word addresses

For a CPU access to an image or result region:

```systemverilog
local_byte_offset = mem_addr - REGION_BASE;
ram_word_addr     = local_byte_offset >> 2;
```

Because both buffers start at aligned 64 KiB boundaries, the implementation can use:

```systemverilog
image_cpu_addr = mem_addr[15:2]; // 14 bits
result_cpu_addr = mem_addr[15:2];
```

Example: CPU `0x0010000C` → input byte offset 12 → word index 3. A 32-bit read returns image bytes 12 through 15.

**Byte write strobes:** `mem_wstrb[3:0]` selects which of the four byte banks writes at the addressed word index. Typical aligned CPU word store uses `4'b1111`; a store to the first byte uses `4'b0001`. PicoRV32 is responsible for forming correctly aligned data and strobes for its native interface. The interconnect must forward these without accidentally shifting them twice.

## 5. Accelerator register block

Register region base address: **`0x00300000`**. Each entry occupies one 32-bit aligned slot. Local address = `mem_addr[7:0]`. All offsets below are in **bytes**.

| Offset | Full CPU address | Register | Direction | Data semantics |
|---|---|---|---|---|
| `0x00` | `0x00300000` | `WEIGHT0` | R/W | Signed 8-bit kernel weight 0 in bits `[7:0]` |
| `0x04` | `0x00300004` | `WEIGHT1` | R/W | Signed 8-bit kernel weight 1 |
| `0x08` | `0x00300008` | `WEIGHT2` | R/W | Signed 8-bit kernel weight 2 |
| `0x0C` | `0x0030000C` | `WEIGHT3` | R/W | Signed 8-bit kernel weight 3 |
| `0x10` | `0x00300010` | `WEIGHT4` | R/W | Signed 8-bit kernel weight 4 |
| `0x14` | `0x00300014` | `WEIGHT5` | R/W | Signed 8-bit kernel weight 5 |
| `0x18` | `0x00300018` | `WEIGHT6` | R/W | Signed 8-bit kernel weight 6 |
| `0x1C` | `0x0030001C` | `WEIGHT7` | R/W | Signed 8-bit kernel weight 7 |
| `0x20` | `0x00300020` | `WEIGHT8` | R/W | Signed 8-bit kernel weight 8 |
| `0x24` | `0x00300024` | `QUANT_SHIFT` | R/W | Unsigned bits `[4:0]` (0–31) |
| `0x28` | `0x00300028` | `IMAGE_WIDTH` | R/O | Fixed parameter: `256` |
| `0x2C` | `0x0030002C` | `IMAGE_HEIGHT` | R/O | Fixed parameter: `256` |
| `0x30` | `0x00300030` | `CONTROL` | Write | Bit 0 requests a one-cycle `start` pulse |
| `0x34` | `0x00300034` | `STATUS` | R/O | Bit 0 `busy`, bit 1 `done`, bit 2 `error` |

Reserved offsets `0x38..0xFF` are not assigned. The current RTL returns zero on undefined reads and ignores writes to unimplemented register addresses; this is a design convention, not an error-reporting mechanism.

### Signed kernel weights

On accepted writes, `reg_wstrb[0]` must be set. The low eight write-data bits are stored as signed two's-complement. Example:

```text
32-bit CPU write data: 0xFFFFFFFE
Stored weight bits:    0xFE
Stored signed weight:  -2
32-bit CPU readback:   0xFFFFFFFE (sign-extended)
```

For a write to `0x00300020`, local offset `0x20` selects `weights[8]`. Readback of each weight sign-extends bit 7 through bits `[31:8]`.

### Quantization shift

`QUANT_SHIFT` stores `reg_wdata[4:0]`, and reads return zero-extended data. **Integration check:** verify that the actual quantizer module accepts all five shift bits and that the intended shift/rounding behavior is defined at extremes, especially shift 0 and shift 31. Earlier versions used a narrower shift port.

### CONTROL and STATUS

`CONTROL[0]=1` on an **accepted write** generates a one-clock-cycle `start` pulse in the register module. It is not a persistent bit. STATUS is a live view of the accelerator signals:

```systemverilog
status = {29'b0, error, done, busy};
```

Example STATUS values: `0x1` = busy, `0x2` = done, `0x4` = error (bits may coexist if the datapath emits them simultaneously).

The detailed lifetime/clear behavior of `done` and `error` belongs to `conv_accelerator_core`, not the interconnect. Firmware should not assume they are sticky until verified.

## 6. PicoRV32 native bus handshake

| PicoRV32 | Register interface | Meaning |
|---|---|---|
| `mem_valid` | `reg_valid` | CPU is requesting an access |
| `mem_addr` | `reg_addr` (low 8 bits) | Full CPU address → local register offset |
| `mem_wdata` | `reg_wdata` | 32-bit write data |
| `mem_wstrb` | `reg_wstrb` | Zero = read; nonzero = write |
| `mem_ready` | `reg_ready` | Selected transaction acknowledged |
| `mem_rdata` | `reg_rdata` | Data returned on an acknowledged read |

The interconnect creates `reg_valid = mem_valid && select_regs` with selection only when `mem_addr[31:8] == 24'h003000`. The CPU considers the transaction complete when `mem_valid && mem_ready` are asserted together. An accepted write must not be replayed on subsequent cycles.

The current configuration-register policy is **wait until idle**:

```systemverilog
write_request = |reg_wstrb;
reg_ready = !rst && (!write_request || !busy);
```

This allows STATUS polling and all other register reads while the accelerator is busy but delays writes until it becomes idle. A START write attempted while busy is thus queued implicitly by the CPU's held request and can trigger the next run when idle; firmware must account for that behavior.

**Important:** `reg_ready` here is combinational. `reg_rdata` is also combinational and must remain valid at the acknowledgment. Other devices can have different latency: the Intel RAM IP has synchronous read data, so interconnect logic cannot treat every target as an immediate combinational responder.

## 7. RAM access handshake and read timing

The current RAM wrappers expose CPU ports including:

```systemverilog
cpu_en, cpu_wr_en, cpu_wstrb, cpu_addr, cpu_wdata
cpu_rdata, cpu_rvalid
```

They do **not** expose `cpu_ready`. Writes are applied on the clock edge when `cpu_en && cpu_wr_en` is enabled, while the CPU-side interconnect must generate exactly one write enable pulse for each accepted CPU store. Reads require a clocked request and waiting for `cpu_rvalid`, alongside the corresponding `cpu_rdata`.

For the generated Quartus RAM IP, the precise relationship between `rden`, `q`, and the wrapper's `cpu_rvalid` depends on the IP output-register configuration. Verify it in simulation, since a one-cycle valid flag can precede valid output data if the IP adds another output register. **Do not assert PicoRV32 `mem_ready` for a RAM read until the associated data is actually usable.**

The CPU and accelerator share each memory through distinct logical interfaces:

- **Image RAM:** CPU loads image through the four banks' CPU port; accelerator reads one byte at a time through the other port. Avoid CPU writes while accelerator scans an overlapping address.
- **Result RAM:** accelerator writes one output byte at a time; CPU reads finished results. In the current wrapper, CPU and accelerator writes to the same bank can conflict; accelerator writes take priority. Firmware should read the feature map only after processing is finished.

An interconnect FSM may need `IDLE`, `WAIT_READ`, and `RESPOND` phases, plus a way to emit one write pulse per CPU store. The exact FSM is **not yet implemented**.

## 8. Address decoding examples

```systemverilog
select_program = (mem_addr[31:16] == 16'h0000);
select_image   = (mem_addr[31:16] == 16'h0010);
select_result  = (mem_addr[31:16] == 16'h0020);
select_regs    = (mem_addr[31:8]  == 24'h003000);

reg_addr        = mem_addr[7:0];
image_cpu_addr  = mem_addr[15:2];
result_cpu_addr = mem_addr[15:2];
```

This is illustrative combinational decoding. The full module must also gate each target's request by its decode and `mem_valid`, handle read/write timings, and multiplex each target's response back to the CPU.

| CPU address | Target | Local address | Meaning |
|---|---|---|---|
| `0x00000004` | Program/data RAM | Word 1 | Second CPU instruction/data word |
| `0x00100000` | Image RAM | Word 0 | Input pixels 0–3 |
| `0x0010000C` | Image RAM | Word 3 | Input pixels 12–15 |
| `0x0010FFFC` | Image RAM | Word 16383 | Last four input pixels |
| `0x00200000` | Result RAM | Word 0 | Output pixels 0–3 |
| `0x0020FC00` | Result RAM | Word 16128 | Last output word, pixels 64512–64515 |
| `0x00300000` | Registers | Offset 0x00 | WEIGHT0 |
| `0x00300020` | Registers | Offset 0x20 | WEIGHT8 |
| `0x00300030` | Registers | Offset 0x30 | START command |
| `0x00300034` | Registers | Offset 0x34 | STATUS |

## 9. Bare-metal C reference

```c
#include <stdint.h>

#define IMAGE_BASE       0x00100000u
#define RESULT_BASE      0x00200000u
#define ACCEL_BASE       0x00300000u

#define ACCEL_WEIGHT(i)  (*(volatile uint32_t *)(ACCEL_BASE + (4u * (i))))
#define ACCEL_SHIFT      (*(volatile uint32_t *)(ACCEL_BASE + 0x24u))
#define ACCEL_CONTROL    (*(volatile uint32_t *)(ACCEL_BASE + 0x30u))
#define ACCEL_STATUS     (*(volatile uint32_t *)(ACCEL_BASE + 0x34u))

#define ACCEL_BUSY       (1u << 0)
#define ACCEL_DONE       (1u << 1)
#define ACCEL_ERROR      (1u << 2)

// Example only. Status-clearing and repeated-run behavior must be verified.
void run_one_filter(void) {
    ACCEL_WEIGHT(0) = (uint32_t)-2;
    ACCEL_SHIFT = 4;
    ACCEL_CONTROL = 1;
    while ((ACCEL_STATUS & ACCEL_DONE) == 0u) {
        // Poll until the accelerator reports completion.
    }
}
```

Code loading, stack/heap placement, startup assembly, linker script, and CPU RAM implementation remain separate tasks. Do not place firmware image data into the program RAM address range unless the linker script and physical memory capacity allow it.

## 10. Implementation and verification checklist

- [x] Standalone convolution datapath validated on a small image.
- [x] Four-bank 64 KiB image and result RAM wrappers designed.
- [x] `accelerator_regs` address map and read/write logic drafted.
- [ ] Confirm all `accelerator_regs` testbench cases pass in simulator.
- [ ] Integrate 64 KiB program/data RAM and decide firmware layout.
- [ ] Finish `soc_interconnect` with a single-accept handshake and timed RAM reads.
- [ ] Verify full 256×256 input and 254×254 output memory addressing (first/last pixels, row transitions, bank boundaries).
- [ ] Confirm RAM IP `cpu_rvalid` timing against actual generated IP simulation model.
- [ ] Check physical M9K capacity/resource usage, synthesis, and timing at 50 MHz.
- [ ] Build `soc_top`, load RV32I firmware, and verify software-driven convolution.
- [ ] Specify behavior for unmapped addresses, write attempts during busy, and completion flag persistence.

**Design baseline:** 256×256, one signed 8-bit 3×3 kernel, one 254×254 8-bit output feature map, separate 64 KiB image/result RAMs, and PicoRV32 using byte-addressed memory-mapped control.
