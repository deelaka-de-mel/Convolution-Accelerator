// 3x3 valid-window generator for a synchronous byte-read image RAM.
// Input RAM contract: when image_rd_en is high at edge N, image_data and
// image_rd_valid are available immediately after edge N (one-cycle latency).
// The line buffers use synchronous read registers and are intentionally not reset.
module window_generator #(
    parameter int IMAGE_WIDTH  = 256,
    parameter int IMAGE_HEIGHT = 256,
    parameter int DATA_WIDTH   = 8,
    parameter int ADDR_WIDTH   = $clog2(IMAGE_WIDTH*IMAGE_HEIGHT),
    parameter int FIFO_DEPTH   = 16,
    parameter int FIFO_AW      = $clog2(FIFO_DEPTH)
) (
    input logic clk,
    input logic rst,
    input logic start,

    output logic                  image_rd_en,
    output logic [ADDR_WIDTH-1:0] image_addr,
    input  logic [DATA_WIDTH-1:0] image_data,
    input  logic                  image_rd_valid,

    output logic [9*DATA_WIDTH-1:0] m_axis_tdata,
    output logic                    m_axis_tvalid,
    input  logic                    m_axis_tready,
    output logic                    m_axis_tlast,

    output logic done,
    output logic error
);
    localparam int PIPE_SLACK = 5;
    localparam int COUNT_W = $clog2(FIFO_DEPTH+1);

    typedef enum logic [1:0] {IDLE, RUN, DRAIN, FINISHED} state_t;
    state_t state;

    logic [9:0] row_count, col_count;
    logic request_active;
    logic [9:0] meta_row_q, meta_col_q;
    logic meta_valid_q;

    // Two rolling line buffers: lb1 stores row r-1, lb2 stores row r-2.
    (* ramstyle = "M9K" *) logic [DATA_WIDTH-1:0] line_buffer1 [0:IMAGE_WIDTH-1];
    (* ramstyle = "M9K" *) logic [DATA_WIDTH-1:0] line_buffer2 [0:IMAGE_WIDTH-1];
    logic [DATA_WIDTH-1:0] lb1_q, lb2_q;

    // Pipeline stage 1: returned image pixel and its coordinates.
    logic [DATA_WIDTH-1:0] pixel_s1;
    logic [9:0] row_s1, col_s1;
    logic valid_s1;

    // Pipeline stage 2: synchronous line-buffer read is captured here.
    logic [DATA_WIDTH-1:0] top_s2, middle_s2, bottom_s2, bottom_s3;
    logic [9:0] row_s2, col_s2;
    logic valid_s2;

    // Horizontal shift history. [0] is oldest, [2] is newest.
    logic [DATA_WIDTH-1:0] top_shift [0:2];
    logic [DATA_WIDTH-1:0] mid_shift [0:2];
    logic [DATA_WIDTH-1:0] bot_shift [0:2];
    logic [9:0] row_s3, col_s3;
    logic valid_s3;

    logic [9*DATA_WIDTH:0] fifo_mem [0:FIFO_DEPTH-1];
    logic [FIFO_AW-1:0] wr_ptr, rd_ptr;
    logic [COUNT_W-1:0] fifo_count;
    logic fifo_rd;
    logic [9*DATA_WIDTH-1:0] window_s4;
    logic last_s4, valid_s4;

    logic [9*DATA_WIDTH-1:0] assembled_window;
    logic assembled_last;
    logic can_request;

    assign can_request = (fifo_count < FIFO_DEPTH-PIPE_SLACK);
    assign image_rd_en = (state == RUN) && request_active && can_request;
    assign image_addr = row_count * IMAGE_WIDTH + col_count;

    assign m_axis_tvalid = (fifo_count != 0);
    assign {m_axis_tlast, m_axis_tdata} = fifo_mem[rd_ptr];
    assign fifo_rd = m_axis_tvalid && m_axis_tready;

    // Build the window using the two previous columns plus this arriving pixel.
    always_comb begin
        // Reverse row-major order in the concatenation so byte lane 0
        // (the least-significant byte) is the top-left pixel P0.
        assembled_window = {
            bottom_s3, bot_shift[2], bot_shift[1],
            middle_s2, mid_shift[2], mid_shift[1],
            top_s2, top_shift[2], top_shift[1]
        };
        assembled_last = (row_s3 == IMAGE_HEIGHT-1) && (col_s3 == IMAGE_WIDTH-1);
    end

    // Synchronous line-buffer reads. At the same edge, line_buffer1 receives
    // the current pixel; the registered read outputs retain the OLD values.
    always_ff @(posedge clk) begin
        if (!rst && valid_s1) begin
            lb1_q <= line_buffer1[col_s1];
            lb2_q <= line_buffer2[col_s1];
            line_buffer1[col_s1] <= pixel_s1;
        end
    end

    integer k;
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            row_count <= '0;
            col_count <= '0;
            request_active <= 1'b0;
            meta_row_q <= '0;
            meta_col_q <= '0;
            meta_valid_q <= 1'b0;
            pixel_s1 <= '0;
            row_s1 <= '0;
            col_s1 <= '0;
            valid_s1 <= 1'b0;
            top_s2 <= '0;
            middle_s2 <= '0;
            bottom_s2 <= '0;
            bottom_s3 <= '0;
            row_s2 <= '0;
            col_s2 <= '0;
            valid_s2 <= 1'b0;
            for (k=0; k<3; k=k+1) begin
                top_shift[k] <= '0;
                mid_shift[k] <= '0;
                bot_shift[k] <= '0;
            end
            row_s3 <= '0;
            col_s3 <= '0;
            valid_s3 <= 1'b0;
            window_s4 <= '0;
            last_s4 <= 1'b0;
            valid_s4 <= 1'b0;
            wr_ptr <= '0;
            rd_ptr <= '0;
            fifo_count <= '0;
            done <= 1'b0;
            error <= 1'b0;
        end else begin
            // Default valid pipeline advancement. The source is throttled before
            // the FIFO can fill, so this fixed-latency internal pipeline never stalls.
            meta_valid_q <= image_rd_en;
            if (image_rd_en) begin
                meta_row_q <= row_count;
                meta_col_q <= col_count;
                if (col_count == IMAGE_WIDTH-1) begin
                    col_count <= '0;
                    if (row_count == IMAGE_HEIGHT-1)
                        request_active <= 1'b0;
                    else
                        row_count <= row_count + 1'b1;
                end else begin
                    col_count <= col_count + 1'b1;
                end
            end

            // Stage 1: capture the synchronous image-RAM response and its coordinates.
            valid_s1 <= image_rd_valid && meta_valid_q;
            if (image_rd_valid && meta_valid_q) begin
                pixel_s1 <= image_data;
                row_s1 <= meta_row_q;
                col_s1 <= meta_col_q;
            end

            // Stage 2: the line-buffer read is issued in parallel by the
            // dedicated RAM process. Save coordinates while its registered
            // outputs become available after this edge.
            valid_s2 <= valid_s1;
            if (valid_s1) begin
                row_s2 <= row_s1;
                col_s2 <= col_s1;
                bottom_s2 <= pixel_s1;
            end

            // Stage 3: capture the registered line-buffer outputs. At this
            // edge lb1_q/lb2_q correspond to col_s2; update line_buffer2 only
            // after the old line_buffer1 value has been captured.
            valid_s3 <= valid_s2;
            if (valid_s2) begin
                top_s2 <= lb2_q;
                middle_s2 <= lb1_q;
                bottom_s3 <= bottom_s2;
                row_s3 <= row_s2;
                col_s3 <= col_s2;
                line_buffer2[col_s2] <= lb1_q;
            end

            // Stage 4: shift horizontally and form the 3x3 window from the
            // two previous columns plus the current stage-3 pixel.
            valid_s4 <= valid_s3 && (row_s3 >= 2) && (col_s3 >= 2);
            if (valid_s3) begin
                top_shift[0] <= top_shift[1];
                top_shift[1] <= top_shift[2];
                top_shift[2] <= top_s2;
                mid_shift[0] <= mid_shift[1];
                mid_shift[1] <= mid_shift[2];
                mid_shift[2] <= middle_s2;
                bot_shift[0] <= bot_shift[1];
                bot_shift[1] <= bot_shift[2];
                bot_shift[2] <= bottom_s3;
                if ((row_s3 >= 2) && (col_s3 >= 2)) begin
                    window_s4 <= assembled_window;
                    last_s4 <= assembled_last;
                end
            end

            if (state == IDLE) begin
                if (start) begin
                    if ((IMAGE_WIDTH < 3) || (IMAGE_HEIGHT < 3) ||
                        (IMAGE_WIDTH > 1024) || (IMAGE_HEIGHT > 1024)) begin
                        error <= 1'b1;
                        done <= 1'b0;
                    end else begin
                        row_count <= '0;
                        col_count <= '0;
                        request_active <= 1'b1;
                        meta_valid_q <= 1'b0;
                        valid_s1 <= 1'b0;
                        valid_s2 <= 1'b0;
                        valid_s3 <= 1'b0;
                        valid_s4 <= 1'b0;
                        wr_ptr <= '0;
                        rd_ptr <= '0;
                        fifo_count <= '0;
                        done <= 1'b0;
                        error <= 1'b0;
                        state <= RUN;
                    end
                end
            end else if (state == RUN) begin
                if (!request_active && !meta_valid_q && !valid_s1 && !valid_s2 && !valid_s3 && !valid_s4)
                    state <= DRAIN;
            end else if (state == DRAIN) begin
                // Continue draining the output FIFO.
            end else if (state == FINISHED) begin
                state <= IDLE;
            end

            // Completion is tied to the final output-window handshake, not
            // merely to the final input pixel being requested.
            if (fifo_rd && m_axis_tlast) begin
                done <= 1'b1;
                state <= FINISHED;
            end

            // FIFO writes and reads are independent handshakes.
            if (valid_s4 && fifo_count < FIFO_DEPTH) begin
                fifo_mem[wr_ptr] <= {last_s4, window_s4};
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (fifo_rd)
                rd_ptr <= rd_ptr + 1'b1;

            case ({(valid_s4 && fifo_count < FIFO_DEPTH), fifo_rd})
                2'b10: fifo_count <= fifo_count + 1'b1;
                2'b01: fifo_count <= fifo_count - 1'b1;
                default: fifo_count <= fifo_count;
            endcase
        end
    end
endmodule
