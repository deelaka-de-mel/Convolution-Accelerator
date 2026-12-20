// Standalone SoC for Terasic DE2-115 / Cyclone IV E EP4CE115F29C7.
// KEY[0] is active-low reset. UART is on GPIO header pins (see .qsf).
//
// 512x512 version: result is computed in place inside image_ram.
module soc_top #(
    parameter int IMAGE_WIDTH = 512,
    parameter int IMAGE_HEIGHT = 512,
    parameter PROGRAM_HEX = "firmware.hex"
) (
    input logic CLOCK_50,
    input logic [0:0] KEY,
    input logic UART_RXD,
    output logic UART_TXD,
    output logic [7:0] LEDG,
    input logic [2:0] SW,
    output logic [6:0] HEX0,
    output logic [6:0] HEX1,
    output logic [6:0] HEX2,
    output logic [6:0] HEX3,
    output logic [6:0] HEX4,
    output logic [6:0] HEX5,
    output logic [6:0] HEX6,
    output logic [6:0] HEX7
);
    // Word-address width actually used by the image RAM (16 bits for 512x512).
    localparam int CORE_AW = $clog2((IMAGE_WIDTH*IMAGE_HEIGHT + 3) / 4);

    logic clk, rst;
    logic [1:0] reset_sync;
    assign clk = CLOCK_50;
    always_ff @(posedge clk or negedge KEY[0]) begin
        if (!KEY[0]) reset_sync <= 2'b11;
        else reset_sync <= {reset_sync[0],1'b0};
    end
    assign rst = reset_sync[1];

    logic mem_valid, mem_instr, mem_ready;
    logic [31:0] mem_addr, mem_wdata, mem_rdata;
    logic [3:0] mem_wstrb;
    logic trap;

    picorv32 #(
        .PROGADDR_RESET(32'h0000_0000),
        .STACKADDR(32'h0001_0000),
        .COMPRESSED_ISA(0),
        .ENABLE_MUL(0),
        .ENABLE_DIV(0),
        .ENABLE_IRQ(0),
        .ENABLE_COUNTERS(0)
    ) u_cpu (
        .clk(clk), .resetn(!rst), .trap(trap),
        .mem_valid(mem_valid), .mem_instr(mem_instr),
        .mem_ready(mem_ready), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_rdata(mem_rdata),
        .irq(32'b0),
        .pcpi_wr(1'b0), .pcpi_rd(32'b0), .pcpi_wait(1'b0), .pcpi_ready(1'b0)
    );

    logic reg_valid, reg_ready;
    logic [7:0] reg_addr;
    logic [31:0] reg_wdata, reg_rdata;
    logic [3:0] reg_wstrb;
    logic uart_valid, uart_ready;
    logic [7:0] uart_addr;
    logic [31:0] uart_wdata, uart_rdata;
    logic [3:0] uart_wstrb;

    logic prog_cpu_en,prog_cpu_wr_en,prog_cpu_rvalid;
    logic [13:0] prog_cpu_addr;
    logic [3:0] prog_cpu_wstrb;
    logic [31:0] prog_cpu_wdata,prog_cpu_rdata;
    logic image_cpu_en,image_cpu_wr_en,image_cpu_rvalid;
    logic [17:0] image_cpu_addr;
    logic [3:0] image_cpu_wstrb;
    logic [31:0] image_cpu_wdata,image_cpu_rdata;
    logic result_cpu_en,result_cpu_wr_en,result_cpu_rvalid;
    logic [17:0] result_cpu_addr;
    logic [3:0] result_cpu_wstrb;
    logic [31:0] result_cpu_wdata,result_cpu_rdata;
    logic signed [7:0] weights [0:8];
    logic [4:0] quant_shift;
    logic start,busy,done,error,windows_done;
    logic pixel_written, tx_busy;

    soc_interconnect u_bus (
        .clk(clk),.rst(rst),.accel_busy(busy),
        .mem_valid(mem_valid),.mem_addr(mem_addr),
        .mem_wdata(mem_wdata),.mem_wstrb(mem_wstrb),
        .mem_ready(mem_ready),.mem_rdata(mem_rdata),
        .reg_valid(reg_valid),.reg_addr(reg_addr),.reg_wdata(reg_wdata),
        .reg_wstrb(reg_wstrb),.reg_ready(reg_ready),.reg_rdata(reg_rdata),
        .uart_valid(uart_valid),.uart_addr(uart_addr),.uart_wdata(uart_wdata),
        .uart_wstrb(uart_wstrb),.uart_ready(uart_ready),.uart_rdata(uart_rdata),
        .prog_cpu_en(prog_cpu_en),.prog_cpu_wr_en(prog_cpu_wr_en),
        .prog_cpu_wstrb(prog_cpu_wstrb),.prog_cpu_addr(prog_cpu_addr),
        .prog_cpu_wdata(prog_cpu_wdata),.prog_cpu_rdata(prog_cpu_rdata),
        .prog_cpu_rvalid(prog_cpu_rvalid),
        .image_cpu_en(image_cpu_en),.image_cpu_wr_en(image_cpu_wr_en),
        .image_cpu_wstrb(image_cpu_wstrb),.image_cpu_addr(image_cpu_addr),
        .image_cpu_wdata(image_cpu_wdata),.image_cpu_rdata(image_cpu_rdata),
        .image_cpu_rvalid(image_cpu_rvalid),
        .result_cpu_en(result_cpu_en),.result_cpu_wr_en(result_cpu_wr_en),
        .result_cpu_wstrb(result_cpu_wstrb),.result_cpu_addr(result_cpu_addr),
        .result_cpu_wdata(result_cpu_wdata),.result_cpu_rdata(result_cpu_rdata),
        .result_cpu_rvalid(result_cpu_rvalid)
    );

    program_ram u_program (
        .clk(clk),.rst(rst),.cpu_en(prog_cpu_en),
        .cpu_wr_en(prog_cpu_wr_en),.cpu_wstrb(prog_cpu_wstrb),
        .cpu_addr(prog_cpu_addr),.cpu_wdata(prog_cpu_wdata),
        .cpu_rdata(prog_cpu_rdata),.cpu_rvalid(prog_cpu_rvalid)
    );

    accelerator_regs #(.IMG_WIDTH(IMAGE_WIDTH),.IMG_HEIGHT(IMAGE_HEIGHT)) u_regs (
        .clk(clk),.rst(rst),.reg_valid(reg_valid),.reg_addr(reg_addr),
        .reg_wdata(reg_wdata),.reg_wstrb(reg_wstrb),
        .reg_ready(reg_ready),.reg_rdata(reg_rdata),
        .weights(weights),.quant_shift(quant_shift),.start(start),
        .busy(busy),.done(done),.error(error)
    );

    uart_mmio u_uart (
        .clk(clk),.rst(rst),.valid(uart_valid),.addr(uart_addr),
        .wdata(uart_wdata),.wstrb(uart_wstrb),
        .ready(uart_ready),.rdata(uart_rdata),
        .rx(UART_RXD),.tx(UART_TXD),.tx_busy(tx_busy)
    );

    conv_accelerator_core #(
        .IMAGE_WIDTH(IMAGE_WIDTH),.IMAGE_HEIGHT(IMAGE_HEIGHT)
    ) u_accelerator (
        .clk(clk),.rst(rst),.start(start),
        .weights(weights),.quant_shift(quant_shift),
        .image_cpu_en(image_cpu_en),.image_cpu_wr_en(image_cpu_wr_en),
        .image_cpu_wstrb(image_cpu_wstrb),.image_cpu_addr(image_cpu_addr[CORE_AW-1:0]),
        .image_cpu_wdata(image_cpu_wdata),.image_cpu_rdata(image_cpu_rdata),
        .image_cpu_rvalid(image_cpu_rvalid),
        .result_cpu_en(result_cpu_en),.result_cpu_wr_en(result_cpu_wr_en),
        .result_cpu_wstrb(result_cpu_wstrb),.result_cpu_addr(result_cpu_addr[CORE_AW-1:0]),
        .result_cpu_wdata(result_cpu_wdata),.result_cpu_rdata(result_cpu_rdata),
        .result_cpu_rvalid(result_cpu_rvalid),
        .busy(busy),.done(done),.error(error),.windows_done(windows_done),.pixel_written(pixel_written)
    );

    display_dashboard #(
        .IMAGE_BYTES(IMAGE_WIDTH * IMAGE_HEIGHT),
        .RESULT_BYTES((IMAGE_WIDTH-2) * (IMAGE_HEIGHT-2))
    ) u_dashboard (
        .clk(clk), .rst(rst), .switches(SW),
        .image_write(image_cpu_wr_en), .image_wstrb(image_cpu_wstrb),
        .first_word(image_cpu_addr == 0),
        .start(start), .busy(busy), .done(done), .error(error),
        .pixel_written(pixel_written),
        .tx_launch(uart_valid && uart_ready && uart_addr == 0 && uart_wstrb[0]),
        .tx_data(uart_wdata[7:0]), .tx_busy(tx_busy),
        .segments({HEX7, HEX6, HEX5, HEX4, HEX3, HEX2, HEX1, HEX0})
    );

    assign LEDG = {4'b0,trap,error,done,busy};
endmodule
