`timescale 1ns/1ps
module tb_conv_smoke;
    localparam int W=5, H=5;
    logic clk=0;
    always #10 clk = ~clk;
    logic rst=1,start=0;
    logic signed [7:0] weights [0:8];
    logic [4:0] quant_shift=0;
    logic image_cpu_en=0,image_cpu_wr_en=0,image_cpu_rvalid;
    logic [3:0] image_cpu_wstrb=0;
    logic [2:0] image_cpu_addr=0;
    logic [31:0] image_cpu_wdata=0,image_cpu_rdata;
    logic result_cpu_en=0,result_cpu_wr_en=0,result_cpu_rvalid;
    logic [3:0] result_cpu_wstrb=0;
    logic [2:0] result_cpu_addr=0;
    logic [31:0] result_cpu_wdata=0,result_cpu_rdata;
    logic busy,done,error,windows_done,pixel_written;
    conv_accelerator_core #(.IMAGE_WIDTH(W),.IMAGE_HEIGHT(H),
        .RAM_WORDS(8),.FIFO_DEPTH(32)) dut (.*);

    task automatic write_image(input int word_addr,input logic [31:0] value);
        @(negedge clk);
        image_cpu_en=1; image_cpu_wr_en=1;
        image_cpu_addr=3'(word_addr);
        image_cpu_wstrb=4'hf; image_cpu_wdata=value;
        @(negedge clk);
        image_cpu_en=0; image_cpu_wr_en=0;
    endtask
    task automatic read_result(input int byte_addr, output logic [7:0] value);
        logic [31:0] v;
        @(negedge clk);
        result_cpu_addr=3'(byte_addr/4);
        result_cpu_wr_en=0;
        result_cpu_en=1;
        @(posedge clk);
        #1;
        if (!result_cpu_rvalid) $fatal(1,"result read missing rvalid");
        v=result_cpu_rdata;
        value=v[8*(byte_addr%4) +: 8];
        @(negedge clk);
        result_cpu_en=0;
    endtask

    logic [7:0] got;
    int expected [0:8];
    initial begin
        expected[0]=63; expected[1]=72; expected[2]=81;
        expected[3]=108; expected[4]=117; expected[5]=126;
        expected[6]=153; expected[7]=162; expected[8]=171;
        for (int i=0;i<9;i++) weights[i]=8'sd1;
        repeat(4) @(negedge clk);
        rst=0;
        // Store pixels 1..25 in little-endian byte lanes.
        for (int i=0;i<7;i++) begin
            logic [31:0] value;
            value=0;
            for (int j=0;j<4;j++) if (4*i+j < 25)
                value[8*j +:8] = 8'(4*i+j+1);
            write_image(i,value);
        end
        @(negedge clk);
        start=1;
        @(negedge clk);
        start=0;
        begin : wait_for_done
          int cycles;
          cycles=0;
          while (!done && cycles<3000) begin
            @(negedge clk);
            cycles++;
          end
          if (!done) $fatal(1,"Convolution timeout");
        end
        if (error) $fatal(1,"convolution error");
        for (int i=0;i<9;i++) begin
            read_result(i,got);
            if (got !== 8'(expected[i]))
                $fatal(1,"result[%0d] got=%0d expected=%0d",i,got,expected[i]);
        end
        $display("PASS: 5x5 convolution yielded all 9 correct pixels");
        $finish;
    end
endmodule

