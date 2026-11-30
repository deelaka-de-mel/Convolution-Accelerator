# Fixed 3x3 convolution accelerator RTL

This directory contains a clean, consistently interfaced rewrite of the seven reviewed modules:

- `window_generator.sv`
- `conv_pe.sv`
- `quantizer.sv`
- `sync_fifo.sv`
- `result_writer.sv`
- `image_ram.sv`
- `result_ram.sv`

All resets are synchronous, active-high (`rst`). The streaming datapath uses AXI-Stream-style `TVALID/TREADY/TLAST`. A beat transfers only when `TVALID && TREADY` is high.

## Datapath order

`image_ram -> window_generator -> conv_pe -> quantizer -> sync_fifo -> result_writer -> result_ram`

The RAMs are not AXI-Stream devices. The window generator has a dedicated synchronous pixel-read port; the result writer has a dedicated byte-write port.

## Important interfaces

### `image_ram`

- CPU port: `cpu_en`, `cpu_wr_en`, `cpu_wstrb`, `cpu_addr`, `cpu_wdata`.
- `cpu_addr` is a 32-bit-word index, not a byte address.
- CPU reads return one cycle later with `cpu_rvalid`.
- Accelerator port: `accel_rd_en`, `accel_addr` (byte address), `accel_rdata`, `accel_rvalid`.
- Accelerator reads are accepted every cycle; there is no `accel_rd_ready` signal.

### `window_generator`

Connect `image_rd_en` to `image_ram.accel_rd_en`, `image_addr` to `image_ram.accel_addr`, `image_data` to `image_ram.accel_rdata`, and `image_rd_valid` to `image_ram.accel_rvalid`.

The window is packed as `{P8,P7,...,P0}`. Thus `m_axis_tdata[7:0]` is the top-left pixel and `m_axis_tdata[71:64]` is the bottom-right pixel. `TLAST` marks the final valid 3x3 window. The line buffers are synchronous and are deliberately not reset so that Quartus can infer embedded RAM.

### `conv_pe`

- `s_axis_tdata` is 72 bits: nine unsigned 8-bit pixels.
- `weights[0:8]` are signed 8-bit coefficients.
- Output is a signed 20-bit convolution sum.
- Five elastic pipeline stages preserve data and `TLAST` during stalls.
- Keep weights constant for the duration of a frame.

### `quantizer`

- Input is signed 20-bit by default; output is unsigned 8-bit.
- `quant_shift` is 0..31.
- Rounding is nearest with ties away from zero, followed by arithmetic scaling and saturation to 0..255.
- It has two elastic stages and propagates `TLAST`.

### `sync_fifo`

Stores `{TLAST,TDATA}`. `DEPTH` must be a power of two and at least 2. Its read data is asynchronous from the memory array, so Quartus may implement a small FIFO in logic rather than an M9K; inspect the synthesis report. A synchronous-read M9K FIFO can be substituted later if required.

### `result_writer`

Set `FRAME_PIXELS = (IMAGE_WIDTH-2)*(IMAGE_HEIGHT-2)`. The writer asserts `ram_wr_en` only for an accepted input beat. The RAM samples that write on the same rising edge; `done` becomes visible after that edge, so the final write has committed before `done` is observed.

### `result_ram`

- Accelerator write address is a byte address.
- CPU address is a 32-bit-word index.
- CPU reads return one cycle later with `cpu_rvalid`.
- Do not read a word from the CPU port on the same cycle the accelerator writes a byte in that same word. Also avoid simultaneous CPU and accelerator writes to the same word; define arbitration before integrating the CPU bus.

## Default capacity

The default image RAM is 16,384 x 32 bits = 64 KiB, enough for a 256x256 8-bit image. The output RAM has the same capacity. A 256x256 input produces 254x254 = 64,516 output pixels, which fits in 64 KiB.

## Integration cautions

1. Connect the ready signal of each stage to the preceding stage's `TREADY` input.
2. Connect `window_generator.done` only as an indication that the final window has left that module. Overall accelerator completion should be based on `result_writer.done` (and its error flag), not on the window generator alone.
3. `result_writer.done` is sticky until the next `start`; `window_generator.done` is sticky until the next `start`.
4. The `image_ram` and `result_ram` CPU ports are simple synchronous RAM ports, not a complete PicoRV32 `mem_valid/mem_ready` bridge. Add an interconnect/response FSM for PicoRV32.
5. The RAM contents are not reset. Load the input image before starting the accelerator.
6. This RTL has not been compiled or simulated in this environment because no SystemVerilog compiler/simulator is installed. Run Quartus Analysis & Synthesis and a self-checking testbench before programming the FPGA.
