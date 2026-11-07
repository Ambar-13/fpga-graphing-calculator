`timescale 1ns / 1ps

// list of points found, up to 24
// marker = {type, slot, x, y}

module Graph2D_Markers (
    input clk,
    input clear,               // empty the list
    input add,                 // add one marker
    input [67:0] add_data,
    output reg [4:0] count = 0,
    output full,
    // two read ports
    input [4:0] read_a,
    output [67:0] data_a,
    input [4:0] read_b,
    output [67:0] data_b
);

    localparam MAX = 24;

    reg [67:0] list [0:MAX-1];

    integer i;
    initial begin
        for (i = 0; i < MAX; i = i + 1)
            list[i] = 0;
    end

    assign full = (count == MAX);
    assign data_a = list[read_a];
    assign data_b = list[read_b];

    always @ (posedge clk) begin
        if (clear)
            count <= 0;
        else if (add && !full) begin
            list[count] <= add_data;
            count <= count + 1;
        end
    end

endmodule
