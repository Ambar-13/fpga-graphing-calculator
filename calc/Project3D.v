`timescale 1ns / 1ps

// Rotates a point by yaw (about z) then pitch, and projects it to the screen.
// Pipelined: one point in per cycle, result 5 cycles later.
// Points are Q8.8, sin/cos are Q1.14. Also used for normals (Q1.14 in, Q1.14 out
// on x1/y2/z2). scale = pixels per unit x 256. The caller looks up the four sines.

module Project3D (
    input clk,
    input [11:0] scale,
    input signed [15:0] x, y, z,
    output reg signed [11:0] sx = 0,        // screen column / row
    output reg signed [11:0] sy = 0,
    output reg signed [15:0] x1o = 0,       // rotated point, y2 = depth
    output reg signed [15:0] y2o = 0,
    output reg signed [15:0] z2o = 0,
    input signed [15:0] cy, syw, cp, sp     // cos yaw, sin yaw, cos pitch, sin pitch (Q1.14)
);
    wire signed [12:0] sc = {1'b0, scale};

    // stage 1
    reg signed [31:0] a1 = 0, a2 = 0, a3 = 0, a4 = 0;
    reg signed [15:0] z_1 = 0;
    // stage 2
    reg signed [15:0] x1_2 = 0, y1_2 = 0, z_2 = 0;
    // stage 3
    reg signed [31:0] b1 = 0, b2 = 0, b3 = 0, b4 = 0;
    reg signed [15:0] x1_3 = 0;
    // stage 4
    reg signed [15:0] x1_4 = 0, y2_4 = 0, z2_4 = 0;

    wire signed [32:0] x1_sum = a1 - a2;
    wire signed [32:0] y1_sum = a3 + a4;
    wire signed [32:0] y2_sum = b1 - b2;
    wire signed [32:0] z2_sum = b3 + b4;
    wire signed [29:0] px = x1_4 * sc;
    wire signed [29:0] pz = z2_4 * sc;

    always @ (posedge clk) begin
        a1 <= x * cy;  a2 <= y * syw;
        a3 <= x * syw; a4 <= y * cy;
        z_1 <= z;

        x1_2 <= x1_sum >>> 14;
        y1_2 <= y1_sum >>> 14;
        z_2 <= z_1;

        b1 <= y1_2 * cp;  b2 <= z_2 * sp;
        b3 <= y1_2 * sp;  b4 <= z_2 * cp;
        x1_3 <= x1_2;

        x1_4 <= x1_3;
        y2_4 <= y2_sum >>> 14;
        z2_4 <= z2_sum >>> 14;

        sx  <= 12'sd48 + (px >>> 16);
        sy  <= 12'sd34 - (pz >>> 16);
        x1o <= x1_4;
        y2o <= y2_4;
        z2o <= z2_4;
    end

endmodule
