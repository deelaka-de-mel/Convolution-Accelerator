
// Four instances make a 32-bit CPU word. Accelerator writes one byte at a time.
// Each bank uses Port A for writes and Port B for CPU reads.
module result_ram #(
    parameter int WORDS = 16384,
    parameter int CPU_ADDR_W = $clog2(WORDS),
    parameter int ACCEL_ADDR_W = $clog2(WORDS*4)
) (
    input logic clk,
    input logic rst,

    input logic cpu_en,
    input logic cpu_wr_en,
    input logic [3:0] cpu_wstrb,
    input logic [CPU_ADDR_W-1:0] cpu_addr,
    input logic [31:0] cpu_wdata,
    output logic [31:0] cpu_rdata,
    output logic cpu_rvalid,

    input logic accel_wr_en,
    input logic [ACCEL_ADDR_W-1:0] accel_wr_addr,
    input logic [7:0] accel_wdata
);
    // The generated image_ram_ip is fixed at 16384 words per 8-bit bank.
    // WORDS remains in the port-compatible interface; smaller configurations
    // still instantiate full-size IP banks, so only use 1 <= WORDS <= 16384.
    wire [13:0] cpu_word_addr = 14'(cpu_addr);
    wire [13:0] accel_word_addr = 14'(accel_wr_addr >> 2);

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : BANK
            localparam logic [1:0] LANE = g;

            wire accel_bank_write = !rst && accel_wr_en &&
                                    (accel_wr_addr[1:0] == LANE);
            wire cpu_bank_write = !rst && cpu_en && cpu_wr_en &&
                                  cpu_wstrb[g] && !accel_bank_write;

            // Exactly one RAM write port per bank. If both writers request
            // this bank in the same cycle, the accelerator takes priority.
            wire [13:0] write_addr = accel_bank_write ?
                                     accel_word_addr : cpu_word_addr;
            wire [7:0] write_data = accel_bank_write ?
                                    accel_wdata : cpu_wdata[g*8 +: 8];

            wire [7:0] unused_q_a;
            image_ram_ip u_ram (
                .clock     (clk),
                .address_a (write_addr),
                .data_a    (write_data),
                .wren_a    (accel_bank_write || cpu_bank_write),
                .rden_a    (1'b0),
                .q_a       (unused_q_a),

                .address_b (cpu_word_addr),
                .data_b    (8'b0),
                .wren_b    (1'b0),
                .rden_b    (!rst && cpu_en && !cpu_wr_en),
                .q_b       (cpu_rdata[g*8 +: 8])
            );
        end
    endgenerate

    always_ff @(posedge clk) begin
        if (rst)
            cpu_rvalid <= 1'b0;
        else
            cpu_rvalid <= cpu_en && !cpu_wr_en;
    end

    // CPU writes are NOT acknowledged: the CPU controller must avoid
    // concurrent CPU/accelerator writes to the same bank or accept that
    // the CPU write loses. Avoid reading an address being written.
    // The RAM contents and data output are not reset; only rvalid is reset.
endmodule
