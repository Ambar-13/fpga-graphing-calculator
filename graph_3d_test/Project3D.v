`timescale 1ns / 1ps

// Rotates a point by yaw (about z) then pitch, and projects it to the screen.
// Pipelined: one point in per cycle, result 5 cycles later.
// Points are Q8.8, sin/cos are Q1.14. Also used for normals (Q1.14 in, Q1.14 out
// on x1/y2/z2).

module Project3D (
    input clk,
    input [7:0] yaw, pitch,
    input zoom,
    input signed [15:0] x, y, z,
    output reg signed [9:0] sx, sy,     // screen column / row
    output reg signed [15:0] x1o, y2o, z2o   // rotated point, y2 = depth
);

    reg signed [15:0] sine [0:255];
    initial $readmemh("sine.mem", sine);

    wire signed [15:0] cy = sine[yaw + 8'd64],   syw = sine[yaw];
    wire signed [15:0] cp = sine[pitch + 8'd64], sp = sine[pitch];
    wire signed [12:0] scale = zoom ? 13'sd1497 : 13'sd998;

    // stage 1
    reg signed [31:0] a1, a2, a3, a4;
    reg signed [15:0] z_1;
    // stage 2
    reg signed [15:0] x1_2, y1_2, z_2;
    // stage 3
    reg signed [31:0] b1, b2, b3, b4;
    reg signed [15:0] x1_3;
    // stage 4
    reg signed [15:0] x1_4, y2_4, z2_4;

    wire signed [32:0] x1_sum = a1 - a2;
    wire signed [32:0] y1_sum = a3 + a4;
    wire signed [32:0] y2_sum = b1 - b2;
    wire signed [32:0] z2_sum = b3 + b4;
    wire signed [28:0] px = x1_4 * scale;
    wire signed [28:0] pz = z2_4 * scale;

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

        sx  <= 10'sd48 + (px >>> 16);
        sy  <= 10'sd34 - (pz >>> 16);
        x1o <= x1_4;
        y2o <= y2_4;
        z2o <= z2_4;
    end

endmodule
