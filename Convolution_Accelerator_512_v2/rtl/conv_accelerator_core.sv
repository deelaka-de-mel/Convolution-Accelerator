// Datapath integration wrapper for the standalone modules.
// This is not a PicoRV32 bus interconnect or memory-mapped register block.
//
// 512x512 version: the result is written in place into image_ram (no
// result_ram). The image and result CPU ports are kept so soc_interconnect
// and soc_top keep the same interface; both ports reach the same RAM, so
// result byte k is at offset k of either CPU window.
module conv_accelerator_core #(
    parameter int IMAGE_WIDTH  = 512,
    parameter int IMAGE_HEIGHT = 512,
    parameter int RAM_WORDS    = (IMAGE_WIDTH*IMAGE_HEIGHT + 3) / 4,
    parameter int FIFO_DEPTH   = 32,
    parameter int IMAGE_ADDR_W = $clog2(IMAGE_WIDTH*IMAGE_HEIGHT),
    parameter int FRAME_PIXELS = (IMAGE_WIDTH-2)*(IMAGE_HEIGHT-2)
) (
    input logic clk,
    input logic rst,
    input logic start,

    input logic signed [7:0] weights [0:8],
    input logic [4:0] quant_shift,

    // CPU port, input-image window. cpu_addr is a 32-bit word index.
    input  logic        image_cpu_en,
    input  logic        image_cpu_wr_en,
    input  logic [3:0]  image_cpu_wstrb,
    input  logic [$clog2(RAM_WORDS)-1:0] image_cpu_addr,
    input  logic [31:0] image_cpu_wdata,
    output logic [31:0] image_cpu_rdata,
    output logic        image_cpu_rvalid,

    // CPU port, result window (same physical RAM). 32-bit word index.
    input  logic        result_cpu_en,
    input  logic        result_cpu_wr_en,
    input  logic [3:0]  result_cpu_wstrb,
    input  logic [$clog2(RAM_WORDS)-1:0] result_cpu_addr,
    input  logic [31:0] result_cpu_wdata,
    output logic [31:0] result_cpu_rdata,
    output logic        result_cpu_rvalid,

    output logic busy,
    output logic done,
    output logic error,
    output logic windows_done,
    output logic pixel_written
);
    logic image_rd_en;
    logic [IMAGE_ADDR_W-1:0] image_rd_addr;
    logic [7:0] image_rd_data;
    logic image_rd_valid;

    logic [71:0] win_data;
    logic win_valid, win_ready, win_last;
    logic win_error;

    logic signed [19:0] pe_data;
    logic pe_valid, pe_ready, pe_last;

    logic [7:0] quant_data;
    logic quant_valid, quant_ready, quant_last;

    logic [7:0] fifo_data;
    logic fifo_valid, fifo_ready, fifo_last;
    logic fifo_full, fifo_empty;
    logic [$clog2(FIFO_DEPTH):0] fifo_occupancy;

    logic ram_wr_en;
    logic [IMAGE_ADDR_W-1:0] ram_wr_addr;
    logic [7:0] ram_wr_data;
    logic writer_busy, writer_done, writer_error;

    // ---- merge the two CPU windows onto the one RAM CPU port ------------
    // soc_interconnect never enables both in the same cycle.
    logic        ram_cpu_en, ram_cpu_wr_en, ram_cpu_rvalid;
    logic [3:0]  ram_cpu_wstrb;
    logic [$clog2(RAM_WORDS)-1:0] ram_cpu_addr;
    logic [31:0] ram_cpu_wdata, ram_cpu_rdata;

    assign ram_cpu_en    = image_cpu_en | result_cpu_en;
    assign ram_cpu_wr_en = image_cpu_wr_en | result_cpu_wr_en;
    assign ram_cpu_wstrb = image_cpu_en ? image_cpu_wstrb : result_cpu_wstrb;
    assign ram_cpu_addr  = image_cpu_en ? image_cpu_addr  : result_cpu_addr;
    assign ram_cpu_wdata = image_cpu_en ? image_cpu_wdata : result_cpu_wdata;

    assign image_cpu_rdata   = ram_cpu_rdata;
    assign result_cpu_rdata  = ram_cpu_rdata;
    assign image_cpu_rvalid  = ram_cpu_rvalid;
    assign result_cpu_rvalid = ram_cpu_rvalid;

    image_ram #(
        .WORDS(RAM_WORDS),
        .CPU_ADDR_W($clog2(RAM_WORDS)),
        .ACCEL_ADDR_W(IMAGE_ADDR_W)
    ) u_image_ram (
        .clk(clk), .rst(rst),
        .cpu_en(ram_cpu_en), .cpu_wr_en(ram_cpu_wr_en),
        .cpu_wstrb(ram_cpu_wstrb), .cpu_addr(ram_cpu_addr),
        .cpu_wdata(ram_cpu_wdata), .cpu_rdata(ram_cpu_rdata),
        .cpu_rvalid(ram_cpu_rvalid),
        .accel_rd_en(image_rd_en), .accel_addr(image_rd_addr),
        .accel_rdata(image_rd_data), .accel_rvalid(image_rd_valid),
        .accel_wr_en(ram_wr_en), .accel_wr_addr(ram_wr_addr),
        .accel_wdata(ram_wr_data)
    );

    window_generator #(
        .IMAGE_WIDTH(IMAGE_WIDTH), .IMAGE_HEIGHT(IMAGE_HEIGHT),
        .DATA_WIDTH(8), .ADDR_WIDTH(IMAGE_ADDR_W), .FIFO_DEPTH(16)
    ) u_window_generator (
        .clk(clk), .rst(rst), .start(start),
        .image_rd_en(image_rd_en), .image_addr(image_rd_addr),
        .image_data(image_rd_data), .image_rd_valid(image_rd_valid),
        .m_axis_tdata(win_data), .m_axis_tvalid(win_valid),
        .m_axis_tready(win_ready), .m_axis_tlast(win_last),
        .done(windows_done), .error(win_error)
    );

    conv_pe u_conv_pe (
        .clk(clk), .rst(rst),
        .s_axis_tdata(win_data), .s_axis_tvalid(win_valid),
        .s_axis_tready(win_ready), .s_axis_tlast(win_last),
        .m_axis_tdata(pe_data), .m_axis_tvalid(pe_valid),
        .m_axis_tready(pe_ready), .m_axis_tlast(pe_last),
        .weights(weights)
    );

    quantizer u_quantizer (
        .clk(clk), .rst(rst),
        .s_axis_tdata(pe_data), .s_axis_tvalid(pe_valid),
        .s_axis_tready(pe_ready), .s_axis_tlast(pe_last),
        .m_axis_tdata(quant_data), .m_axis_tvalid(quant_valid),
        .m_axis_tready(quant_ready), .m_axis_tlast(quant_last),
        .quant_shift(quant_shift)
    );

    sync_fifo #(.DATA_WIDTH(8), .DEPTH(FIFO_DEPTH)) u_result_fifo (
        .clk(clk), .rst(rst),
        .s_axis_tdata(quant_data), .s_axis_tvalid(quant_valid),
        .s_axis_tready(quant_ready), .s_axis_tlast(quant_last),
        .m_axis_tdata(fifo_data), .m_axis_tvalid(fifo_valid),
        .m_axis_tready(fifo_ready), .m_axis_tlast(fifo_last),
        .occupancy(fifo_occupancy), .full(fifo_full), .empty(fifo_empty)
    );

    // ram_addr = result index k = r*(W-2)+c, written into image_ram byte k.
    result_writer #(
        .FRAME_PIXELS(FRAME_PIXELS), .ADDR_WIDTH(IMAGE_ADDR_W)
    ) u_result_writer (
        .clk(clk), .rst(rst), .start(start && (IMAGE_WIDTH >= 3) && (IMAGE_HEIGHT >= 3) &&
              (IMAGE_WIDTH <= 1024) && (IMAGE_HEIGHT <= 1024)),
        .s_axis_tdata(fifo_data), .s_axis_tvalid(fifo_valid),
        .s_axis_tready(fifo_ready), .s_axis_tlast(fifo_last),
        .ram_wr_en(ram_wr_en), .ram_addr(ram_wr_addr), .ram_wdata(ram_wr_data),
        .busy(writer_busy), .done(writer_done), .error(writer_error)
    );

    assign pixel_written = ram_wr_en;
    assign busy = writer_busy;
    assign done = writer_done;
    assign error = win_error | writer_error;
endmodule
