
`timescale 1ns/1ps

module tb_accelerator_regs;

    localparam int IMG_WIDTH  = 5;
    localparam int IMG_HEIGHT = 5;

    localparam logic [7:0] REG_WEIGHT0      = 8'h00;
    localparam logic [7:0] REG_WEIGHT8      = 8'h20;
    localparam logic [7:0] REG_QUANT_SHIFT  = 8'h24;
    localparam logic [7:0] REG_IMAGE_WIDTH  = 8'h28;
    localparam logic [7:0] REG_IMAGE_HEIGHT = 8'h2C;
    localparam logic [7:0] REG_CONTROL      = 8'h30;
    localparam logic [7:0] REG_STATUS       = 8'h34;

    logic clk;
    logic rst;

    logic        reg_valid;
    logic [7:0]  reg_addr;
    logic [31:0] reg_wdata;
    logic [3:0]  reg_wstrb;
    logic        reg_ready;
    logic [31:0] reg_rdata;

    logic signed [7:0] weights [0:8];
    logic [4:0] quant_shift;
    logic start;
    logic busy;
    logic done;
    logic error;

    logic [31:0] read_data;

    int start_pulse_count = 0;

    accelerator_regs #(
        .IMG_WIDTH (IMG_WIDTH),
        .IMG_HEIGHT(IMG_HEIGHT)
    ) dut (
        .clk(clk),
        .rst(rst),

        .reg_valid(reg_valid),
        .reg_addr(reg_addr),
        .reg_wdata(reg_wdata),
        .reg_wstrb(reg_wstrb),
        .reg_ready(reg_ready),
        .reg_rdata(reg_rdata),

        .weights(weights),
        .quant_shift(quant_shift),
        .start(start),
        .busy(busy),
        .done(done),
        .error(error)
    );

    // 50 MHz clock
    initial clk = 1'b0;
    always #10 clk = ~clk;

    // Global simulation timeout
    initial begin
        #100000;
        $fatal(1, "GLOBAL TIMEOUT");
    end

    // Count START pulses
    always @(posedge clk) begin
        if (!rst && start)
            start_pulse_count <= start_pulse_count + 1;
    end

    // -------------------------------------------------
    // CPU WRITE TASK
    // -------------------------------------------------

    task automatic cpu_write(
        input logic [7:0] addr,
        input logic [31:0] data,
        input logic [3:0] wstrb
    );

        @(negedge clk);

        reg_addr  = addr;
        reg_wdata = data;
        reg_wstrb = wstrb;
        reg_valid = 1'b1;

        // Wait until the transaction is accepted
        do begin
            @(posedge clk);
        end while (reg_ready !== 1'b1);

        // Remove request after accepting edge
        @(negedge clk);

        reg_valid = 1'b0;
        reg_wstrb = 4'b0000;

    endtask

    // -------------------------------------------------
    // CPU READ TASK
    // -------------------------------------------------

    task automatic cpu_read(
        input logic [7:0] addr,
        output logic [31:0] data
    );

        @(negedge clk);

        reg_addr  = addr;
        reg_wstrb = 4'b0000;
        reg_valid = 1'b1;

        // Wait for an accepted read
        do begin
            @(posedge clk);
        end while (reg_ready !== 1'b1);

        // Read data is combinational in the DUT
        data = reg_rdata;

        @(negedge clk);

        reg_valid = 1'b0;

    endtask

    // -------------------------------------------------
    // MAIN TEST SEQUENCE
    // -------------------------------------------------

    initial begin

        rst       = 1'b1;
        reg_valid = 1'b0;
        reg_addr  = '0;
        reg_wdata = '0;
        reg_wstrb = '0;

        busy  = 1'b0;
        done  = 1'b0;
        error = 1'b0;

        // Reset
        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        // =============================================
        // TEST 1: RESET
        // =============================================

        $display("[TEST 1] Reset");

        for (int i = 0; i < 9; i++) begin
            if (weights[i] !== 8'sd0)
                $fatal(1, "Weight %0d not reset", i);
        end

        if (quant_shift !== 5'd0)
            $fatal(1, "quant_shift not reset");

        if (start !== 1'b0)
            $fatal(1, "start not reset");

        $display("PASS: Reset");

        // =============================================
        // TEST 2: WRITE AND READ NEGATIVE WEIGHT
        // =============================================

        $display("[TEST 2] Signed weight write/read");

        cpu_write(REG_WEIGHT0, 32'hFFFFFFFE, 4'b0001);

        if (weights[0] !== -8'sd2)
            $fatal(1, "Weight 0 write failed");

        cpu_read(REG_WEIGHT0, read_data);

        if (read_data !== 32'hFFFFFFFE)
            $fatal(1, "Weight 0 readback failed: %h", read_data);

        $display("PASS: Signed weight");

        // =============================================
        // TEST 3: ALL NINE WEIGHTS
        // =============================================

        $display("[TEST 3] All weight registers");

        for (int i = 0; i < 9; i++) begin
            cpu_write(8'(i*4), 32'(i+1), 4'b0001);
        end

        for (int i = 0; i < 9; i++) begin
            cpu_read(8'(i*4), read_data);

            if (read_data !== 32'(i+1))
                $fatal(1,
                    "Weight %0d mismatch: expected %0d, got %0d",
                    i, i+1, read_data
                );
        end

        $display("PASS: All nine weights");

        // =============================================
        // TEST 4: QUANTIZATION SHIFT
        // =============================================

        $display("[TEST 4] Quantization shift");

        cpu_write(REG_QUANT_SHIFT, 32'd7, 4'b0001);

        if (quant_shift !== 5'd7)
            $fatal(1, "quant_shift write failed");

        cpu_read(REG_QUANT_SHIFT, read_data);

        if (read_data !== 32'd7)
            $fatal(1, "quant_shift readback failed");

        $display("PASS: Quantization shift");

        // =============================================
        // TEST 5: IMAGE DIMENSIONS
        // =============================================

        $display("[TEST 5] Image dimensions");

        cpu_read(REG_IMAGE_WIDTH, read_data);

        if (read_data !== 32'(IMG_WIDTH))
            $fatal(1, "IMAGE_WIDTH incorrect");

        cpu_read(REG_IMAGE_HEIGHT, read_data);

        if (read_data !== 32'(IMG_HEIGHT))
            $fatal(1, "IMAGE_HEIGHT incorrect");

        $display("PASS: Image dimensions");

        // =============================================
        // TEST 6: STATUS REGISTER
        // =============================================

        $display("[TEST 6] STATUS register");

        busy  = 1'b1;
        done  = 1'b0;
        error = 1'b0;

        cpu_read(REG_STATUS, read_data);

        if (read_data !== 32'h00000001)
            $fatal(1, "STATUS busy read failed");

        busy  = 1'b0;
        done  = 1'b1;
        error = 1'b0;

        cpu_read(REG_STATUS, read_data);

        if (read_data !== 32'h00000002)
            $fatal(1, "STATUS done read failed");

        done  = 1'b0;
        error = 1'b1;

        cpu_read(REG_STATUS, read_data);

        if (read_data !== 32'h00000004)
            $fatal(1, "STATUS error read failed");

        error = 1'b0;

        $display("PASS: STATUS register");

        // =============================================
        // TEST 7: BYTE WRITE STROBE
        // =============================================

        $display("[TEST 7] Write strobe protection");

        // Only byte lane 1 enabled, so weight must not change
        cpu_write(REG_WEIGHT0, 32'h000000AA, 4'b0010);

        if (weights[0] !== 8'sd1)
            $fatal(1, "Weight modified with incorrect byte strobe");

        $display("PASS: Write strobe protection");

        // =============================================
        // TEST 8: WAIT UNTIL IDLE
        // =============================================

        $display("[TEST 8] Busy-state write stall");

        busy = 1'b1;

        fork
            begin
                // This write must wait until busy becomes 0
                cpu_write(REG_WEIGHT8, 32'd55, 4'b0001);
            end

            begin
                // Allow the write task to present its request
                @(negedge clk);
                #1;

                if (reg_ready !== 1'b0)
                    $fatal(1, "reg_ready should be 0 while busy");

                if (weights[8] !== 8'sd9)
                    $fatal(1, "Weight changed while busy");

                repeat (3) @(negedge clk);

                if (weights[8] !== 8'sd9)
                    $fatal(1, "Weight changed before accelerator became idle");

                // Accelerator becomes idle
                busy = 1'b0;
            end
        join

        if (weights[8] !== 8'sd55)
            $fatal(1, "Stalled write was not accepted");

        $display("PASS: Wait until idle");

        // =============================================
        // TEST 9: START PULSE
        // =============================================

        $display("[TEST 9] START pulse");

        if (start_pulse_count !== 0)
            $fatal(1, "Unexpected START pulse");

        cpu_write(REG_CONTROL, 32'h00000001, 4'b0001);

        // START should be high after the accepting clock
        if (start !== 1'b1)
            $fatal(1, "START did not assert");

        // Next rising edge should clear START
        @(posedge clk);
        @(negedge clk);

        if (start !== 1'b0)
            $fatal(1, "START did not return LOW");

        if (start_pulse_count !== 1)
            $fatal(1,
                "Expected one START pulse, observed %0d",
                start_pulse_count
            );

        $display("PASS: START pulse");

        // =============================================
        // ALL TESTS PASSED
        // =============================================

        $display("");
        $display("======================================");
        $display(" ALL ACCELERATOR REGISTER TESTS PASSED");
        $display("======================================");

        $finish;

    end

endmodule
