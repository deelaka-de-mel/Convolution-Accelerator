`timescale 1ns/1ps
module tb_soc_interconnect;
    logic clk = 1'b0;
    always #10 clk = ~clk;
    logic rst = 1'b1, accel_busy = 1'b0;
    logic mem_valid = 0;
    logic [31:0] mem_addr = 0, mem_wdata = 0, mem_rdata;
    logic [3:0] mem_wstrb = 0;
    logic mem_ready;

    logic reg_valid,reg_ready;
    logic [7:0] reg_addr;
    logic [31:0] reg_wdata,reg_rdata;
    logic [3:0] reg_wstrb;
    logic signed [7:0] weights [0:8];
    logic [4:0] quant_shift;
    logic start,done,error;

    logic uart_valid,uart_ready=1'b1;
    logic [7:0] uart_addr;
    logic [31:0] uart_wdata,uart_rdata=32'hAABBCCDD;
    logic [3:0] uart_wstrb;

    logic prog_cpu_en, prog_cpu_wr_en,prog_cpu_rvalid=0;
    logic [13:0] prog_cpu_addr;
    logic [3:0] prog_cpu_wstrb;
    logic [31:0] prog_cpu_wdata,prog_cpu_rdata=0;
    logic image_cpu_en,image_cpu_wr_en,image_cpu_rvalid=0;
    logic [13:0] image_cpu_addr;
    logic [3:0] image_cpu_wstrb;
    logic [31:0] image_cpu_wdata,image_cpu_rdata=0;
    logic result_cpu_en,result_cpu_wr_en,result_cpu_rvalid=0;
    logic [13:0] result_cpu_addr;
    logic [3:0] result_cpu_wstrb;
    logic [31:0] result_cpu_wdata,result_cpu_rdata=0;

    soc_interconnect u_bus (.*);
    accelerator_regs #(.IMG_WIDTH(256),.IMG_HEIGHT(256)) u_regs (
        .clk(clk),.rst(rst),.reg_valid(reg_valid),.reg_ready(reg_ready),
        .reg_addr(reg_addr),.reg_wdata(reg_wdata),.reg_wstrb(reg_wstrb),
        .reg_rdata(reg_rdata),.weights(weights),.quant_shift(quant_shift),
        .start(start),.busy(accel_busy),.done(done),.error(error));

    // One-cycle synchronous RAM models. Any CPU enable is one request pulse.
    logic [31:0] model_prog [0:31];
    logic [31:0] model_img [0:31];
    logic [31:0] model_result [0:31];
    integer img_pulses = 0;
    always_ff @(posedge clk) begin
        if (rst) begin
            prog_cpu_rvalid <= 0;
            image_cpu_rvalid <= 0;
            result_cpu_rvalid <= 0;
        end else begin
            prog_cpu_rvalid <= prog_cpu_en && !prog_cpu_wr_en;
            image_cpu_rvalid <= image_cpu_en && !image_cpu_wr_en;
            result_cpu_rvalid <= result_cpu_en && !result_cpu_wr_en;
            if (prog_cpu_en) begin
                if (prog_cpu_wr_en) begin
                    for (int i=0; i<4; i++) if(prog_cpu_wstrb[i])
                        model_prog[prog_cpu_addr][8*i +: 8] <= prog_cpu_wdata[8*i +: 8];
                end else prog_cpu_rdata <= model_prog[prog_cpu_addr];
            end
            if (image_cpu_en) begin
                img_pulses <= img_pulses + 1;
                if (image_cpu_wr_en) begin
                    for (int i=0; i<4; i++) if(image_cpu_wstrb[i])
                        model_img[image_cpu_addr][8*i +: 8] <= image_cpu_wdata[8*i +: 8];
                end else image_cpu_rdata <= model_img[image_cpu_addr];
            end
            if (result_cpu_en) begin
                if (result_cpu_wr_en) begin
                    for (int i=0; i<4; i++) if(result_cpu_wstrb[i])
                        model_result[result_cpu_addr][8*i +: 8] <= result_cpu_wdata[8*i +: 8];
                end else result_cpu_rdata <= model_result[result_cpu_addr];
            end
        end
    end

    task automatic transact(input logic [31:0] addr,
        input logic [31:0] wdata, input logic [3:0] wstrb,
        output logic [31:0] read_value);
        @(negedge clk);
        mem_addr = addr;
        mem_wdata = wdata;
        mem_wstrb = wstrb;
        mem_valid = 1;
        wait(mem_ready === 1'b1);
        read_value = mem_rdata;
        @(posedge clk); // Complete the PicoRV32 handshake.
        @(negedge clk);
        mem_valid = 0;
        mem_wstrb = 0;
    endtask

    initial begin
        #100000;
        $fatal(1,"Global interconnect test timeout");
    end

    logic [31:0] got;
    initial begin
        done=0;
        error=0;
        repeat(4) @(negedge clk);
        rst=0;
        transact(32'h0030_0000,32'hffff_fffe,4'b0001,got);
        if (weights[0] !== -8'sd2) $fatal(1,"weight write");
        transact(32'h0030_0000,0,0,got);
        if (got !== 32'hffff_fffe) $fatal(1,"weight read: %h",got);
        transact(32'h0030_0024,13,4'b0001,got);
        if (quant_shift !== 5'd13) $fatal(1,"quant shift");
        transact(32'h0030_0028,0,0,got);
        if (got !== 256) $fatal(1,"dimension");

        transact(32'h0010_0000,32'h12345678,4'b1111,got);
        transact(32'h0010_0000,0,0,got);
        if (got !== 32'h12345678) $fatal(1,"image read: %h",got);
        transact(32'h0010_0000,32'h0000aa00,4'b0010,got);
        transact(32'h0010_0000,0,0,got);
        if (got !== 32'h1234aa78) $fatal(1,"image byte strobes: %h",got);

        transact(32'h0020_0004,32'hcafebabe,4'b1111,got);
        transact(32'h0020_0004,0,0,got);
        if (got !== 32'hcafebabe) $fatal(1,"result RAM read: %h",got);
        transact(32'h0000_0008,32'hdeadbeef,4'b1111,got);
        transact(32'h0000_0008,0,0,got);
        if (got !== 32'hdeadbeef) $fatal(1,"program RAM: %h",got);
        transact(32'h0040_0004,0,0,got);
        if (got !== 32'hAABBCCDD) $fatal(1,"UART read: %h",got);

        // RAM accesses must remain stalled while accelerator owns its RAMs.
        @(negedge clk);
        accel_busy = 1;
        mem_addr = 32'h0010_0000;
        mem_valid = 1;
        repeat(3) begin
            @(negedge clk);
            if (mem_ready || image_cpu_en) $fatal(1,"RAM not stalled while busy");
        end
        mem_valid = 0;
        accel_busy = 0;

        $display("PASS: interconnect RAM, MMIO, write strobes, busy stall");
        $finish;
    end
endmodule
