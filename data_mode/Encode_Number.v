`timescale 1ns / 1ps

//encodes number as a denary string , for the expression
// Exppression char is incremented by 1
// NOTE : this module does not append a null character at the end of the expression.
module Encode_Number(
    input clk, 
    input start,
    output done,
    output busy,

    input [31:0] number, 
    output [9:0] expression_char_addr,
    output [7:0] expression_char
    );

    //steps
    //0 : insert digits before .,
    //1 insert .
    //2 : insert digits after .,
    //3 : do nothing

    reg [1:0] step = 3;
    reg [31:0] factor = 32'd10000; //divide by this number in step 0, multiply in step 2

    wire [31:0] mag;
    wire is_negative;
    assign is_negative = number[31]; //number[31] is 1 if the number is negative
    assign mag = is_negative ? -number : number; 

    reg [10:0] char_index;
    assign expression_char_addr == char_index == -1 ? 0 : char_index;
    `include "../parser/characterset.vh"

    reg start_of_expression = 1;
    reg [3:0] digit;
    always @ (posedge clk) begin
        if (start == 1) begin
            step <= 0;
            factor <= 32'd10000;
            busy <= 1;
            done <= 0;
            char_index <= is_negative ? 0 : -1;
            expression_char <= is_negative ? char_minus : char_0; // char_0 should not get added;
            start_of_expression <= 1;
        end
        else if (step == 0) begin
            digit = {{mag / factor} >> 16}[3:0] % 10;
            if (!start_of_expression || digit != 0 || factor == 1) begin //dicard leading 0s
                start_of_expression <= 0;
                expression_char <= char_0 + digit;
                char_index <= char_index + 1;
            end
            if (factor == 1) step = 1;
            else factor <= factor / 10;
        end
        else if (step == 1) begin
            char_index <= char_index + 1;
            expression_char <= char_dot;
            step <= 2;
        end
        else if (step == 2) begin
            digit <= {{mag * factor} >> 16}[3:0] % 10;
            expression_char <= char_0 + digit;
            expression_char <= char_0 + digit;
            char_index <= char_index + 1;
            if (factor == 1000000) begin
                 step <= 3;
                 done <= 1;
                 busy <= 0;
            end
            else factor <= factor / 10;
        end
        else done = 0;
    end
endmodule
