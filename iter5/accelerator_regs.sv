module accelerator_regs #(
    parameter int IMG_WIDTH  = 512,
    parameter int IMG_HEIGHT = 512
)(
    //cpu facing ports
    input logic clk,
    input logic rst,
    input logic reg_valid,  //CPU has a memory transaction that It wants to perform
    input logic [7:0] reg_addr,
    input logic [31:0] reg_wdata,
    input logic [3:0] reg_wstrb,
    output logic reg_ready,         //accelerator_regs is ready to accept the write into its registers
    output logic [31:0] reg_rdata,

    //datapath facing ports
    output logic signed [7:0] weights [0:8],
    output logic [4:0] quant_shift,
    output logic start,
    input logic busy,
    input logic done,
    input logic error

);
    logic write_request;
    assign write_request = |reg_wstrb;

    assign reg_ready = !rst && (!write_request || !busy);

    localparam logic [7:0] REG_WEIGHT0 = 8'h00;
    localparam logic [7:0] REG_WEIGHT1 = 8'h04;
    localparam logic [7:0] REG_WEIGHT2 = 8'h08; 
    localparam logic [7:0] REG_WEIGHT3 = 8'h0c;
    localparam logic [7:0] REG_WEIGHT4 = 8'h10;
    localparam logic [7:0] REG_WEIGHT5 = 8'h14; 
    localparam logic [7:0] REG_WEIGHT6 = 8'h18;
    localparam logic [7:0] REG_WEIGHT7 = 8'h1c;
    localparam logic [7:0] REG_WEIGHT8 = 8'h20;
    localparam logic [7:0] REG_QUANT_SHIFT = 8'h24; 
    localparam logic [7:0] REG_IMAGE_WIDTH = 8'h28;
    localparam logic [7:0] REG_IMAGE_HEIGHT = 8'h2c;
    localparam logic [7:0] REG_CONTROL = 8'h30;
    localparam logic [7:0] REG_STATUS = 8'h34;


    always_ff @(posedge clk) begin

        if (rst) begin
            for (int i=0;i<9; i++) weights[i] <= 8'b0;
            quant_shift <= 5'b0;
        end

        else begin
            if (reg_valid && reg_ready && reg_wstrb[0]) begin
                    case (reg_addr)
                        REG_WEIGHT0 : weights[0] <= reg_wdata[7:0];
                        REG_WEIGHT1 : weights[1] <= reg_wdata[7:0];
                        REG_WEIGHT2 : weights[2] <= reg_wdata[7:0];
                        REG_WEIGHT3 : weights[3] <= reg_wdata[7:0];
                        REG_WEIGHT4 : weights[4] <= reg_wdata[7:0];
                        REG_WEIGHT5 : weights[5] <= reg_wdata[7:0];
                        REG_WEIGHT6 : weights[6] <= reg_wdata[7:0];
                        REG_WEIGHT7 : weights[7] <= reg_wdata[7:0];
                        REG_WEIGHT8 : weights[8] <= reg_wdata[7:0];
                        REG_QUANT_SHIFT : quant_shift <= reg_wdata[4:0];

                        default: ;
                    endcase
                end
            end
        
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            start <= 1'b0;
        end
        else begin
            start <= 1'b0;  // Default: LOW every clock cycle

            if (reg_valid && reg_ready && reg_wstrb[0]) begin
                if (reg_addr == REG_CONTROL && reg_wdata[0])
                    start <= 1'b1;
            end
        end
    end

    //Reading registers

    always_comb begin
        reg_rdata = 32'b0;

        case (reg_addr)
            REG_WEIGHT0: reg_rdata = {{24{weights[0][7]}}, weights[0]};
            REG_WEIGHT1: reg_rdata = {{24{weights[1][7]}}, weights[1]};
            REG_WEIGHT2: reg_rdata = {{24{weights[2][7]}}, weights[2]};
            REG_WEIGHT3: reg_rdata = {{24{weights[3][7]}}, weights[3]};
            REG_WEIGHT4: reg_rdata = {{24{weights[4][7]}}, weights[4]};
            REG_WEIGHT5: reg_rdata = {{24{weights[5][7]}}, weights[5]};
            REG_WEIGHT6: reg_rdata = {{24{weights[6][7]}}, weights[6]};
            REG_WEIGHT7: reg_rdata = {{24{weights[7][7]}}, weights[7]};
            REG_WEIGHT8: reg_rdata = {{24{weights[8][7]}}, weights[8]};
            REG_QUANT_SHIFT: reg_rdata = {{27{1'b0}}, quant_shift};
            REG_STATUS : reg_rdata = {{29{1'b0}}, error, done, busy};
            REG_IMAGE_WIDTH:  reg_rdata = 32'(IMG_WIDTH);
            REG_IMAGE_HEIGHT: reg_rdata = 32'(IMG_HEIGHT);

            default: reg_rdata = '0;
        endcase
    end

endmodule