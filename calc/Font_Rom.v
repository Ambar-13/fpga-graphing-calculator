`timescale 1ns / 1ps

// The one font table (font.mem, 5x7 in 6x8 cells), with two read ports so the left screen
// and the drawing unit can both use it. addr = char * 5 + column, data bit r = row r.

module Font_Rom (
    input clk,
    input [9:0] addr_a,
    output reg [7:0] data_a = 0,
    input [9:0] addr_b,
    output reg [7:0] data_b = 0
);

    (* rom_style = "block" *) reg [7:0] rom [0:639];
    initial $readmemh("font.mem", rom);

    always @ (posedge clk) begin
        data_a <= rom[addr_a];
        data_b <= rom[addr_b];
    end

endmodule
