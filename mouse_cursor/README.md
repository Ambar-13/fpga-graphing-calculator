# Mouse_cursor 

Provides an interface for handling mouse events, and renders a cursor

## Try the Mouse_Cursor test in Vivado

1. Open a copy of `FDP2026.xpr`
2. Add this whole directory in add sources
3. Use the `Basys3_Master.xdc`in this directory as the constraints file.
4. Generate Bitstream.

## Interface
module Mouse_Cursor (

    input clk,
    inout ps2_clk,
    inout ps2_data,
    output [7:0] pointer_x,
    output [5:0] pointer_y,
    output [3:0] pointer_z,

    //mouse button inputs
    output reg left_mouse_btn,
    output reg middle_mouse_btn,
    output reg right_mouse_btn,
    output reg btn_event,
    output mouse_event,

    //drawing the cursor
    input [7:0] screen_x, 
    input [5:0] screen_y,
    output reg [7:0] is_part_of_cursor,
    output reg [7:0] cursor_color
);

clk - 100MHz clock
ps2_clk and ps2_data  - defined in constrains file
pointer_x - the pointer x coordinate, a value between 0 and 195 inclusive.
pointer_y - the pointer y coordinate, a value between 0 and 63 inclusive.
pointer_z - the scroll wheel position. 

*_mouse_btn : 1 if the button is pressed, 0 otherwise. debounced.
btn_event : 1 for one clock cycle after ane btn state changes. 0 Otherwise.
mouse_event : raw mouse_event output from Mouse ctl

is_part_of_cursor : 1 if the pixel at (screen_x , screen_y) is  part of the cursor, else 0. 
cursor_color : color of the cursor as a palette index.

