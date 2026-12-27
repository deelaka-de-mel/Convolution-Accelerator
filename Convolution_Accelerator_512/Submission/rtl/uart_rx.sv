module uart_rx #(
    parameter int CLK_HZ = 50_000_000,
    parameter int BAUD = 115200,
    parameter int DIVISOR = (CLK_HZ + BAUD/2)/BAUD
) (
    input logic clk,
    input logic rst,
    input logic rx,
    output logic [7:0] data,
    output logic valid
);
    localparam int CW = $clog2(DIVISOR + 1);
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_BITS, RX_STOP} rx_state_t;
    rx_state_t state;
    logic rx_meta, rx_sync;
    logic [CW-1:0] counter;
    logic [2:0] bit_number;
    logic [7:0] shift_reg;
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
            state <= RX_IDLE;
            counter <= '0;
            bit_number <= '0;
            shift_reg <= '0;
            data <= '0;
            valid <= 1'b0;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
            valid <= 1'b0;
            case (state)
                RX_IDLE: if (!rx_sync) begin
                    counter <= CW'(DIVISOR/2);
                    state <= RX_START;
                end
                RX_START: if (counter != 0) counter <= counter - 1'b1;
                    else if (rx_sync) state <= RX_IDLE;
                    else begin
                        counter <= CW'(DIVISOR-1);
                        bit_number <= 3'd0;
                        state <= RX_BITS;
                    end
                RX_BITS: if (counter != 0) counter <= counter - 1'b1;
                    else begin
                        shift_reg[bit_number] <= rx_sync;
                        counter <= CW'(DIVISOR-1);
                        if (bit_number == 3'd7) state <= RX_STOP;
                        else bit_number <= bit_number + 1'b1;
                    end
                RX_STOP: if (counter != 0) counter <= counter - 1'b1;
                    else begin
                        state <= RX_IDLE;
                        if (rx_sync) begin
                            data <= shift_reg;
                            valid <= 1'b1;
                        end
                    end
                default: state <= RX_IDLE;
            endcase
        end
    end
endmodule
