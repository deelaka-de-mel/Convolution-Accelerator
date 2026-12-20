module tb_display_dashboard;
    logic clk = 0;
    always #10 clk = ~clk;
    logic rst = 1;
    logic [2:0] switches = 0;
    logic image_write = 0;
    logic [3:0] image_wstrb = 0;
    logic first_word = 0;
    logic start = 0, busy = 0, done = 0, error = 0;
    logic pixel_written = 0, tx_launch = 0, tx_busy = 0;
    logic [7:0] tx_data = 0;
    wire [55:0] segments;
    display_dashboard #(.IMAGE_BYTES(8), .RESULT_BYTES(3)) dut (.*);

    task automatic tick;
        @(posedge clk);
        @(negedge clk);
    endtask

    function automatic [3:0] digit(input [6:0] seg);
        case (seg)
            7'b1000000: digit = 0;
            7'b1111001: digit = 1;
            7'b0100100: digit = 2;
            7'b0110000: digit = 3;
            7'b0011001: digit = 4;
            7'b0010010: digit = 5;
            7'b0000010: digit = 6;
            7'b1111000: digit = 7;
            7'b0000000: digit = 8;
            7'b0010000: digit = 9;
            default: digit = 15;
        endcase
    endfunction

    task automatic check_display(input [2:0] mode, input integer expected);
        integer actual;
        switches = mode;
        repeat (70) tick();
        actual = 0;
        for (int i = 7; i >= 0; i--)
            actual = actual * 10 + int'(digit(segments[7*i +: 7]));
        if (actual != expected)
            $fatal(1, "mode %0d: expected %0d, got %0d", mode, expected, actual);
    endtask

    task automatic write_word(input logic first, input [3:0] strobe);
        image_write = 1;
        first_word = first;
        image_wstrb = strobe;
        tick();
        image_write = 0;
        first_word = 0;
    endtask

    task automatic transmit(input [7:0] data, input integer expected_before,
                            input integer expected_after);
        tx_launch = 1;
        tx_data = data;
        tick();
        tx_launch = 0;
        tx_busy = 1;
        tick();
        check_display(4, expected_before);
        tx_busy = 0;
        tick();
        check_display(4, expected_after);
    endtask

    initial begin
        repeat (2) tick();
        rst = 0;
        write_word(1, 4'b1111);
        check_display(0, 4);
        write_word(0, 4'b0011);
        write_word(0, 4'b1100);
        check_display(0, 8);

        start = 1;
        tick();
        start = 0;
        busy = 1;
        pixel_written = 1;
        repeat (3) tick();
        pixel_written = 0;
        repeat (49997) tick();
        busy = 0;
        done = 1;
        tick();

        check_display(0, 8);
        check_display(1, 3);
        check_display(2, 50000);
        check_display(3, 1);
        check_display(5, 3000);
        check_display(6, 1000);
        check_display(7, 1);

        transmit(8'h5A, 0, 0); // status
        transmit(8'h00, 0, 1);
        transmit(8'h5A, 1, 2); // same value, now payload
        transmit(8'hEE, 2, 3); // likewise a payload byte
        check_display(0, 8);
        check_display(2, 50000);
        check_display(5, 3000);

        write_word(1, 4'b0001);
        check_display(0, 1);
        check_display(1, 0);
        check_display(2, 0);
        check_display(3, 0);
        check_display(4, 0);
        check_display(5, 0);
        check_display(6, 0);
        check_display(7, 1);
        rst = 1;
        tick();
        rst = 0;
        check_display(7, 0);
        $display("PASS: all dashboard modes, UART stop-bit counting, retention and reset");
        $finish;
    end
endmodule
