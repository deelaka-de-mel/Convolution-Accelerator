// PicoRV32 single-outstanding native memory bus to three synchronous RAMs,
// accelerator MMIO registers, and UART MMIO registers.
//
// 512x512 version: the image and result windows are now 1 MiB each
// (0x0010_0000-0x001F_FFFF and 0x0020_0000-0x002F_FFFF) with 18-bit word
// addresses. Program RAM is unchanged (64 KiB, 14-bit word address).
module soc_interconnect (
    input  logic clk,
    input  logic rst,
    input  logic accel_busy,
    input  logic mem_valid,
    input  logic [31:0] mem_addr,
    input  logic [31:0] mem_wdata,
    input  logic [3:0] mem_wstrb,
    output logic mem_ready,
    output logic [31:0] mem_rdata,

    output logic reg_valid,
    output logic [7:0] reg_addr,
    output logic [31:0] reg_wdata,
    output logic [3:0] reg_wstrb,
    input  logic reg_ready,
    input  logic [31:0] reg_rdata,

    output logic uart_valid,
    output logic [7:0] uart_addr,
    output logic [31:0] uart_wdata,
    output logic [3:0] uart_wstrb,
    input  logic uart_ready,
    input  logic [31:0] uart_rdata,

    output logic prog_cpu_en,
    output logic prog_cpu_wr_en,
    output logic [3:0] prog_cpu_wstrb,
    output logic [13:0] prog_cpu_addr,
    output logic [31:0] prog_cpu_wdata,
    input  logic [31:0] prog_cpu_rdata,
    input  logic prog_cpu_rvalid,

    output logic image_cpu_en,
    output logic image_cpu_wr_en,
    output logic [3:0] image_cpu_wstrb,
    output logic [17:0] image_cpu_addr,
    output logic [31:0] image_cpu_wdata,
    input  logic [31:0] image_cpu_rdata,
    input  logic image_cpu_rvalid,

    output logic result_cpu_en,
    output logic result_cpu_wr_en,
    output logic [3:0] result_cpu_wstrb,
    output logic [17:0] result_cpu_addr,
    output logic [31:0] result_cpu_wdata,
    input  logic [31:0] result_cpu_rdata,
    input  logic result_cpu_rvalid
);
    localparam logic [1:0] SRC_PROGRAM=2'd0, SRC_IMAGE=2'd1, SRC_RESULT=2'd2;
    typedef enum logic [1:0] {IDLE, WAIT_READ, WAIT_WRITE, RESPOND} state_t;
    state_t state, next_state;
    logic [1:0] saved_source;
    logic [31:0] read_data_reg;
    logic select_program, select_image, select_result, select_regs, select_uart;
    logic ram_request, ram_write;

    assign select_program = (mem_addr[31:16] == 16'h0000);
    assign select_image   = (mem_addr[31:20] == 12'h001);
    assign select_result  = (mem_addr[31:20] == 12'h002);
    assign select_regs    = (mem_addr[31:8]  == 24'h003000);
    assign select_uart    = (mem_addr[31:8]  == 24'h004000);

    // Prevent firmware from corrupting either image during computation.
    assign ram_request = !rst && state == IDLE && mem_valid &&
        (select_program || ((select_image || select_result) && !accel_busy));
    assign ram_write = |mem_wstrb;

    assign reg_valid  = !rst && state == IDLE && mem_valid && select_regs;
    assign reg_addr   = mem_addr[7:0];
    assign reg_wdata  = mem_wdata;
    assign reg_wstrb  = mem_wstrb;
    assign uart_valid = !rst && state == IDLE && mem_valid && select_uart;
    assign uart_addr  = mem_addr[7:0];
    assign uart_wdata = mem_wdata;
    assign uart_wstrb = mem_wstrb;

    assign prog_cpu_en       = ram_request && select_program;
    assign image_cpu_en      = ram_request && select_image;
    assign result_cpu_en     = ram_request && select_result;
    assign prog_cpu_wr_en    = prog_cpu_en && ram_write;
    assign image_cpu_wr_en   = image_cpu_en && ram_write;
    assign result_cpu_wr_en  = result_cpu_en && ram_write;
    assign prog_cpu_wstrb    = mem_wstrb;
    assign image_cpu_wstrb   = mem_wstrb;
    assign result_cpu_wstrb  = mem_wstrb;
    assign prog_cpu_addr     = mem_addr[15:2];
    assign image_cpu_addr    = mem_addr[19:2];
    assign result_cpu_addr   = mem_addr[19:2];
    assign prog_cpu_wdata    = mem_wdata;
    assign image_cpu_wdata   = mem_wdata;
    assign result_cpu_wdata  = mem_wdata;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            saved_source <= SRC_PROGRAM;
            read_data_reg <= '0;
        end else begin
            state <= next_state;
            if (ram_request) begin
                if (select_program) saved_source <= SRC_PROGRAM;
                else if (select_image) saved_source <= SRC_IMAGE;
                else saved_source <= SRC_RESULT;
            end
            if (state == WAIT_READ) begin
                case (saved_source)
                    SRC_PROGRAM: if (prog_cpu_rvalid) read_data_reg <= prog_cpu_rdata;
                    SRC_IMAGE:   if (image_cpu_rvalid) read_data_reg <= image_cpu_rdata;
                    SRC_RESULT:  if (result_cpu_rvalid) read_data_reg <= result_cpu_rdata;
                    default: ;
                endcase
            end
        end
    end

    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (ram_request) begin
                    // if/else instead of ?: so Icarus accepts the enum assignment
                    if (ram_write) next_state = WAIT_WRITE;
                    else           next_state = WAIT_READ;
                end
            end
            WAIT_READ: begin
                case (saved_source)
                    SRC_PROGRAM: if (prog_cpu_rvalid) next_state = RESPOND;
                    SRC_IMAGE:   if (image_cpu_rvalid) next_state = RESPOND;
                    SRC_RESULT:  if (result_cpu_rvalid) next_state = RESPOND;
                    default: next_state = IDLE;
                endcase
            end
            WAIT_WRITE: next_state = RESPOND;
            RESPOND:   next_state = IDLE;
            default:   next_state = IDLE;
        endcase
    end

    always_comb begin
        mem_ready = 1'b0;
        mem_rdata = '0;
        if (!rst && mem_valid) begin
            if (state == IDLE) begin
                if (select_regs) begin
                    mem_ready = reg_ready;
                    mem_rdata = reg_rdata;
                end else if (select_uart) begin
                    mem_ready = uart_ready;
                    mem_rdata = uart_rdata;
                end
            end else if (state == RESPOND) begin
                mem_ready = 1'b1;
                mem_rdata = read_data_reg;
            end
        end
    end
    // Unknown addresses deliberately stall; an optional bus-error timer can
    // be added later. Only one native PicoRV32 transaction is outstanding.
endmodule
