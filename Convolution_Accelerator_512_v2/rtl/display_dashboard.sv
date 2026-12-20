// Passive instrumentation for the existing UART image protocol.
module display_dashboard #(
    parameter int IMAGE_BYTES = 262144,
    parameter int RESULT_BYTES = 260100
) (
    input logic clk, rst,
    input logic [2:0] switches,
    input logic image_write,
    input logic [3:0] image_wstrb,
    input logic first_word,
    input logic start, busy, done, error, pixel_written,
    input logic tx_launch,
    input logic [7:0] tx_data,
    input logic tx_busy,
    output logic [55:0] segments
);
    localparam logic [31:0] DISPLAY_MAX = 32'd99999999;
    localparam logic [63:0] RATE_NUMERATOR = 64'd50000000 * RESULT_BYTES;
    logic [31:0] bytes_loaded, pixels, cycles, bytes_sent;
    logic [31:0] elapsed_us, elapsed_ms, frames;
    logic [5:0] sub_us;
    logic [9:0] sub_ms;
    logic [2:0] write_bytes;
    logic busy_d, tx_busy_d, header_seen, tx_payload;
    logic new_upload;
    logic [2:0] switch_meta, switch_sync;

    assign write_bytes = {2'b0,image_wstrb[0]} + {2'b0,image_wstrb[1]} +
                         {2'b0,image_wstrb[2]} + {2'b0,image_wstrb[3]};
    assign new_upload = image_write && first_word && image_wstrb[0] &&
                        (bytes_loaded >= IMAGE_BYTES);

    always_ff @(posedge clk) begin
        if (rst) begin
            switch_meta <= '0;
            switch_sync <= '0;
            busy_d <= 0;
            tx_busy_d <= 0;
            bytes_loaded <= 0;
            pixels <= 0;
            cycles <= 0;
            elapsed_us <= 0;
            elapsed_ms <= 0;
            sub_us <= 0;
            sub_ms <= 0;
            frames <= 0;
            bytes_sent <= 0;
            header_seen <= 0;
            tx_payload <= 0;
        end else begin
            switch_meta <= switches;
            switch_sync <= switch_meta;
            busy_d <= busy;
            tx_busy_d <= tx_busy;

            if (image_write) begin
                if (new_upload)
                    bytes_loaded <= {29'b0,write_bytes};
                else if (bytes_loaded < IMAGE_BYTES)
                    bytes_loaded <= bytes_loaded + {29'b0,write_bytes};
            end

            if (new_upload || (start && !busy)) begin
                pixels <= 0;
                cycles <= 0;
                elapsed_us <= 0;
                elapsed_ms <= 0;
                sub_us <= 0;
                sub_ms <= 0;
                bytes_sent <= 0;
                header_seen <= 0;
                tx_payload <= 0;
            end else begin
                if (pixel_written)
                    pixels <= pixels + 1'b1;
                if (busy) begin
                    cycles <= cycles + 1'b1;
                    if (sub_us == 6'd49) begin
                        sub_us <= 0;
                        elapsed_us <= elapsed_us + 1'b1;
                        if (sub_ms == 10'd999) begin
                            sub_ms <= 0;
                            elapsed_ms <= elapsed_ms + 1'b1;
                        end else sub_ms <= sub_ms + 1'b1;
                    end else sub_us <= sub_us + 1'b1;
                end
                // The first successful transmit byte is the 0x5A status.
                // Count payload bytes only after the full UART stop bit.
                if (tx_launch) begin
                    tx_payload <= header_seen && bytes_sent < RESULT_BYTES;
                    if (!header_seen && done && !error && tx_data == 8'h5A)
                        header_seen <= 1;
                end
                if (tx_busy_d && !tx_busy && tx_payload)
                    bytes_sent <= bytes_sent + 1'b1;
            end
            if (busy_d && !busy && done && !error)
                frames <= frames + 1'b1;
        end
    end

    // Compute completed-frame throughput using a serial restoring divider.
    // One bit per clock avoids placing a large combinational divider in the SoC.
    logic [63:0] dividend, quotient, quotient_next;
    logic [31:0] divisor, remainder, rate;
    logic [32:0] trial, reduced;
    logic [6:0] divide_steps;
    assign trial = {remainder, dividend[63]};
    assign reduced = trial >= {1'b0,divisor} ? trial - {1'b0,divisor} : trial;
    assign quotient_next = {quotient[62:0], trial >= {1'b0,divisor}};

    always_ff @(posedge clk) begin
        if (rst || new_upload || (start && !busy)) begin
            dividend <= 0;
            quotient <= 0;
            divisor <= 0;
            remainder <= 0;
            divide_steps <= 0;
            rate <= 0;
        end else if (busy_d && !busy && done && !error && cycles != 0) begin
            dividend <= RATE_NUMERATOR;
            divisor <= cycles;
            quotient <= 0;
            remainder <= 0;
            divide_steps <= 64;
        end else if (divide_steps != 0) begin
            dividend <= {dividend[62:0],1'b0};
            quotient <= quotient_next;
            remainder <= reduced[31:0];
            divide_steps <= divide_steps - 1'b1;
            if (divide_steps == 1)
                rate <= quotient_next > {32'b0,DISPLAY_MAX} ? DISPLAY_MAX : quotient_next[31:0];
        end
    end

    // Sample the selected metric and convert to eight decimal digits using
    // iterative double dabble. The display updates atomically every 33 clocks.
    logic [31:0] selected, binary_value, bcd, adjusted_bcd, visible_bcd;
    logic [5:0] convert_steps;
    always_comb begin
        case (switch_sync)
            3'd0: selected = bytes_loaded;
            3'd1: selected = pixels;
            3'd2: selected = cycles;
            3'd3: selected = elapsed_ms;
            3'd4: selected = bytes_sent;
            3'd5: selected = rate;
            3'd6: selected = elapsed_us;
            3'd7: selected = frames;
        endcase
    end
    always_comb begin
        for (int i = 0; i < 8; i = i + 1) begin
            adjusted_bcd[i*4 +: 4] = bcd[i*4 +: 4];
            if (bcd[i*4 +: 4] >= 5)
                adjusted_bcd[i*4 +: 4] = bcd[i*4 +: 4] + 4'd3;
        end
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            binary_value <= 0;
            bcd <= 0;
            visible_bcd <= 0;
            convert_steps <= 0;
        end else if (convert_steps == 0) begin
            binary_value <= selected > DISPLAY_MAX ? DISPLAY_MAX : selected;
            bcd <= 0;
            convert_steps <= 32;
        end else begin
            bcd <= {adjusted_bcd[30:0],binary_value[31]};
            binary_value <= {binary_value[30:0],1'b0};
            convert_steps <= convert_steps - 1'b1;
            if (convert_steps == 1)
                visible_bcd <= {adjusted_bcd[30:0],binary_value[31]};
        end
    end

    function automatic logic [6:0] decode(input logic [3:0] digit);
        case (digit)
            0: decode = 7'b1000000;
            1: decode = 7'b1111001;
            2: decode = 7'b0100100;
            3: decode = 7'b0110000;
            4: decode = 7'b0011001;
            5: decode = 7'b0010010;
            6: decode = 7'b0000010;
            7: decode = 7'b1111000;
            8: decode = 7'b0000000;
            9: decode = 7'b0010000;
            default: decode = 7'b1111111;
        endcase
    endfunction
    genvar i;
    generate
    for (i = 0; i < 8; i = i + 1) begin : gen_digits
        assign segments[i*7 +: 7] = decode(visible_bcd[i*4 +: 4]);
    end
    endgenerate
endmodule

