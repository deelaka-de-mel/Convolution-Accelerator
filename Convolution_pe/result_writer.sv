// -----------------------------------------------------------------------------
// result_writer
//
// Takes the pixel stream coming out of conv_core (AXI-Stream style) and writes
// it, one pixel per cycle, into the result RAM in raster order.
//
//   - Pixel k of the frame is written to address k.
//   - Armed by a one-cycle `start` pulse; accepts data only while `busy`.
//   - The beat carrying tlast ends the frame: busy -> 0, done -> 1.
//   - `err` is set if the frame length is wrong (too short, too long) or if
//     extra pixels arrive after the buffer is full. Extra pixels are never
//     written (the counter saturates at FRAME_PIXELS instead of wrapping).
//   - `done` and `err` stay set until the next `start`.
//
// IMG_WIDTH / IMG_HEIGHT are the INPUT image size (same numbers the window
// generator uses). The output frame is (IMG_WIDTH-2) x (IMG_HEIGHT-2) because
// only full 3x3 windows are produced.
//
// The parameters below the first three are DERIVED. Do not override them.
// -----------------------------------------------------------------------------
module result_writer #(
    parameter int DATA_WIDTH   = 8,
    parameter int IMG_WIDTH    = 256,
    parameter int IMG_HEIGHT   = 256,

    // derived - do not override
    parameter int OUT_WIDTH    = IMG_WIDTH  - 2,
    parameter int OUT_HEIGHT   = IMG_HEIGHT - 2,
    parameter int FRAME_PIXELS = OUT_WIDTH * OUT_HEIGHT,
    parameter int ADDR_WIDTH   = $clog2(FRAME_PIXELS),
    parameter int CNT_W        = $clog2(FRAME_PIXELS + 1)
)(
    input  logic                  clk,
    input  logic                  rst,          // synchronous, active high

    // ---------------- stream in (from conv_core) ----------------
    input  logic [DATA_WIDTH-1:0] s_axis_tdata,
    input  logic                  s_axis_tvalid,
    output logic                  s_axis_tready,
    input  logic                  s_axis_tlast,

    // ---------------- control / status ----------------
    input  logic                  start,        // 1-cycle pulse, ignored while busy
    output logic                  busy,
    output logic                  done,         // sticky until next start
    output logic                  err,          // sticky until next start

    // ---------------- result RAM write port (all registered) ----------------
    output logic                  mem_we,
    output logic [ADDR_WIDTH-1:0] mem_addr,
    output logic [DATA_WIDTH-1:0] mem_data
);

    // wr_addr = number of pixels written so far = address of the next pixel.
    // It is one bit wider than mem_addr so it can hold FRAME_PIXELS itself
    // (the "buffer full" value).
    logic [CNT_W-1:0] wr_addr;

    logic accept;
    logic in_range;

    localparam logic [CNT_W-1:0] FRAME_PIXELS_C = CNT_W'(FRAME_PIXELS);
    localparam logic [CNT_W-1:0] LAST_ADDR_C    = CNT_W'(FRAME_PIXELS - 1);

    // Only take data while a frame is in progress.
    assign s_axis_tready = busy;
    assign accept        = s_axis_tvalid & s_axis_tready;
    assign in_range      = (wr_addr < FRAME_PIXELS_C);

    // ------------------------------------------------------------------
    // Control state: has reset
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            busy    <= 1'b0;
            done    <= 1'b0;
            err     <= 1'b0;
            wr_addr <= '0;
            mem_we  <= 1'b0;
        end else begin
            mem_we <= 1'b0;                     // default: no write this cycle

            if (start && !busy) begin
                // arm for a new frame
                busy    <= 1'b1;
                done    <= 1'b0;
                err     <= 1'b0;
                wr_addr <= '0;
            end else if (accept) begin
                if (in_range) begin
                    mem_we  <= 1'b1;            // write this pixel
                    wr_addr <= wr_addr + 1'b1;
                end else begin
                    err <= 1'b1;                // buffer already full: too many pixels
                end

                if (s_axis_tlast) begin
                    busy <= 1'b0;
                    done <= 1'b1;               // rises together with the last mem_we
                    // On the last beat of a correct frame, wr_addr (still the
                    // pre-increment value) must equal FRAME_PIXELS-1.
                    if (wr_addr != LAST_ADDR_C)
                        err <= 1'b1;
                end
            end
        end
    end


    // Data path: no reset. Meaningful only when mem_we = 1.

    always_ff @(posedge clk) begin
        if (accept) begin
            mem_addr <= wr_addr[ADDR_WIDTH-1:0];
            mem_data <= s_axis_tdata;
        end
    end

endmodule