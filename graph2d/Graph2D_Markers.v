`timescale 1ns / 1ps

// Graph2D_Markers: list of points found (up to 24)
// Each marker = {type, slot, x, y}, type: 0 root, 1 max, 2 min, 3 crossing

module Graph2D_Markers (
    input clk,
    input clear,               // Empty the list
    input add,                 // Add one marker
    input [67:0] add_data,
    output reg [4:0] count = 0,
    output full,
    // Two read ports (renderer and info panel)
    input [4:0] read_a,
    output [67:0] data_a,
    input [4:0] read_b,
    output [67:0] data_b
    );

    parameter MAX = 24;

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
