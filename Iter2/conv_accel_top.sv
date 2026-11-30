// -----------------------------------------------------------------------------
// conv_accel_top
//
// image_ram -> window_generator -> conv_core -> result_writer -> result_ram
//
// Purely structural glue:
//   * one `start` (level or pulse; the rising edge starts a frame) arms both the
//     window generator and the result writer
//   * re-packs the 3x3 window into the agreed contract order
//         window[i] = bits [8*i +: 8], i = 0 is the TOP-LEFT pixel, row-major
//   * exports the WRITER's busy/done/err as the accelerator status
//     (window_generator.done only means "last window handed to conv_core")
//
// Both RAMs are hard-wired to 16-bit byte addresses (256 x 256 images).
// -----------------------------------------------------------------------------
module conv_accel_top #(
    parameter int IMG_WIDTH         = 256,
    parameter int IMG_HEIGHT        = 256,
    parameter int FIFO_DEPTH        = 32,
    parameter int ALMOST_FULL_LEVEL = 20,

    // 0 = window_generator already packs in contract order (top-left in the LSBs).
    //     This is the CORRECTED window_generator.sv.
    // 1 = the ORIGINAL window_generator (top-left in the MSBs).
    // Never use 1 with the corrected file: the order would be reversed twice.
    parameter bit WIN_PACK_REVERSED = 1'b0
)(
    input  logic         clk,
    input  logic         rst,                 // synchronous, active high

    // ---------------- control / status ----------------
    input  logic         start,               // rising edge starts one frame
    input  logic [71:0]  weights_flat,        // 9 signed 8-bit weights, weight[0] = top-left
    output logic         busy,
    output logic         done,                // frame fully written to the result RAM
    output logic         err,                 // frame length error from result_writer

    // ---------------- CPU bus: image RAM (load the image) ----------------
    input  logic         img_sel,
    input  logic [31:0]  img_mem_addr,
    input  logic [31:0]  img_mem_wdata,
    input  logic [3:0]   img_mem_wstrb,
    output logic [31:0]  img_mem_rdata,
    output logic         img_mem_ready,

    // ---------------- CPU bus: result RAM (read the result) ----------------
    input  logic         res_sel,
    input  logic [31:0]  res_mem_addr,
    output logic [31:0]  res_mem_rdata,
    output logic         res_mem_ready
);

    // ------------------------------------------------------------------
    // Derived widths
    // ------------------------------------------------------------------
    localparam int ADDR_W     = $clog2(IMG_WIDTH * IMG_HEIGHT);
    localparam int RES_ADDR_W = $clog2((IMG_WIDTH - 2) * (IMG_HEIGHT - 2));

    // synthesis translate_off
    initial begin
        if (ADDR_W != 16 || RES_ADDR_W != 16)
            $error("conv_accel_top: image_ram/result_ram are hard-wired for 16-bit byte addresses (256x256).");
    end
    // synthesis translate_on

    // ------------------------------------------------------------------
    // One start event for both blocks
    // ------------------------------------------------------------------
    logic start_q, start_pulse;

    always_ff @(posedge clk) begin
        if (rst) start_q <= 1'b0;
        else     start_q <= start;
    end

    assign start_pulse = start & ~start_q;

    // ------------------------------------------------------------------
    // Wires, named <producer>_<signal>
    // ------------------------------------------------------------------

    // image_ram <-> window_generator
    logic [ADDR_W-1:0] gen_image_addr;
    logic [7:0]        ram_image_data;

    // window_generator -> conv_core (3x3 windows)
    logic [71:0]       win_tdata;          // as produced by window_generator
    logic [71:0]       win_for_core;       // re-packed into contract order
    logic              win_tvalid;
    logic              win_tready;         // driven by conv_core
    logic              win_tlast;
    logic              gen_done;           // not exported, see header

    // conv_core -> result_writer (result pixels)
    logic [7:0]        core_tdata;
    logic              core_tvalid;
    logic              core_tready;        // driven by result_writer
    logic              core_tlast;

    // result_writer -> result_ram
    logic                  wr_we;
    logic [RES_ADDR_W-1:0] wr_addr;
    logic [7:0]            wr_data;

    // result_writer status
    logic wr_busy, wr_done, wr_err;

    // ------------------------------------------------------------------
    // 1) Image RAM
    // ------------------------------------------------------------------
    image_ram u_image_ram (
        .clk        (clk),

        .sel        (img_sel),
        .mem_addr   (img_mem_addr),
        .mem_wdata  (img_mem_wdata),
        .mem_wstrb  (img_mem_wstrb),
        .mem_rdata  (img_mem_rdata),
        .mem_ready  (img_mem_ready),

        .read_addr  (16'(gen_image_addr)),
        .read_data  (ram_image_data)
    );

    // ------------------------------------------------------------------
    // 2) Window generator (reads the image, produces 3x3 windows)
    // ------------------------------------------------------------------
    window_generator #(
        .IMAGE_WIDTH  (IMG_WIDTH),
        .IMAGE_HEIGHT (IMG_HEIGHT),
        .DATA_WIDTH   (8),
        .ADDR_WIDTH   (ADDR_W)
    ) u_window_gen (
        .clk           (clk),
        .reset         (rst),
        .start         (start_pulse),

        .image_addr    (gen_image_addr),
        .image_data    (ram_image_data),

        .m_axis_tdata  (win_tdata),
        .m_axis_tvalid (win_tvalid),
        .m_axis_tready (win_tready),
        .m_axis_tlast  (win_tlast),

        .done          (gen_done)
    );

    // Re-pack to contract order: window[i] at [8*i +: 8], i = 0 top-left
    always_comb begin
        for (int i = 0; i < 9; i++) begin
            if (WIN_PACK_REVERSED)
                win_for_core[8*i +: 8] = win_tdata[8*(8-i) +: 8];
            else
                win_for_core[8*i +: 8] = win_tdata[8*i +: 8];
        end
    end

    // ------------------------------------------------------------------
    // 3) Convolution core (conv_pe + quantizer + output FIFO)
    // ------------------------------------------------------------------
    conv_core #(
        .FIFO_DEPTH        (FIFO_DEPTH),
        .ALMOST_FULL_LEVEL (ALMOST_FULL_LEVEL)
    ) u_conv_core (
        .clk          (clk),
        .rst          (rst),

        .weights_flat (weights_flat),

        .s_data       (win_for_core),
        .s_valid      (win_tvalid),
        .s_ready      (win_tready),
        .s_last       (win_tlast),

        .m_data       (core_tdata),
        .m_valid      (core_tvalid),
        .m_ready      (core_tready),
        .m_last       (core_tlast)
    );

    // ------------------------------------------------------------------
    // 4) Result writer
    // ------------------------------------------------------------------
    result_writer #(
        .DATA_WIDTH (8),
        .IMG_WIDTH  (IMG_WIDTH),
        .IMG_HEIGHT (IMG_HEIGHT)
    ) u_result_writer (
        .clk           (clk),
        .rst           (rst),

        .s_axis_tdata  (core_tdata),
        .s_axis_tvalid (core_tvalid),
        .s_axis_tready (core_tready),
        .s_axis_tlast  (core_tlast),

        .start         (start_pulse),
        .busy          (wr_busy),
        .done          (wr_done),
        .err           (wr_err),

        .mem_we        (wr_we),
        .mem_addr      (wr_addr),
        .mem_data      (wr_data)
    );

    // ------------------------------------------------------------------
    // 5) Result RAM
    // ------------------------------------------------------------------
    result_ram u_result_ram (
        .clk       (clk),

        .wr_we     (wr_we),
        .wr_addr   (16'(wr_addr)),
        .wr_data   (wr_data),

        .sel       (res_sel),
        .mem_addr  (res_mem_addr),
        .mem_rdata (res_mem_rdata),
        .mem_ready (res_mem_ready)
    );

    // ------------------------------------------------------------------
    // Status exported to the CPU / CSR block
    // ------------------------------------------------------------------
    assign busy = wr_busy;
    assign done = wr_done;
    assign err  = wr_err;

endmodule