`timescale 1ns/1ps
module tb_uart_loopback;
    logic clk=0;
    always #5 clk=~clk;
    logic rst=1;
    logic valid=0;
    logic [7:0] addr=0;
    logic [31:0] wdata=0,rdata;
    logic [3:0] wstrb=0;
    logic ready;
    logic serial_wire;

    uart_mmio #(.CLK_HZ(1000),.BAUD(100)) dut (
        .clk(clk),.rst(rst),.valid(valid),.addr(addr),
        .wdata(wdata),.wstrb(wstrb),.ready(ready),
        .rdata(rdata),.rx(serial_wire),.tx(serial_wire));

    task automatic send(input logic [7:0] value);
        @(negedge clk);
        valid=1;
        wstrb=4'b0001;
        addr=0;
        wdata={24'b0,value};
        wait(ready);
        @(posedge clk);
        @(negedge clk);
        valid=0;
        wstrb=0;
    endtask

    task automatic expect_byte(input logic [7:0] expected);
        @(negedge clk);
        addr=8'h04;
        while (rdata[0] !== 1'b1) @(negedge clk);
        addr=8'h00;
        #1;
        if (rdata[7:0] !== expected)
            $fatal(1,"UART received %02x expected %02x",rdata[7:0],expected);
        valid=1;
        @(posedge clk);
        @(negedge clk);
        valid=0;
    endtask

    initial begin
        repeat(4) @(negedge clk);
        rst=0;
        send(8'hA6);
        expect_byte(8'hA6);
        send(8'h5A);
        expect_byte(8'h5A);
        $display("PASS: UART transmitted and received two bytes");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1,"UART timeout");
    end
endmodule
