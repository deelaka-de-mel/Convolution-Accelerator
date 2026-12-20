// UART MMIO at 0x0040_0000:
//  +0x00 DATA: write 8 bits to TX; read one received 8-bit byte (pops RX)
//  +0x04 STATUS: bit0 RX_AVAIL, bit1 TX_READY, bit2 RX_OVERRUN
// TX writes are stalled until the transmitter is free.
module uart_mmio #(
    parameter int CLK_HZ = 50_000_000,
    parameter int BAUD = 115200
) (
    input logic clk,
    input logic rst,
    input logic valid,
    input logic [7:0] addr,
    input logic [31:0] wdata,
    input logic [3:0] wstrb,
    output logic ready,
    output logic [31:0] rdata,
    input logic rx,
    output logic tx,
    output logic tx_busy
);
    logic [7:0] rx_byte, rx_buffer;
    logic rx_valid, rx_full, rx_overrun;
    logic tx_send, rx_pop;
    logic is_write;

    uart_rx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) u_rx (
        .clk(clk), .rst(rst), .rx(rx), .data(rx_byte), .valid(rx_valid));
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) u_tx (
        .clk(clk), .rst(rst), .send(tx_send), .data(wdata[7:0]),
        .tx(tx), .busy(tx_busy));

    assign is_write = |wstrb;
    assign ready = !rst && (!is_write || addr != 8'h00 || !tx_busy);
    assign tx_send = valid && ready && is_write && wstrb[0] && (addr == 8'h00);
    assign rx_pop = valid && ready && !is_write && (addr == 8'h00);

    always_comb begin
        case (addr)
            8'h00: rdata = {24'b0, rx_buffer};
            8'h04: rdata = {29'b0, rx_overrun, !tx_busy, rx_full};
            default: rdata = '0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_buffer <= 8'd0;
            rx_full <= 1'b0;
            rx_overrun <= 1'b0;
        end else begin
            if (rx_pop) rx_full <= 1'b0;
            if (rx_valid) begin
                if (!rx_full || rx_pop) begin
                    rx_buffer <= rx_byte;
                    rx_full <= 1'b1;
                end else rx_overrun <= 1'b1;
            end
        end
    end
endmodule
