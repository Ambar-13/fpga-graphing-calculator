`timescale 1ns / 1ps


//This module assumes x coordinates are in the range 0-191
module Mouse_Cursor (

    input clk,
    inout ps2_clk,
    inout ps2_data,
    output [7:0] pointer_x,
    output [5:0] pointer_y,
    output [3:0] pointer_z,

    //mouse button inputs
    output left_mouse_btn,
    output middle_mouse_btn,
    output right_mouse_btn,
    output mouse_event,

    //drawing the cursor
    input [7:0] screen_x, 
    input [5:0] screen_y,
    output reg [7:0] is_part_of_cursor,
    output reg [7:0] cursor_color
);
    wire [11:0] read_x;
    wire [11:0] read_y;
    reg [11:0] setting = 0;
    reg setmax_x = 0;
    reg setmax_y = 0;
    reg [1:0] init_state = 0;
    localparam latency = 2; //2^2 times slower mouse motion
    //initialize mouse coordinate limits
    always @ (posedge clk) begin
        if (init_state == 0) begin
            setmax_x <= 1;
            setting <= 11'd191 << latency;
            init_state <= 1;
        end
        else if (init_state == 1) begin
            setmax_x <= 0;
            setmax_y <= 1;
            setting <= 11'd63 << latency;
            init_state <= 2 ;
        end
        else setmax_x <= 0;
    end



    MouseCtl mouse (
        .clk(clk), .rst(0), .xpos(read_x), .ypos(read_y),.zpos(pointer_z),
        .left(left_mouse_btn),  .right(right_mouse_btn), .middle(middle_mouse_btn), .new_event(mouse_event),
        .value(setting), .setx(0),.sety(0), .setmax_x(setmax_x), .setmax_y(setmax_y), 
        .ps2_clk(ps2_clk),.ps2_data(ps2_data)
    );


    assign pointer_x = {read_x >> latency}; //slow down by a factor of 4
    assign pointer_y = {read_y >> latency}; //slow down by a factor of 4

//display cursor
    
localparam _ = 2'd0;
localparam j = 2'd1;
localparam K = 2'd2;

wire [7:0] cursor_bitmap [4:0];
assign cursor_bitmap[00] = {_,_,j,j};
assign cursor_bitmap[01] = {_,j,K,j};
assign cursor_bitmap[02] = {j,K,K,j};
assign cursor_bitmap[03] = {j,K,K,j};
assign cursor_bitmap[04] = {_,_,K,j};

wire [7:0] relative_screen_x = screen_x - pointer_x;
wire [7:0] relative_screen_y = screen_y - pointer_y;
reg [1:0] color_id;
always @ * begin
    if (4 <= relative_screen_x  || relative_screen_x < 0 ||
     5 <= relative_screen_y  || relative_screen_y < 0) is_part_of_cursor = 0;
    else begin
        color_id = {cursor_bitmap[relative_screen_y][relative_screen_x * 2],
                cursor_bitmap[relative_screen_y][relative_screen_x * 2 + 1]};
        if (color_id == _) is_part_of_cursor = 0;
        else is_part_of_cursor = 1; 
        
        if(color_id == K) cursor_color = 8'hfc;
        else if(color_id == j) cursor_color = 8'h02;
        else cursor_color = 8'hxx;
    end

end


endmodule