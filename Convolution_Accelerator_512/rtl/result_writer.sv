// AXI-Stream to output-RAM writer.
// ram_wr_en is combinationally equal to the accepted stream beat, so the RAM
// commits the final write on the same edge on which done becomes visible.
module result_writer #(
    parameter int FRAME_PIXELS = 64516,
    parameter int ADDR_WIDTH = 16,
    parameter int COUNT_W = $clog2(FRAME_PIXELS+1)
) (
    input logic clk,
    input logic rst,
    input logic start,

    input  logic [7:0] s_axis_tdata,
    input  logic       s_axis_tvalid,
    output logic       s_axis_tready,
    input  logic       s_axis_tlast,

    output logic                  ram_wr_en,
    output logic [ADDR_WIDTH-1:0] ram_addr,
    output logic [7:0]            ram_wdata,

    output logic busy,
    output logic done,
    output logic error
);
    logic [COUNT_W-1:0] wr_count;
    logic accept;

    assign s_axis_tready = busy && (wr_count < FRAME_PIXELS);
    assign accept = s_axis_tvalid && s_axis_tready;

    assign ram_wr_en = accept;
    assign ram_addr  = wr_count;
    assign ram_wdata = s_axis_tdata;

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_count <= '0;
            busy <= 1'b0;
            done <= 1'b0;
            error <= 1'b0;
        end else begin
            if (start && !busy) begin
                wr_count <= '0;
                busy <= 1'b1;
                done <= 1'b0;
                error <= 1'b0;
            end

            if (accept) begin
                if (s_axis_tlast != (wr_count == FRAME_PIXELS-1))
                    error <= 1'b1;

                if (wr_count == FRAME_PIXELS-1) begin
                    if (!s_axis_tlast)
                        error <= 1'b1;
                    busy <= 1'b0;
                    done <= 1'b1;
                end else begin
                    if (s_axis_tlast)
                        error <= 1'b1;
                    wr_count <= wr_count + 1'b1;
                end
            end
        end
    end
endmodule
