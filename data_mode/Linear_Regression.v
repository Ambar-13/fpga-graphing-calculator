`timescale 1ns / 1ps

module Linear_Regression (
    input clk,
    input start,
    output reg busy,
    output reg done,

    input [5:0] data_points_count,
    input [31:0] data_point_x,
    input [31:0] data_point_y,
    output reg [5:0] current_point,

    output [31:0] gradient,
    output [31:0] intercept
); begin
    //linear least squares formula from https://math.stackexchange.com/questions/3500898/understanding-the-least-squares-regression-formula
    reg [1:0] step;

    //64 bit q32.32 floating points so that there is negligible loss in precision
    reg [63:0] x_total;
    reg [63:0] y_total;
    reg [63:0] x_mean;
    reg [63:0] y_mean;

    reg [63:0] sum_x_minus_mean_y_minus_mean;  //sum((x - x_mean) * (y - y_mean))
    reg [63:0] sum_x_minus_mean_squared; // sum((x - x_mean)^2)
    
    wire [63:0] x;
    wire [63:0] y;
    assign x = {32{(data_point_x[31])}, data_point_x} <<< 32;
    assign y = {32{(data_point_y[31])}, data_point_y} <<< 32;
    initial begin
        step = 3;
        busy = 0;
        done = 0;
    end
    always @ (posedge clk) begin
        if (start == 1) begin
            step <= 0;
            current_point <= 0;
            x_total <= 0;
            y_total <= 0;
            sum_x_minus_mean_y_minus_mean <= 0; 
            sum_x_minus_mean_squared <= 0;
            done = 0;
            busy = 1;
        end
        else if (step == 0) begin
            //sum up x and y and then calculate mean
            x_total <= x_total + x;
            y_total <= y_total + y;
            if (current_point == data_points_count - 1) begin
                current_point = 0;
                step = 1;
                x_mean = x_total / data_points_count;
                y_mean = y_total / data_points_count;
            end
            else current_point = current_point + 1;
        end
        else if (step == 1) begin
            sum_x_minus_mean_y_minus_mean = sum_x_minus_mean_y_minus_mean  + {(x - mean_x) * (x - mean_y) } >>> 16;
            sum_x_minus_mean_squared = sum_x_minus_mean_squared + {(y - mean_x) * (y - mean_x)} >>> 16;
            if (current_point == data_points_count - 1) begin
                current_point = 0;
                step = 2;
            else current_point = current_point + 1;
        end
        else if (step == 2) begin
            gradient = {{sum_x_minus_mean_y_minus_mean / sum_x_minus_mean_y_minus_mean} >>> 16}[31:0];
            intercept = y_mean - gradient * x_mean;
            done = 1;
            busy = 0;
            step = 3;
        end
        else begin
            done = 0; //done asserted for on cycle
        end
    end
end