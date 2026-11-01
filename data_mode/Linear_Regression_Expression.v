`timescale 1ns / 1ps


module Linear_Regression_Expression(
    input clk, 
    input start,
    output done,
    output busy,

    input [5:0] data_points_count,
    input [31:0] data_point_x,
    input [31:0] data_point_y,
    output reg [5:0] current_point,


    output reg [9:0] expression_char_addr,
    output [7:0] expression_char
    );
  `include "../parser/characterset.vh"


    
    wire [31:0] gradient;
    wire [31:0] intercept;
    wire regression_completed;
    Linear_Regression regression(.clk(clk), .start(start), .busy(), .done(regression_completed) ,
     .data_points_count(data_points_count), .data_point_x(data_point_x), .data_point_y(data_point_y), .current_point(current_point)
     .gradient(gradient), .intercept(intercept)
     );

    reg [31:0] number_being_encoded = 0;
    reg start_encoding = 0;
    wire encoding_completed;
    wire encoded_char;
    wire encoded_char_addr;
    Encode_Number encode(.clk(clk), .start(start_exp_write), .done(encoding_completed), .busy(), .number(number_being_encoded), 
    .expression_char(encoded_char), .expression_char_addr(encoded_char_addr));

    //steps :
    // 0 : encode gradient as denary string
    // 1 : add x
    // 2 : add +
    //3 : add intercept
    //4 : nothing

    reg [2:0] step = 4;
    reg [9:0] expression_addr_at_num_start = 0;

    always @ (posedge clk) begin
        if (start == 1) begin
            busy <= 1;
            done <= 0;
            step = 4;
            expression_char_addr <= 0;
        end
        else if (regression_completed == 1) begin
            step <= 0;
            start_encoding <= 1;
            number <= gradient;
            expression_addr_at_num_start <= 0;
        end
        else if (step == 0 || step == 3) begin
            if (encoding_completed) begin
                step <= step + 1;
                if (step == 3) done <= 1;
            end
            else begin
                expression_char_addr  <= expression_addr_at_num_start + encoded_char_addr;
            end
        end
        else if (step == 1)  begin
            step <= 2;
            expression_char_addr <= expression_char_addr  + 1;
            expression_char <= char_x;
        end
        else if (step == 2)  begin
            step <= 3;
            expression_char_addr <= expression_char_addr  + 1;
            expression_char <= char_plus;
            start_encoding <= 1;
            number <= gradient;
            expression_addr_at_num_start <= expression_char_addr + 2;
        end
        //for step 3 see above
        else begin
            done <= 0; //done was 1 for 1 clk cycle;
            busy <= 0;
            expression_char_addr = expression_char_addr + 1;
            e            
        end
    end
endmodule