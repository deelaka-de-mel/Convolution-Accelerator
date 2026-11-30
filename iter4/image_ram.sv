// 64-KiB image RAM: CPU accesses 32-bit words; accelerator reads 8-bit pixels.
// CPU address is a WORD index. Accelerator address is a BYTE address.
// Both ports are synchronous. accel_rvalid is asserted for one cycle per read.
module image_ram #(
    parameter int WORDS = 16384,
    parameter int CPU_ADDR_W = $clog2(WORDS),
    parameter int ACCEL_ADDR_W = $clog2(WORDS*4)
) (
    input logic clk,
    input logic rst,

    input  logic                  cpu_en,
    input  logic                  cpu_wr_en,
    input  logic [3:0]            cpu_wstrb,
    input  logic [CPU_ADDR_W-1:0] cpu_addr,
    input  logic [31:0]           cpu_wdata,
    output logic [31:0]           cpu_rdata,
    output logic                 cpu_rvalid,

    input  logic                       accel_rd_en,
    input  logic [ACCEL_ADDR_W-1:0]    accel_addr,
    output logic [7:0]                 accel_rdata,
    output logic                       accel_rvalid
);
    (* ramstyle = "M9K" *) logic [31:0] mem [0:WORDS-1];
    logic [31:0] accel_word_q;
    logic [1:0] accel_lane_q;

    integer b;
    always_ff @(posedge clk) begin
        if (rst) begin
            cpu_rdata <= '0;
            cpu_rvalid <= 1'b0;
            accel_rvalid <= 1'b0;
        end else begin
        cpu_rvalid <= cpu_en && !cpu_wr_en;
        if (cpu_en) begin
            if (cpu_wr_en) begin
                for (b = 0; b < 4; b = b + 1)
                    if (cpu_wstrb[b])
                        mem[cpu_addr][8*b +: 8] <= cpu_wdata[8*b +: 8];
            end else begin
                cpu_rdata <= mem[cpu_addr];
            end
        end

        if (accel_rd_en) begin
            accel_word_q <= mem[accel_addr[ACCEL_ADDR_W-1:2]];
            accel_lane_q <= accel_addr[1:0];
            accel_rvalid <= 1'b1;
        end else begin
            accel_rvalid <= 1'b0;
        end
        end
    end

    always_comb begin
        case (accel_lane_q)
            2'd0: accel_rdata = accel_word_q[7:0];
            2'd1: accel_rdata = accel_word_q[15:8];
            2'd2: accel_rdata = accel_word_q[23:16];
            default: accel_rdata = accel_word_q[31:24];
        endcase
    end

    // The RAM contents are intentionally not reset so Quartus can infer M9K.
endmodule
