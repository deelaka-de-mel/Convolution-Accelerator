// -----------------------------------------------------------------------------
// result_ram
//
// Holds the filtered image (254 x 254 = 64,516 pixels fits in 64 KB).
// Same style as image_ram so the PicoRV32 can read it with normal loads.
//
//   Write side: result_writer, one byte (pixel) per cycle, byte address.
//   Read side : PicoRV32 bus (32-bit words), one wait state via mem_ready.
//
// Pixel k lives at byte address k -> word k/4, lane k%4 (little-endian, so
// pixel 0 is bits [7:0] of word 0, same as image_ram).
// -----------------------------------------------------------------------------
module result_ram (
    input  logic        clk,

    // ---------------- write port: result_writer ----------------
    input  logic        wr_we,
    input  logic [15:0] wr_addr,      // byte (pixel) address
    input  logic [7:0]  wr_data,

    // ---------------- read port: PicoRV32 bus ----------------
    input  logic        sel,
    input  logic [31:0] mem_addr,
    output logic [31:0] mem_rdata,
    output logic        mem_ready
);

    // 64 KB = 16384 words of 32 bits
    (* ramstyle = "M9K, no_rw_check" *) logic [31:0] res_mem [0:16383];

    wire [13:0] wr_word = wr_addr[15:2];
    wire [13:0] rd_word = mem_addr[15:2];

    // Byte-lane writes (byte-enable style, inferred as M9K byte enables)
    always_ff @(posedge clk) begin
        if (wr_we && wr_addr[1:0] == 2'd0) res_mem[wr_word][ 7: 0] <= wr_data;
        if (wr_we && wr_addr[1:0] == 2'd1) res_mem[wr_word][15: 8] <= wr_data;
        if (wr_we && wr_addr[1:0] == 2'd2) res_mem[wr_word][23:16] <= wr_data;
        if (wr_we && wr_addr[1:0] == 2'd3) res_mem[wr_word][31:24] <= wr_data;
    end

    // CPU read, one wait state (same handshake idiom as image_ram)
    always_ff @(posedge clk) begin
        mem_ready <= sel && !mem_ready;
        if (sel && !mem_ready)
            mem_rdata <= res_mem[rd_word];
    end

endmodule
