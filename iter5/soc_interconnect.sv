module soc_interconnect (
    input logic clk,
    input logic rst,

    // PicoRV32 memory interface
    input  logic        mem_valid,
    input  logic [31:0] mem_addr,
    input  logic [31:0] mem_wdata,
    input  logic [3:0]  mem_wstrb,

    output logic        mem_ready,
    output logic [31:0] mem_rdata,

    // Accelerator register interface
    output logic        reg_valid,
    output logic [7:0]  reg_addr,
    output logic [31:0] reg_wdata,
    output logic [3:0]  reg_wstrb,

    input logic         reg_ready,
    input logic [31:0]  reg_rdata,

    // Image RAM CPU interface
    output logic        image_cpu_en,
    output logic        image_cpu_wr_en,
    output logic [3:0]  image_cpu_wstrb,
    output logic [13:0] image_cpu_addr,
    output logic [31:0] image_cpu_wdata,

    input logic [31:0] image_cpu_rdata,
    input logic        image_cpu_rvalid,

    // Result RAM CPU interface
    output logic        result_cpu_en,
    output logic        result_cpu_wr_en,
    output logic [3:0]  result_cpu_wstrb,
    output logic [13:0] result_cpu_addr,
    output logic [31:0] result_cpu_wdata,

    input logic [31:0] result_cpu_rdata,
    input logic        result_cpu_rvalid
);

    typedef enum logic [1:0] {
    IDLE,
    WAIT_READ,
    WAIT_WRITE,
    RESPOND
    } state_t;

    state_t state, next_state;

    logic select_regs;

    assign select_regs = (mem_addr[31:8] == 24'h003000);

    assign reg_valid = mem_valid && select_regs;

    assign reg_addr = mem_addr[7:0];

    assign reg_wdata = mem_wdata;
    assign reg_wstrb = mem_wstrb;

    always_comb begin

        mem_ready = 1'b0;
        mem_rdata = 32'b0;

        if (select_regs && mem_valid) begin
            mem_ready = reg_ready;
            mem_rdata = reg_rdata;
        end

    end

    logic select_image;
    logic select_result;
    logic selected_result;  //1 when the result ram is selected
    logic [31:0] read_data_reg;

    assign select_image = (mem_addr[31:16] == 16'h0010);
    assign select_result = (mem_addr[31:16] == 16'h0020);

    assign image_cpu_addr  = mem_addr[15:2];
    assign image_cpu_wdata = mem_wdata;
    assign image_cpu_wstrb = mem_wstrb;

    assign result_cpu_addr  = mem_addr[15:2];
    assign result_cpu_wdata = mem_wdata;
    assign result_cpu_wstrb = mem_wstrb;

    //state transitions
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
        end

        else state <= next_state;
    end
    // result ram or image ram access identifier
    always_ff @(posedge clk) begin
        if (rst) selected_result <= 0;
        else if ((state==IDLE) && mem_valid && (select_image || select_result))
            selected_result <= select_result; 
    end

    //next state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (mem_valid && (select_image||select_result)) begin
                    if (mem_wstrb == 4'b0000) begin
                        next_state = WAIT_READ;
                    end

                    else begin
                        next_state = WAIT_WRITE;
                    end
                end
            end

            WAIT_READ : begin
                if (selected_result) begin
                    if (result_cpu_rvalid)
                        next_state = RESPOND;
                end

                else begin
                    if(image_cpu_rvalid)
                        next_state = RESPOND; 
                end
            end 

            WAIT_WRITE : begin
                next_state = RESPOND;
            end

            RESPOND : next_state = IDLE;

            default: next_state = IDLE;
        endcase
    end

    assign image_cpu_en =
    !rst && (state == IDLE) && mem_valid && select_image;

    assign result_cpu_en =
        !rst && (state == IDLE) && mem_valid && select_result;

    assign image_cpu_wr_en =
        image_cpu_en && (|mem_wstrb);

    assign result_cpu_wr_en =
        result_cpu_en && (|mem_wstrb);


endmodule