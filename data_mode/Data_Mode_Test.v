`timescale 1ns / 1ps


module Data_Mode_Test (
    input clk,
    inout ps2_clk,
    inout ps2_data,
    output [7:0] JC
);

    wire [12:0] pixel_index;
    wire [7:0] x = pixel_index % 96;
    wire [5:0] y = pixel_index / 96;

    //mouse input
    wire left_mouse_btn, middle_mouse_btn, right_mouse_btn, mouse_btn_event, is_part_of_cursor;
    wire [7:0] cursor_color;
    wire [7:0] pointer_x;
    wire [5:0] pointer_y;
    wire [3:0] pointer_z;

    Mouse_Cursor mouse(
    .clk(clk),
    .ps2_clk(ps2_clk),
    .ps2_data(ps2_data),
    .pointer_x(pointer_x),
    .pointer_y(pointer_y),
    .pointer_z(pointer_z),

    .left_mouse_btn(left_mouse_btn),
    .middle_mouse_btn(middle_mouse_btn),
    .right_mouse_btn(right_mouse_btn),
    .btn_event(mouse_btn_event),
    .mouse_event(),

    .screen_x(x), 
    .screen_y(y),
    .is_part_of_cursor(is_part_of_cursor),
    .cursor_color(cursor_color)
    );

    
    //data mode
    wire [7:0] data_mode_color;
    Data_Mode data_mode(
        .clk(clk), .pointer_x(pointer_x), .pointer_y(pointer_y),
        .left_mouse_btn(left_mouse_btn), .right_mouse_btn(right_mouse_btn), .middle_mouse_btn(middle_mouse_btn) , .mouse_btn_event(mouse_btn_event),
        .screen_x(x),.screen_y(y), .color(data_mode_color), 
        .exp_char_addr(), .exp_char_q()
    );

    //display output

    reg [15:0] palette [0:255];
    initial begin
        $readmemh("./palette.mem", palette);
    end

    wire [15:0] oled_data = is_part_of_cursor ?  palette[cursor_color] : palette[data_mode_color];
    

    // OLED, 6.25 MHz clock
    reg [2:0] cdiv = 0;
    reg clk6p25m = 0;  
    always @ (posedge clk) begin
        cdiv <= cdiv + 1;
        if (cdiv == 3'd7) clk6p25m <= ~clk6p25m;
    end

    Oled_Display oled (
        .clk(clk6p25m), .reset(0),
        .frame_begin(), .sending_pixels(), .sample_pixel(),
        .pixel_index(pixel_index), .pixel_data(oled_data),
        .cs(JC[0]), .sdin(JC[1]), .sclk(JC[3]), .d_cn(JC[4]),
        .resn(JC[5]), .vccen(JC[6]), .pmoden(JC[7])
    );    
    assign JC[2] = 1'b0;

endmodule
