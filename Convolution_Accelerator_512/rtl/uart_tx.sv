module uart_tx #(
    parameter int CLK_HZ = 50_000_000,
    parameter int BAUD = 115200,
    parameter int DIVISOR = (CLK_HZ + BAUD/2)/BAUD
) (
    input logic clk,
    input logic rst,
    input logic send,
    input logic [7:0] data,
    output logic tx,
    output logic busy
);
    localparam int CW = $clog2(DIVISOR + 1);
    logic [CW-1:0] counter;
    logic [9:0] shift_reg;
    logic [3:0] bit_number;
    always_ff @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0;
            tx <= 1'b1;
            counter <= '0;
            shift_reg <= '0;
            bit_number <= '0;
        end else if (!busy) begin
            tx <= 1'b1;
            if (send) begin
                busy <= 1'b1;
                tx <= 1'b0;
                shift_reg <= {1'b1, data, 1'b0};
                counter <= CW'(DIVISOR-1);
                bit_number <= 4'd0;
            end
        end else if (counter != 0) begin
            counter <= counter - 1'b1;
        end else begin
            counter <= CW'(DIVISOR-1);
            if (bit_number == 4'd9) begin
                busy <= 1'b0;
                tx <= 1'b1;
            end else begin
                tx <= shift_reg[1];
                shift_reg <= {1'b1, shift_reg[9:1]};
                bit_number <= bit_number + 1'b1;
            end
        end
    end
endmodule
