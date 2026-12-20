// Five-stage, fully stallable 3x3 convolution PE.
// AXI-Stream transfer occurs only when TVALID && TREADY.
module conv_pe #(
    parameter int PIXEL_W = 8,
    parameter int WEIGHT_W = 8,
    parameter int RESULT_W = 20
) (
    input  logic clk,
    input  logic rst, // synchronous, active-high

    input  logic [9*PIXEL_W-1:0] s_axis_tdata,
    input  logic                 s_axis_tvalid,
    output logic                 s_axis_tready,
    input  logic                 s_axis_tlast,

    output logic signed [RESULT_W-1:0] m_axis_tdata,
    output logic                      m_axis_tvalid,
    input  logic                      m_axis_tready,
    output logic                      m_axis_tlast,

    input  logic signed [WEIGHT_W-1:0] weights [0:8]
);
    // Product range for unsigned 8-bit pixels and signed 8-bit weights
    // fits in 16 bits. 17-bit intermediates make expression sizing explicit.
    logic signed [16:0] prod_s0 [0:8];
    logic signed [17:0] sum_s1  [0:4];
    logic signed [18:0] sum_s2  [0:2];
    logic signed [19:0] sum_s3  [0:1];
    logic signed [19:0] sum_s4;

    logic v0, v1, v2, v3, v4;   //valid
    logic l0, l1, l2, l3, l4;   // pipeline registers for TLAST signal
    logic r0, r1, r2, r3, r4;   //ready

    // Backpressure propagates from the output toward the input.
    always_comb begin
        r4 = !v4 || m_axis_tready;  //stage 4 is ready(can accept new data) if stage 4 is empty || the downstream module is ready to accept.
        r3 = !v3 || r4;             //same logic for stage 3
        r2 = !v2 || r3;
        r1 = !v1 || r2;
        r0 = !v0 || r1;
        s_axis_tready = r0;
    end

    assign m_axis_tvalid = v4;
    assign m_axis_tdata  = sum_s4;
    assign m_axis_tlast  = l4;

    integer i;
    always_ff @(posedge clk) begin
        if (rst) begin
            v0 <= 1'b0; v1 <= 1'b0; v2 <= 1'b0;
            v3 <= 1'b0; v4 <= 1'b0;
            l0 <= 1'b0; l1 <= 1'b0; l2 <= 1'b0;
            l3 <= 1'b0; l4 <= 1'b0;
            for (i = 0; i < 9; i = i + 1) prod_s0[i] <= '0;
            for (i = 0; i < 5; i = i + 1) sum_s1[i] <= '0;
            for (i = 0; i < 3; i = i + 1) sum_s2[i] <= '0;
            for (i = 0; i < 2; i = i + 1) sum_s3[i] <= '0;
            sum_s4 <= '0;
        end else begin
            if (r0) begin
                v0 <= s_axis_tvalid;
                if (s_axis_tvalid) begin    //upstream(window generator) is ready to send window
                    l0 <= s_axis_tlast;     // last packet is being sent
                    for (i = 0; i < 9; i = i + 1)
                        prod_s0[i] <= $signed({8'b0, 1'b0, s_axis_tdata[i*PIXEL_W +: PIXEL_W]}) *
                                      $signed({{9{weights[i][WEIGHT_W-1]}}, weights[i]});
                end
            end

            if (r1) begin
                v1 <= v0;
                if (v0) begin
                    l1 <= l0;
                    sum_s1[0] <= {prod_s0[0][16], prod_s0[0]} + {prod_s0[1][16], prod_s0[1]};
                    sum_s1[1] <= {prod_s0[2][16], prod_s0[2]} + {prod_s0[3][16], prod_s0[3]};
                    sum_s1[2] <= {prod_s0[4][16], prod_s0[4]} + {prod_s0[5][16], prod_s0[5]};
                    sum_s1[3] <= {prod_s0[6][16], prod_s0[6]} + {prod_s0[7][16], prod_s0[7]};
                    sum_s1[4] <= {{1{prod_s0[8][16]}}, prod_s0[8]};
                end
            end

            if (r2) begin
                v2 <= v1;
                if (v1) begin
                    l2 <= l1;
                    sum_s2[0] <= {sum_s1[0][17], sum_s1[0]} + {sum_s1[1][17], sum_s1[1]};
                    sum_s2[1] <= {sum_s1[2][17], sum_s1[2]} + {sum_s1[3][17], sum_s1[3]};
                    sum_s2[2] <= {{1{sum_s1[4][17]}}, sum_s1[4]};
                end
            end

            if (r3) begin
                v3 <= v2;
                if (v2) begin
                    l3 <= l2;
                    sum_s3[0] <= {sum_s2[0][18], sum_s2[0]} + {sum_s2[1][18], sum_s2[1]};
                    sum_s3[1] <= {{1{sum_s2[2][18]}}, sum_s2[2]};
                end
            end

            if (r4) begin
                v4 <= v3;
                if (v3) begin
                    l4 <= l3;
                    sum_s4 <= sum_s3[0] + sum_s3[1];
                end
            end
        end
    end
endmodule
