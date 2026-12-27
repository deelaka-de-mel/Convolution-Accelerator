// PicoRV32 MMIO register block. Addresses are byte offsets from 0x0030_0000.
// All writes are accepted only while the accelerator is idle.
module accelerator_regs #(
    parameter int IMG_WIDTH = 256,
    parameter int IMG_HEIGHT = 256
) (
    input  logic clk,
    input  logic rst,
    input  logic reg_valid,
    input  logic [7:0] reg_addr,
    input  logic [31:0] reg_wdata,
    input  logic [3:0] reg_wstrb,
    output logic reg_ready,
    output logic [31:0] reg_rdata,
    output logic signed [7:0] weights [0:8],
    output logic [4:0] quant_shift,
    output logic start,
    input  logic busy,
    input  logic done,
    input  logic error
);
    localparam logic [7:0] REG_SHIFT  = 8'h24;
    localparam logic [7:0] REG_WIDTH  = 8'h28;
    localparam logic [7:0] REG_HEIGHT = 8'h2c;
    localparam logic [7:0] REG_CTRL   = 8'h30;
    localparam logic [7:0] REG_STATUS = 8'h34;

    // No zero-wstrb transaction can change the configuration.
    assign reg_ready = !rst && (!(|reg_wstrb) || !busy);

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i=0; i<9; i++) weights[i] <= '0;
            quant_shift <= '0;
            start <= 1'b0;
        end else begin
            start <= 1'b0;
            if (reg_valid && reg_ready && reg_wstrb[0]) begin
                if ((reg_addr <= 8'h20) && (reg_addr[1:0] == 2'b00))
                    weights[reg_addr[7:2]] <= reg_wdata[7:0];
                else begin
                    case (reg_addr)
                        REG_SHIFT: quant_shift <= reg_wdata[4:0];
                        REG_CTRL:  if (reg_wdata[0]) start <= 1'b1;
                        default: ;
                    endcase
                end
            end
        end
    end

    always_comb begin
        reg_rdata = '0;
        if ((reg_addr <= 8'h20) && (reg_addr[1:0] == 2'b00))
            reg_rdata = {{24{weights[reg_addr[7:2]][7]}}, weights[reg_addr[7:2]]};
        else begin
            case (reg_addr)
                REG_SHIFT:  reg_rdata = {27'b0, quant_shift};
                REG_WIDTH:  reg_rdata = 32'(IMG_WIDTH);
                REG_HEIGHT: reg_rdata = 32'(IMG_HEIGHT);
                REG_STATUS: reg_rdata = {29'b0, error, done, busy};
                default:    reg_rdata = '0;
            endcase
        end
    end
endmodule
