`timescale 1ns / 1ps

// The PS/2 mouse on the graph screen: x is 0-95, y is 0-63. off keeps the driver quiet while the
// keyboard is in the USB port. Letting go of off sets the mouse up again.
// Clicks are debounced; btn_event is high for one clock when any button is pressed or let go.
// It also says whether a screen pixel is part of the cursor, and its colour. Runs at 100 MHz.

module Mouse_Cursor (
    input clk,
    input off,
    inout ps2_clk,
    inout ps2_data,
    output [7:0] pointer_x,
    output [5:0] pointer_y,
    output [3:0] pointer_z,

    output reg left_mouse_btn = 0,
    output reg middle_mouse_btn = 0,
    output reg right_mouse_btn = 0,
    output reg btn_event = 0,
    output mouse_event,

    input [7:0] screen_x,
    input [5:0] screen_y,
    output reg [7:0] is_part_of_cursor = 0,
    output reg [7:0] cursor_color = 0
);

    localparam SLOW = 2;                    // the pointer moves 2^2 times slower than the mouse
    localparam DEBOUNCE = 400000;           // 4 ms

    wire [11:0] read_x, read_y;
    wire raw_left, raw_middle, raw_right;

    // tell the mouse driver the limits once at the start
    reg [11:0] setting = 0;
    reg setmax_x = 0, setmax_y = 0;
    reg [1:0] init = 0;
    always @ (posedge clk) begin
        if (off) init <= 0;
        else if (init == 0) begin
            setmax_x <= 1;
            setting <= 12'd95 << SLOW;
            init <= 1;
        end
        else if (init == 1) begin
            setmax_x <= 0;
            setmax_y <= 1;
            setting <= 12'd63 << SLOW;
            init <= 2;
        end
        else begin
            setmax_x <= 0;
            setmax_y <= 0;
        end
    end

    MouseCtl mouse (
        .clk(clk), .rst(off), .xpos(read_x), .ypos(read_y), .zpos(pointer_z),
        .left(raw_left), .middle(raw_middle), .right(raw_right), .new_event(mouse_event),
        .value(setting), .setx(1'b0), .sety(1'b0), .setmax_x(setmax_x), .setmax_y(setmax_y),
        .ps2_clk(ps2_clk), .ps2_data(ps2_data)
    );

    assign pointer_x = read_x >> SLOW;
    assign pointer_y = read_y >> SLOW;

    // debounce: after a change, a button is not looked at again for 4 ms
    reg [20:0] wait_l = 0, wait_m = 0, wait_r = 0;
    always @ (posedge clk) begin
        btn_event <= 0;
        if (wait_r == 0 && raw_right && !right_mouse_btn) begin
            right_mouse_btn <= 1; btn_event <= 1; wait_r <= DEBOUNCE;
        end
        else if (wait_m == 0 && raw_middle && !middle_mouse_btn) begin
            middle_mouse_btn <= 1; btn_event <= 1; wait_m <= DEBOUNCE;
        end
        else if (wait_l == 0 && raw_left && !left_mouse_btn) begin
            left_mouse_btn <= 1; btn_event <= 1; wait_l <= DEBOUNCE;
        end
        else if (wait_r == 0 && !raw_right && right_mouse_btn) begin
            right_mouse_btn <= 0; btn_event <= 1;
        end
        else if (wait_m == 0 && !raw_middle && middle_mouse_btn) begin
            middle_mouse_btn <= 0; btn_event <= 1;
        end
        else if (wait_l == 0 && !raw_left && left_mouse_btn) begin
            left_mouse_btn <= 0; btn_event <= 1;
        end
        else begin
            if (wait_l != 0) wait_l <= wait_l - 1;
            if (wait_m != 0) wait_m <= wait_m - 1;
            if (wait_r != 0) wait_r <= wait_r - 1;
        end
    end

    // the cursor: 4 x 5 pixels, 0 = see-through, 1 = outline, 2 = inside
    localparam _ = 2'd0, O = 2'd1, I = 2'd2;
    wire [7:0] shape [0:4];
    assign shape[0] = {_, _, O, O};
    assign shape[1] = {_, O, I, O};
    assign shape[2] = {O, I, I, O};
    assign shape[3] = {O, I, I, O};
    assign shape[4] = {_, _, I, O};

    wire [7:0] cx = screen_x - pointer_x;
    wire [7:0] cy = {2'b00, screen_y} - {2'b00, pointer_y};
    wire [1:0] part = {shape[cy[2:0]][cx[1:0] * 2], shape[cy[2:0]][cx[1:0] * 2 + 1]};
    wire pressed = right_mouse_btn | middle_mouse_btn | left_mouse_btn;
    always @ (*) begin
        is_part_of_cursor = (cx < 4 && cy < 5 && part != _);
        // black outline and white inside (the other way round while a button is held)
        cursor_color = (pressed == (part == I)) ? 8'h00 : 8'hFF;
    end

endmodule
