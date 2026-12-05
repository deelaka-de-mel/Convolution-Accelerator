// Self-checking testbench for the in-place 512x512 accelerator core.
// - Loads a random W x H image through the CPU image port (byte writes like
//   the firmware's sb, and word writes), runs the accelerator, reads the
//   (W-2)x(H-2) result back through the CPU result port, compares it with a
//   golden model (round half away from zero, clamp 0..255).
// - Checks that every result write lands on an address the reader has
//   already passed (in-place safety).
// - Runs 3 frames back to back with different kernels/shifts.
//
// Icarus:  iverilog -g2012 -s tb_conv_inplace -P tb_conv_inplace.W=512 -P tb_conv_inplace.H=512 \
//            -o tb.vvp tb/tb_conv_inplace.sv rtl/conv_accelerator_core.sv rtl/image_ram.sv \
//            rtl/window_generator.sv rtl/conv_pe.sv rtl/quantizer.sv rtl/sync_fifo.sv \
//            rtl/result_writer.sv sim/image_ram_ip_model.v && vvp tb.vvp
module tb_conv_inplace;
    parameter int W = 16;
    parameter int H = 12;
    localparam int N     = W*H;
    localparam int OW    = W-2;
    localparam int OH    = H-2;
    localparam int ON    = OW*OH;
    localparam int WORDS = (N+3)/4;
    localparam int AW    = $clog2(WORDS);

    logic clk = 0, rst = 1, start = 0;
    always #10 clk = ~clk;   // 50 MHz

    logic signed [7:0] weights [0:8];
    logic [4:0] quant_shift;

    logic        i_en=0, i_we=0, r_en=0, r_we=0;
    logic [3:0]  i_strb=0, r_strb=0;
    logic [AW-1:0] i_addr=0, r_addr=0;
    logic [31:0] i_wdata=0, r_wdata=0, i_rdata, r_rdata;
    logic        i_rvalid, r_rvalid;
    logic busy, done, error, windows_done;

    conv_accelerator_core #(.IMAGE_WIDTH(W), .IMAGE_HEIGHT(H)) dut (
        .clk(clk), .rst(rst), .start(start),
        .weights(weights), .quant_shift(quant_shift),
        .image_cpu_en(i_en), .image_cpu_wr_en(i_we), .image_cpu_wstrb(i_strb),
        .image_cpu_addr(i_addr), .image_cpu_wdata(i_wdata),
        .image_cpu_rdata(i_rdata), .image_cpu_rvalid(i_rvalid),
        .result_cpu_en(r_en), .result_cpu_wr_en(r_we), .result_cpu_wstrb(r_strb),
        .result_cpu_addr(r_addr), .result_cpu_wdata(r_wdata),
        .result_cpu_rdata(r_rdata), .result_cpu_rvalid(r_rvalid),
        .busy(busy), .done(done), .error(error), .windows_done(windows_done)
    );

    // ---------------- in-place safety monitor ----------------
    integer next_rd = 0;          // next byte address the reader will request
    integer min_gap = 1 << 30;
    integer hazard_errors = 0;
    always @(posedge clk) begin
        if (dut.ram_wr_en) begin
            if (dut.ram_wr_addr >= next_rd) begin
                hazard_errors = hazard_errors + 1;
                $display("HAZARD: write addr %0d not behind reader (next read %0d)",
                         dut.ram_wr_addr, next_rd);
            end
            if (next_rd - dut.ram_wr_addr < min_gap) min_gap = next_rd - dut.ram_wr_addr;
        end
        if (dut.image_rd_en) next_rd = dut.image_rd_addr + 1;
    end

    // ---------------- golden model ----------------
    logic [7:0] img  [0:N-1];
    logic [7:0] gold [0:ON-1];
    integer wts [0:8];

    task automatic compute_golden(input integer shift);
        integer x, y, kx, ky, total, mag;
        for (y = 0; y < OH; y++)
            for (x = 0; x < OW; x++) begin
                total = 0;
                for (ky = 0; ky < 3; ky++)
                    for (kx = 0; kx < 3; kx++)
                        total += wts[3*ky+kx] * img[(y+ky)*W + x+kx];
                if (shift != 0) begin
                    mag = ((total < 0 ? -total : total) + (1 << (shift-1))) >>> shift;
                    total = (total < 0) ? -mag : mag;
                end
                gold[y*OW+x] = (total < 0) ? 8'd0 : (total > 255) ? 8'd255 : total[7:0];
            end
    endtask

    // ---------------- CPU bus helpers (one request, interconnect-style) ----
    task automatic img_write(input integer word, input [3:0] strb, input [31:0] data);
        @(negedge clk); i_en=1; i_we=1; i_strb=strb; i_addr=word; i_wdata=data;
        @(negedge clk); i_en=0; i_we=0; i_strb=0;
    endtask

    task automatic res_read(input integer word, output [31:0] data);
        @(negedge clk); r_en=1; r_we=0; r_addr=word;
        @(negedge clk); r_en=0;
        if (!r_rvalid) begin $display("FAIL: no rvalid"); $finish; end
        data = r_rdata;
    endtask

    integer errors = 0;

    task automatic set_wts(input integer a0,a1,a2,a3,a4,a5,a6,a7,a8);
        wts[0]=a0; wts[1]=a1; wts[2]=a2; wts[3]=a3; wts[4]=a4;
        wts[5]=a5; wts[6]=a6; wts[7]=a7; wts[8]=a8;
    endtask

    task automatic run_frame(input integer frame, input integer shift, input bit byte_writes);
        integer i, cycles;
        logic [31:0] w;
        for (i = 0; i < N; i++) img[i] = $urandom;
        // corners / extremes
        img[0] = 8'hFF; img[N-1] = 8'h00; img[W-1] = 8'h80;
        for (i = 0; i < 9; i++) weights[i] = wts[i];
        quant_shift = shift;
        compute_golden(shift);

        // Load image (firmware-style byte stores, or word stores)
        if (byte_writes) begin
            for (i = 0; i < N; i++)
                img_write(i/4, 4'b0001 << (i%4), {4{img[i]}});   // PicoRV32 sb replicates
        end else begin
            for (i = 0; i < WORDS; i++)
                img_write(i, 4'b1111, {img[4*i+3], img[4*i+2], img[4*i+1], img[4*i]});
        end

        next_rd = 0;
        @(negedge clk); start = 1; @(negedge clk); start = 0;
        cycles = 0;
        while (!done && !error && cycles < 20*N) begin @(posedge clk); cycles++; end
        @(negedge clk);
        if (error || !done) begin
            $display("FAIL frame %0d: done=%0d error=%0d after %0d cycles", frame, done, error, cycles);
            errors++;
        end

        // Read result (CPU result window -> same RAM)
        for (i = 0; i < (ON+3)/4; i++) begin
            res_read(i, w);
            for (int b = 0; b < 4; b++)
                if (4*i+b < ON && w[8*b +: 8] !== gold[4*i+b]) begin
                    if (errors < 10)
                        $display("MISMATCH frame %0d pixel %0d (r%0d c%0d): got %0d exp %0d",
                                 frame, 4*i+b, (4*i+b)/OW, (4*i+b)%OW, w[8*b +: 8], gold[4*i+b]);
                    errors++;
                end
        end
        $display("frame %0d: %0dx%0d shift=%0d  %0d cycles  min read-write gap=%0d bytes",
                 frame, W, H, shift, cycles, min_gap);
    endtask

    initial begin
        quant_shift = 0;
        for (int i = 0; i < 9; i++) weights[i] = 0;
        repeat (5) @(posedge clk);
        rst = 0;
        repeat (3) @(posedge clk);

        // Frame 0: sharpen, byte writes exactly like firmware
        set_wts(0,-1,0, -1,5,-1, 0,-1,0);
        run_frame(0, 2, 1'b1);
        // Frame 1: box blur
        set_wts(1,1,1, 1,1,1, 1,1,1);
        run_frame(1, 3, 1'b0);
        // Frame 2: asymmetric signed kernel (catches orientation bugs)
        set_wts(-128,7,0, 3,127,-9, 1,-2,5);
        run_frame(2, 7, 1'b0);

        if (errors == 0 && hazard_errors == 0)
            $display("PASS: %0dx%0d in-place, 3 frames bit-exact", W, H);
        else
            $display("FAIL: %0d mismatches, %0d hazards", errors, hazard_errors);
        $finish;
    end
endmodule
