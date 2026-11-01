`timescale 1ns / 1ps

// Graph2D_Samples: memory with f1, f2, f3 and the slope at each column
// Each entry: {valid, value}. rdata appears one clock after raddr.

module Graph2D_Samples (
    input clk,
    // Write a sample (we picks f1, f2 or f3)
    input [6:0] waddr,
    input [2:0] we,
    input [32:0] wdata,
    // Write a derivative
    input [6:0] dwaddr,
    input dwe,
    input [32:0] dwdata,
    // Read all four at one column
    input [6:0] raddr,
    output reg [131:0] rdata = 0
    );

    reg [32:0] f1  [0:95];
    reg [32:0] f2  [0:95];
    reg [32:0] f3  [0:95];
    reg [32:0] der [0:95];

    integer i;
    initial begin
        for (i = 0; i < 96; i = i + 1) begin
            f1[i] = 0;
            f2[i] = 0;
            f3[i] = 0;
            der[i] = 0;
        end
    end

    always @ (posedge clk) begin
        if (we[0]) f1[waddr] <= wdata;
        if (we[1]) f2[waddr] <= wdata;
        if (we[2]) f3[waddr] <= wdata;
        if (dwe) der[dwaddr] <= dwdata;
        rdata <= {der[raddr], f3[raddr], f2[raddr], f1[raddr]};
    end

endmodule
