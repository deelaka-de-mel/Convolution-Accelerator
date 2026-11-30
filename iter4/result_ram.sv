// Output image RAM. Accelerator writes individual bytes; CPU reads/writes words.
// CPU address is a WORD index. Accelerator address is a BYTE address.
module result_ram #(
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

    input  logic                    accel_wr_en,
    input  logic [ACCEL_ADDR_W-1:0] accel_wr_addr,
    input  logic [7:0]              accel_wdata
);
    (* ramstyle = "M9K" *) logic [31:0] mem [0:WORDS-1];
    integer b;

    always_ff @(posedge clk) begin
        if (rst) begin
            cpu_rdata <= '0;
            cpu_rvalid <= 1'b0;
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

        if (accel_wr_en) begin
            case (accel_wr_addr[1:0])
                2'd0: mem[accel_wr_addr[ACCEL_ADDR_W-1:2]][7:0]   <= accel_wdata;
                2'd1: mem[accel_wr_addr[ACCEL_ADDR_W-1:2]][15:8]  <= accel_wdata;
                2'd2: mem[accel_wr_addr[ACCEL_ADDR_W-1:2]][23:16] <= accel_wdata;
                2'd3: mem[accel_wr_addr[ACCEL_ADDR_W-1:2]][31:24] <= accel_wdata;
            endcase
        end
        end
    end
endmodule
