// Shared image + result RAM, built from image_ram_ip blocks (16384 x 8 each,
// true dual port, unchanged Quartus IP).
//
// 512x512 version: the result is written IN PLACE over the input image, so
// the separate result_ram is no longer needed.
//
//   Layout: BANKS depth-banks x 4 byte lanes. WORDS 32-bit words in total.
//           WORDS = 65536 (256 KiB) -> 4 banks x 4 lanes = 16 IP instances.
//   Port A: CPU read/write while idle, OR accelerator result writes while busy.
//           (soc_interconnect already blocks CPU image/result access while
//           BUSY=1, so the two never overlap; the accelerator has priority.)
//   Port B: accelerator pixel reads (one byte per request, 1-cycle latency).
//
// In-place safety: result pixel k = r*(W-2)+c is written only after input
// pixel (r+2)*W+c+2 has been read. Since k is smaller and the reader reads
// each address exactly once in increasing order, a result never overwrites
// an input pixel that is still needed.
module image_ram #(
    parameter int WORDS = 65536,
    parameter int CPU_ADDR_W = $clog2(WORDS),
    parameter int ACCEL_ADDR_W = $clog2(WORDS*4)
) (
    input  logic clk,
    input  logic rst,

    // CPU port (32-bit word index)
    input  logic                  cpu_en,
    input  logic                  cpu_wr_en,
    input  logic [3:0]            cpu_wstrb,
    input  logic [CPU_ADDR_W-1:0] cpu_addr,
    input  logic [31:0]           cpu_wdata,
    output logic [31:0]           cpu_rdata,
    output logic                  cpu_rvalid,

    // Accelerator read port (byte address)
    input  logic                    accel_rd_en,
    input  logic [ACCEL_ADDR_W-1:0] accel_addr,
    output logic [7:0]              accel_rdata,
    output logic                    accel_rvalid,

    // Accelerator result write port (byte address)
    input  logic                    accel_wr_en,
    input  logic [ACCEL_ADDR_W-1:0] accel_wr_addr,
    input  logic [7:0]              accel_wdata
);
    localparam int BANK_WORDS = 16384;                       // image_ram_ip depth
    localparam int BANKS      = (WORDS + BANK_WORDS - 1) / BANK_WORDS;
    localparam int BSEL_W     = (BANKS > 1) ? $clog2(BANKS) : 1;

    // ---- address decode -------------------------------------------------
    wire [31:0] cpu_word = 32'(cpu_addr);
    wire [31:0] rd_word  = 32'(accel_addr)    >> 2;
    wire [31:0] wr_word  = 32'(accel_wr_addr) >> 2;

    wire [13:0]       cpu_idx  = cpu_word[13:0];
    wire [BSEL_W-1:0] cpu_bank = cpu_word[14 +: BSEL_W];
    wire [13:0]       rd_idx   = rd_word[13:0];
    wire [BSEL_W-1:0] rd_bank  = rd_word[14 +: BSEL_W];
    wire [1:0]        rd_lane  = accel_addr[1:0];
    wire [13:0]       wr_idx   = wr_word[13:0];
    wire [BSEL_W-1:0] wr_bank  = wr_word[14 +: BSEL_W];
    wire [1:0]        wr_lane  = accel_wr_addr[1:0];

    wire cpu_read = cpu_en && !cpu_wr_en;

    // Flattened [bank*4 + lane]
    wire [7:0] q_cpu   [0:BANKS*4-1];
    wire [7:0] q_accel [0:BANKS*4-1];

    logic [BSEL_W-1:0] cpu_bank_q, rd_bank_q;
    logic [1:0]        rd_lane_q;

    genvar b, g;
    generate
        for (b = 0; b < BANKS; b = b + 1) begin : BANK
            for (g = 0; g < 4; g = g + 1) begin : LANE
                wire acc_wr_hit = accel_wr_en && (wr_lane == g) && (wr_bank == b);
                wire cpu_wr_hit = !accel_wr_en && cpu_en && cpu_wr_en &&
                                  cpu_wstrb[g] && (cpu_bank == b);

                image_ram_ip u_ram (
                    .clock     (clk),
                    // Port A: accelerator result write has priority over CPU
                    .address_a (accel_wr_en ? wr_idx : cpu_idx),
                    .data_a    (accel_wr_en ? accel_wdata : cpu_wdata[g*8 +: 8]),
                    .wren_a    (!rst && (acc_wr_hit || cpu_wr_hit)),
                    .rden_a    (!rst && !accel_wr_en && cpu_read && (cpu_bank == b)),
                    .q_a       (q_cpu[b*4+g]),
                    // Port B: accelerator pixel read
                    .address_b (rd_idx),
                    .data_b    (8'b0),
                    .wren_b    (1'b0),
                    .rden_b    (!rst && accel_rd_en && (rd_lane == g) && (rd_bank == b)),
                    .q_b       (q_accel[b*4+g])
                );
            end
        end

        for (g = 0; g < 4; g = g + 1) begin : CPU_OUT
            assign cpu_rdata[g*8 +: 8] = q_cpu[cpu_bank_q*4 + g];
        end
    endgenerate

    assign accel_rdata = q_accel[rd_bank_q*4 + rd_lane_q];

    // The IP output is unregistered, so the bank/lane mux select must be
    // registered on the same edge as the RAM address.
    always_ff @(posedge clk) begin
        if (rst) begin
            cpu_rvalid   <= 1'b0;
            accel_rvalid <= 1'b0;
            cpu_bank_q   <= '0;
            rd_bank_q    <= '0;
            rd_lane_q    <= 2'b00;
        end else begin
            cpu_rvalid   <= cpu_read;
            accel_rvalid <= accel_rd_en;
            if (cpu_read)    cpu_bank_q <= cpu_bank;
            if (accel_rd_en) begin
                rd_bank_q <= rd_bank;
                rd_lane_q <= rd_lane;
            end
        end
    end
endmodule
