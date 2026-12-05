// SIMULATION-ONLY behavioural model of the Quartus image_ram_ip
// (altsyncram, 16384 x 8, BIDIR_DUAL_PORT, registered address, unregistered
// q, OLD_DATA same-port read-during-write). Use this with Icarus Verilog
// instead of rtl/image_ram_ip.v. Do NOT add it to the Quartus project.
module image_ram_ip (
    input  [13:0] address_a,
    input  [13:0] address_b,
    input         clock,
    input  [7:0]  data_a,
    input  [7:0]  data_b,
    input         rden_a,
    input         rden_b,
    input         wren_a,
    input         wren_b,
    output reg [7:0] q_a,
    output reg [7:0] q_b
);
    reg [7:0] mem [0:16383];
    always @(posedge clock) begin
        if (rden_a) q_a <= mem[address_a];
        if (rden_b) q_b <= mem[address_b];
        if (wren_a) mem[address_a] <= data_a;
        if (wren_b) mem[address_b] <= data_b;
    end
endmodule
