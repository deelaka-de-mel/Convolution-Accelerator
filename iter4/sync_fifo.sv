// AXI-Stream FIFO. TDATA and TLAST are stored together.
// DEPTH must be a power of two and at least 2.
module sync_fifo #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH = 32,
    parameter int ADDR_W = $clog2(DEPTH)
) (
    input logic clk,
    input logic rst,

    input  logic [DATA_WIDTH-1:0] s_axis_tdata,
    input  logic                  s_axis_tvalid,
    output logic                  s_axis_tready,
    input  logic                  s_axis_tlast,

    output logic [DATA_WIDTH-1:0] m_axis_tdata,
    output logic                  m_axis_tvalid,
    input  logic                  m_axis_tready,
    output logic                  m_axis_tlast,

    output logic [ADDR_W:0] occupancy,
    output logic full,
    output logic empty
);
    logic [DATA_WIDTH:0] mem [0:DEPTH-1];
    logic [ADDR_W-1:0] wr_ptr, rd_ptr;
    logic do_write, do_read;

    assign full  = (occupancy == DEPTH);
    assign empty = (occupancy == 0);
    // Permit a write on a full FIFO if a read is occurring on the same edge.
    assign m_axis_tvalid = !empty;
    assign {m_axis_tlast, m_axis_tdata} = mem[rd_ptr];
    assign s_axis_tready = !full || (m_axis_tvalid && m_axis_tready);
    assign do_write = s_axis_tvalid && s_axis_tready;
    assign do_read  = m_axis_tvalid && m_axis_tready;

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            occupancy <= '0;
        end else begin
            if (do_write) begin
                mem[wr_ptr] <= {s_axis_tlast, s_axis_tdata};
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (do_read)
                rd_ptr <= rd_ptr + 1'b1;

            case ({do_write, do_read})
                2'b10: occupancy <= occupancy + 1'b1;
                2'b01: occupancy <= occupancy - 1'b1;
                default: occupancy <= occupancy;
            endcase
        end
    end
endmodule
