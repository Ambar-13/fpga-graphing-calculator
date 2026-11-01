`timescale 1ns / 1ps


//start_exp_write will be active while transferring the calculated expression
// While transferring the calculated expression, at each clock cycle, exp_char_addr will increment by 1, and exp_char_q will give the matching character
// The module expects that theese three signals will be read by the 2d graphing mode.
module Data_Mode (
    input clk,

    input [7:0] pointer_x,
    input [5:0] pointer_y,

    input left_mouse_btn,
    input right_mouse_btn,
    input middle_mouse_btn,
    input mouse_btn_event,

    input [7:0] screen_x,
    input [5:0] screen_y,
    output reg [7:0] color,

    output [9:0]  exp_char_addr,
    output reg [7:0] exp_char_q,
    output start_exp_write
);

    localparam MAX_POINTS = 32;
    localparam RED_COLOR = 16'd102;
    localparam BLUE_COLOR =  16'd21;
    localparam MAX_X =  95;
    localparam MAX_Y =  63;

    reg [31:0] data_points_x [31:0];
    reg [31:0] data_points_y [31:0];
    reg [5:0] next_empty_point = 0;

    reg [31:0] mapped_points_x[31:0];
    reg [31:0] mapped_points_y[31:0];
    reg point_on_screen [31:0];
    integer i;

    reg signed [31:0] offset = 0;
    reg signed [31:0] zoom = 31'h10000;
    //map the points to the display coordinate space and  calculate if they shoud be displayed
        always @ (*) begin
            for ( i = 0; i < 32; i = i + 1) begin
                mapped_points_x[i] = {data_points_x[i] >> 16};
                mapped_points_y[i] = {data_points_y[i] >> 16};
                point_on_screen[i] = i < next_empty_point && 0 <= mapped_points_x[i] && mapped_points_x[i] <= MAX_X &&
                                    0 <= mapped_points_y[i] && mapped_points_y[i] <= MAX_Y;
            end
        end

    reg delete_previous_point = 0;
    reg [5:0] current_point = 0;

    //add / remove points
    always @ (posedge clk) begin
        //add points
        if (mouse_btn_event && left_mouse_btn && next_empty_point < MAX_POINTS && pointer_x <= MAX_X && pointer_y <= MAX_Y) begin
            data_points_x[next_empty_point] = {8'h0, pointer_x} << 16;
            data_points_y[next_empty_point] = {10'h0, pointer_y} << 16;
            next_empty_point = next_empty_point + 1;
        end

        //remove points
        if (current_point == next_empty_point) begin
            if (delete_previous_point) next_empty_point = next_empty_point - 1;
            current_point = -1;//will become 0 at next clock cycle;
            delete_previous_point = 0; 
        end
        else if (delete_previous_point) begin
            data_points_x[current_point - 1] = data_points_x[current_point];
            data_points_y[current_point - 1] = data_points_y[current_point];
        end
        else if (right_mouse_btn && point_on_screen[current_point]
         && mapped_points_x[current_point] - 1 <= pointer_x
         && pointer_x <= mapped_points_x[current_point] + 1
         && mapped_points_y[current_point] - 1 <= pointer_y  
         && pointer_y <= mapped_points_y[current_point] + 1 ) begin
            //the mouse is within 1px  of the point and the right mouse btn is pressed
            delete_previous_point = 1;
        end
        current_point = current_point + 1; 
    end

    //handle graphics
    always @ (*) begin
        color = 8'hff;
        for ( i = 0; i < 32; i = i + 1) begin
            if (point_on_screen[i] && (mapped_points_x[i] - screen_x + 1) < 3 &&
            (mapped_points_y[i] - screen_y + 1) < 3 ) begin
                if (!right_mouse_btn && (screen_x == mapped_points_x[i] && screen_y == mapped_points_y[i] || screen_x != mapped_points_x[i] && screen_y != mapped_points_y[i])) begin
                    color = (left_mouse_btn && next_empty_point >= MAX_POINTS ) ? RED_COLOR : BLUE_COLOR; //if right btn not pressed , red x if lefty button pressed and no more empty slots for points, else blue x
                end
                else if (right_mouse_btn && screen_y == mapped_points_y[i]) color = RED_COLOR;//red - if right button pressed
            end

        end
    end


    //regession


endmodule
