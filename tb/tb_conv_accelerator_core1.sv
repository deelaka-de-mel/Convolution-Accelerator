
timeunit 1ns;
timeprecision 1ps;

module tb_conv_accelerator_core;

    parameter int IMAGE_WIDTH  = 5;
    parameter int IMAGE_HEIGHT = 5;
    parameter int RAM_WORDS    = 8;
    parameter int FIFO_DEPTH   = 32;

    parameter int IMAGE_ADDR_W =
        $clog2(IMAGE_WIDTH * IMAGE_HEIGHT);

    parameter int FRAME_PIXELS =
        (IMAGE_WIDTH - 2) * (IMAGE_HEIGHT - 2);

    logic clk, rst, start;

    logic signed [7:0] weights [0:8];
    logic [4:0] quant_shift;

    logic image_cpu_en;
    logic image_cpu_wr_en;
    logic [3:0] image_cpu_wstrb;
    logic [$clog2(RAM_WORDS)-1:0] image_cpu_addr;
    logic [31:0] image_cpu_wdata;
    logic [31:0] image_cpu_rdata;
    logic image_cpu_rvalid;

    logic result_cpu_en;
    logic result_cpu_wr_en;
    logic [3:0] result_cpu_wstrb;
    logic [$clog2(RAM_WORDS)-1:0] result_cpu_addr;
    logic [31:0] result_cpu_wdata;
    logic [31:0] result_cpu_rdata;
    logic result_cpu_rvalid;

    logic busy;
    logic done;
    logic error;
    logic windows_done;

    logic [7:0] expected [0:FRAME_PIXELS-1];

    conv_accelerator_core #(
        .IMAGE_WIDTH(IMAGE_WIDTH),
        .IMAGE_HEIGHT(IMAGE_HEIGHT),
        .RAM_WORDS(RAM_WORDS),
        .FIFO_DEPTH(FIFO_DEPTH),
        .IMAGE_ADDR_W(IMAGE_ADDR_W),
        .FRAME_PIXELS(FRAME_PIXELS)
    ) dut (
        .clk(clk),
        .rst(rst),
        .start(start),
        .weights(weights),
        .quant_shift(quant_shift),

        .image_cpu_en(image_cpu_en),
        .image_cpu_wr_en(image_cpu_wr_en),
        .image_cpu_wstrb(image_cpu_wstrb),
        .image_cpu_addr(image_cpu_addr),
        .image_cpu_wdata(image_cpu_wdata),
        .image_cpu_rdata(image_cpu_rdata),
        .image_cpu_rvalid(image_cpu_rvalid),

        .result_cpu_en(result_cpu_en),
        .result_cpu_wr_en(result_cpu_wr_en),
        .result_cpu_wstrb(result_cpu_wstrb),
        .result_cpu_addr(result_cpu_addr),
        .result_cpu_wdata(result_cpu_wdata),
        .result_cpu_rdata(result_cpu_rdata),
        .result_cpu_rvalid(result_cpu_rvalid),

        .busy(busy),
        .done(done),
        .error(error),
        .windows_done(windows_done)
    );

    initial clk = 0;
    always #10 clk = ~clk;

    initial begin
        rst = 1;
        start = 0;

        image_cpu_en = 0;
        image_cpu_wr_en = 0;
        image_cpu_wstrb = 4'b0000;
        image_cpu_addr = 0;
        image_cpu_wdata = 0;

        result_cpu_en = 0;
        result_cpu_wr_en = 0;
        result_cpu_wstrb = 4'b0000;
        result_cpu_addr = 0;
        result_cpu_wdata = 0;

        // Kernel:
        //
        //  0   2   0
        //  0  -1   0
        //  0   0   0

        weights[0] =  8'sd0;
        weights[1] =  8'sd2;
        weights[2] =  8'sd0;

        weights[3] =  8'sd0;
        weights[4] = -8'sd1;
        weights[5] =  8'sd0;

        weights[6] =  8'sd0;
        weights[7] =  8'sd0;
        weights[8] =  8'sd0;

        quant_shift = 5'd1;

        // Expected quantized output:
        //
        //  0  0  0
        //  1  2  2
        //  4  4  5

        expected = '{
            8'd0, 8'd0, 8'd0,
            8'd1, 8'd2, 8'd2,
            8'd4, 8'd4, 8'd5
        };

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 0;

        // Input image: pixels 1 to 25

        write_image_word(0, 32'h04030201);
        write_image_word(1, 32'h08070605);
        write_image_word(2, 32'h0c0b0a09);
        write_image_word(3, 32'h100f0e0d);
        write_image_word(4, 32'h14131211);
        write_image_word(5, 32'h18171615);
        write_image_word(6, 32'h00000019);

        $display("Image loaded");
        $display("Testing signed convolution and saturation");

        start_accelerator();

        wait_for_done();

        check_results();

        $display("PASS: Signed convolution and quantization test");

        $finish;
    end

    task automatic write_image_word(
        input logic [$clog2(RAM_WORDS)-1:0] addr,
        input logic [31:0] data
    );
        @(negedge clk);

        image_cpu_addr = addr;
        image_cpu_wdata = data;
        image_cpu_en = 1;
        image_cpu_wr_en = 1;
        image_cpu_wstrb = 4'b1111;

        @(posedge clk);
        @(negedge clk);

        image_cpu_en = 0;
        image_cpu_wr_en = 0;
        image_cpu_wstrb = 4'b0000;
    endtask

    task automatic start_accelerator();
        @(negedge clk);
        start = 1;

        @(posedge clk);
        @(negedge clk);

        start = 0;
    endtask

    task automatic wait_for_done();
        int count = 0;

        while (done !== 1'b1) begin
            @(negedge clk);
            count++;

            if (count >= 1000)
                $fatal(1, "Timeout waiting for DONE");
        end

        if (error !== 1'b0)
            $fatal(1, "Accelerator reported an error");
    endtask

    task automatic read_result_word(
        input logic [$clog2(RAM_WORDS)-1:0] addr,
        output logic [31:0] data
    );
        @(negedge clk);

        result_cpu_addr = addr;
        result_cpu_en = 1;
        result_cpu_wr_en = 0;

        @(posedge clk);
        @(negedge clk);

        if (result_cpu_rvalid !== 1'b1)
            $fatal(1, "Result RAM read not valid");

        data = result_cpu_rdata;
        result_cpu_en = 0;
    endtask

    task automatic check_results();
        logic [31:0] word_data;
        logic [7:0] actual_pixel;

        for (int i = 0; i < FRAME_PIXELS; i++) begin

            read_result_word(i / 4, word_data);

            actual_pixel = word_data[8*(i%4) +: 8];

            $display(
                "Pixel %0d | Expected: %0d | Actual: %0d",
                i, expected[i], actual_pixel
            );

            if (actual_pixel !== expected[i])
                $fatal(
                    1,
                    "Mismatch at pixel %0d: expected %0d, got %0d",
                    i, expected[i], actual_pixel
                );
        end

        $display(
            "PASS: All %0d output pixels matched!",
            FRAME_PIXELS
        );
    endtask

endmodule
