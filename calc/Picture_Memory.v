`timescale 1ns / 1ps

// picture 96 x 64, two copies
// draw to back, show front, flip swaps

module Picture_Memory (
    input clk,
    input we,
    input [12:0] waddr,
    input [7:0] wdata,
    input flip,
    input [12:0] raddr,
    output reg [7:0] rdata = 0
);

    reg [7:0] fb [0:16383];
    reg front = 0;
    integer i;
    initial for (i = 0; i < 16384; i = i + 1) fb[i] = 8'hFF;

    always @ (posedge clk) begin
        if (we) fb[{~front, waddr}] <= wdata;
        rdata <= fb[{front, raddr}];
        if (flip) front <= ~front;
    end

endmodule
