`timescale 1ns / 1ps


module Mouse_Test (
    input clk,
    inout ps2_clk,
    inout ps2_data,
    output [15:0] led,
    output [7:0] JC
);
    wire [12:0] pixel_index;
    wire [7:0] x = pixel_index % 96;
    wire [5:0] y = pixel_index / 96;


    reg [15:0] palette [0:255];
    initial begin
        $readmemh("./palette.mem", palette);
    end

    wire left_mouse_btn, middle_mouse_btn, right_mouse_btn, btn_event, is_part_of_cursor;
    wire [7:0] cursor_color;
    wire [7:0] background_color = left_mouse_btn ? 8'h34 : (right_mouse_btn ? 8'h57 : 8'hff);
    wire [15:0] oled_data = is_part_of_cursor ?  palette[cursor_color] : palette[background_color];
    
    // OLED, 6.25 MHz clock
    reg [2:0] cdiv = 0;
    reg clk6p25m = 0;  
    always @ (posedge clk) begin
        cdiv <= cdiv + 1;
        if (cdiv == 3'd7) clk6p25m <= ~clk6p25m;
    end


    Mouse_Cursor mouse(
    .clk(clk),
    .ps2_clk(ps2_clk),
    .ps2_data(ps2_data),
    .pointer_x(led[15:9]),
    .pointer_y(),
    .pointer_z(),

    .left_mouse_btn(left_mouse_btn),
    .middle_mouse_btn(middle_mouse_btn),
    .right_mouse_btn(right_mouse_btn),
    .btn_event(btn_event),
    .mouse_event(),

    .screen_x(x), 
    .screen_y(y),
    .is_part_of_cursor(is_part_of_cursor),
    .cursor_color(cursor_color)
    );

    Oled_Display oled (
        .clk(clk6p25m), .reset(0),
        .frame_begin(), .sending_pixels(), .sample_pixel(),
        .pixel_index(pixel_index), .pixel_data(oled_data),
        .cs(JC[0]), .sdin(JC[1]), .sclk(JC[3]), .d_cn(JC[4]),
        .resn(JC[5]), .vccen(JC[6]), .pmoden(JC[7])
    );    
    assign JC[2] = 1'b0;


    reg [7:0] click_count = 0; 
    assign led[7:0] = click_count;
    always @ (posedge clk)begin
        if (btn_event && right_mouse_btn) click_count = click_count + 1; 
        if (btn_event && left_mouse_btn) click_count = click_count - 1;
        if (btn_event && middle_mouse_btn) click_count = click_count << 1; 
    end
endmodule
