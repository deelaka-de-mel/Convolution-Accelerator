// Two-stage elastic quantizer: symmetric round-to-nearest (ties away from zero),
// arithmetic right shift, then clamp to unsigned 8-bit pixel range [0,255].
module quantizer #(
    parameter int IN_W  = 20,
    parameter int OUT_W = 8
) (
    input  logic clk,
    input  logic rst,

    input  logic signed [IN_W-1:0] s_axis_tdata,
    input  logic                   s_axis_tvalid,
    output logic                   s_axis_tready,
    input  logic                   s_axis_tlast,

    output logic [OUT_W-1:0] m_axis_tdata,
    output logic             m_axis_tvalid,
    input  logic             m_axis_tready,
    output logic             m_axis_tlast,

    input  logic [4:0] quant_shift
);
    logic signed [IN_W:0] rounded_s0;
    logic [OUT_W-1:0] data_s1;
    logic v0, v1, l0, l1;
    logic r0, r1;

    function automatic logic signed [IN_W:0] round_shift(
        input logic signed [IN_W-1:0] x,
        input logic [4:0] sh
    );
        logic [IN_W:0] magnitude;
        logic [IN_W:0] half;
        logic [IN_W:0] rounded_magnitude;
        begin
            if (sh == 0) begin
                round_shift = {x[IN_W-1], x};
            end else if (sh > IN_W) begin
                round_shift = '0;
            end else begin
                magnitude = x[IN_W-1] ? $unsigned(-$signed({x[IN_W-1],x})) : $unsigned({1'b0,x});
                half = '0;
                half = ({{IN_W{1'b0}},1'b1} << (sh-1));
                rounded_magnitude = (magnitude + half) >> sh;
                if (x[IN_W-1])
                    round_shift = -$signed(rounded_magnitude);
                else
                    round_shift = $signed(rounded_magnitude);
            end
        end
    endfunction

    always_comb begin
        r1 = !v1 || m_axis_tready;
        r0 = !v0 || r1;
        s_axis_tready = r0;
    end

    assign m_axis_tvalid = v1;
    assign m_axis_tdata  = data_s1;
    assign m_axis_tlast  = l1;

    always_ff @(posedge clk) begin
        if (rst) begin
            v0 <= 1'b0;
            v1 <= 1'b0;
            l0 <= 1'b0;
            l1 <= 1'b0;
            rounded_s0 <= '0;
            data_s1 <= '0;
        end else begin
            if (r0) begin
                v0 <= s_axis_tvalid;
                if (s_axis_tvalid) begin
                    rounded_s0 <= round_shift(s_axis_tdata, quant_shift);
                    l0 <= s_axis_tlast;
                end
            end

            if (r1) begin
                v1 <= v0;
                if (v0) begin
                    l1 <= l0;
                    if (rounded_s0 < 0)
                        data_s1 <= '0;
                    else if ($unsigned(rounded_s0) > ((1 << OUT_W)-1))
                        data_s1 <= {OUT_W{1'b1}};
                    else
                        data_s1 <= rounded_s0[OUT_W-1:0];
                end
            end
        end
    end
endmodule
