`timescale 1ns / 1ps

// XY_Convert: value <-> pixel for the current view (no clock)
// One pixel = 2^pw_shift, so * and / are shifts. Pixels kept in -2048..2047.

module XY_Convert (
    input signed [31:0] cx,
    input signed [31:0] cy,
    input [4:0] pw_shift,
    // Pixel -> value
    input [6:0] col,
    input [5:0] row,
    output signed [31:0] x_of_col,
    output signed [31:0] y_of_row,
    // Value -> pixel
    input signed [31:0] x_val,
    input signed [31:0] y_val,
    output signed [11:0] col_of_x,
    output signed [11:0] row_of_y
    );

    wire signed [31:0] col32 = {25'd0, col};
    wire signed [31:0] row32 = {26'd0, row};

    assign x_of_col = cx + ((col32 - 48) <<< pw_shift);
    assign y_of_row = cy + ((32 - row32) <<< pw_shift);

    // 33 bits so the subtraction cannot overflow
    wire signed [32:0] dx = x_val - cx;
    wire signed [32:0] dy = y_val - cy;
    wire signed [32:0] c = (dx >>> pw_shift) + 48;
    wire signed [32:0] r = 32 - (dy >>> pw_shift);

    assign col_of_x = (c > 2047) ? 2047 : (c < -2048) ? -2048 : c[11:0];
    assign row_of_y = (r > 2047) ? 2047 : (r < -2048) ? -2048 : r[11:0];

endmodule
