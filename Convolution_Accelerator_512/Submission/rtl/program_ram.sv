module program_ram #(
    parameter int WORDS = 16384
) (
    input  logic        clk,
    input  logic        rst,

    // CPU memory interface
    input  logic        cpu_en,
    input  logic        cpu_wr_en,
    input  logic [3:0]  cpu_wstrb,
    input  logic [$clog2(WORDS)-1:0] cpu_addr,
    input  logic [31:0] cpu_wdata,

    output logic [31:0] cpu_rdata,
    output logic        cpu_rvalid
);

    logic ram_read_en;
    logic ram_write_en;

    // Enable reading only for CPU read requests
    assign ram_read_en =
        !rst &&
        cpu_en &&
        !cpu_wr_en;

    // Enable writing only for CPU write requests
    assign ram_write_en =
        !rst &&
        cpu_en &&
        cpu_wr_en &&
        (|cpu_wstrb);

    // Intel Quartus-generated 32-bit RAM IP
    program_ram_ip u_program_ram_ip (
        .address (cpu_addr),
        .byteena (cpu_wstrb),
        .clock   (clk),
        .data    (cpu_wdata),
        .rden    (ram_read_en),
        .wren    (ram_write_en),
        .q       (cpu_rdata)
    );

    // Read-valid signal
    // The RAM has a synchronous read with no additional q register.
    always_ff @(posedge clk) begin
        if (rst)
            cpu_rvalid <= 1'b0;
        else
            cpu_rvalid <= ram_read_en;
    end

endmodule