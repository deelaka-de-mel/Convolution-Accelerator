// Drop-in replacement for image_ram using four image_ram_ip M9K banks.
// image_ram_ip is the user's Quartus-generated 16384 x 8 true-dual-port RAM.
// Port A is CPU read/write; port B is accelerator read-only.
module image_ram #(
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
    input logic accel_rd_en,
    input logic [ACCEL_ADDR_W-1:0] accel_addr,
    output logic [7:0] accel_rdata,
    output logic accel_rvalid
);
    // The generated IP has a fixed 14-bit word address and 16384 entries.
    // Smaller testbench WORDS values may be used; the IP capacity remains 16384.
    wire [13:0] cpu_word_addr = 14'(cpu_addr);
    wire [13:0] accel_word_addr = 14'(accel_addr >> 2);

    wire [7:0] bank_cpu_q [0:3];
    wire [7:0] bank_accel_q [0:3];
    logic [1:0] accel_lane_q;

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : BANK
            localparam logic [1:0] LANE = g;

            image_ram_ip u_ram (
                .clock     (clk),
                .address_a (cpu_word_addr),
                .data_a    (cpu_wdata[g*8 +: 8]),
                .wren_a    (!rst && cpu_en && cpu_wr_en && cpu_wstrb[g]),
                .rden_a    (!rst && cpu_en && !cpu_wr_en),
                .q_a       (bank_cpu_q[g]),

                .address_b (accel_word_addr),
                .data_b    (8'b0),
                .wren_b    (1'b0),
                .rden_b    (!rst && accel_rd_en && (accel_addr[1:0] == LANE)),
                .q_b       (bank_accel_q[g])
            );

            assign cpu_rdata[g*8 +: 8] = bank_cpu_q[g];
        end
    endgenerate

    assign accel_rdata = bank_accel_q[accel_lane_q];

    always_ff @(posedge clk) begin
        if (rst) begin
            cpu_rvalid <= 1'b0;
            accel_rvalid <= 1'b0;
            accel_lane_q <= 2'b00;
        end else begin
            cpu_rvalid <= cpu_en && !cpu_wr_en;
            accel_rvalid <= accel_rd_en;
            if (accel_rd_en)
                accel_lane_q <= accel_addr[1:0];
        end
    end

    // Keep CPU writes out of the image RAM while the accelerator scans it.
    // Mixed-port read-during-write to the same address is not defined.
endmodule
