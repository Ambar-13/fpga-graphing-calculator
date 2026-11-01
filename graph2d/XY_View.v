`timescale 1ns / 1ps

// XY_View: which part of the graph is on screen (shared with data mode)
// cx, cy = value at the centre, one pixel = 2^pw_shift. Zoom doubles or halves.

module XY_View (
    input clk,
    input reset,
    input reset_view,              // Go back to the start view
    input set_view,                // Jump to set_cx, set_cy, set_shift
    input signed [31:0] set_cx,
    input signed [31:0] set_cy,
    input [4:0] set_shift,
    input zoom_in,
    input zoom_out,
    input [6:0] anchor_col,        // This pixel stays put while zooming
    input [5:0] anchor_row,
    input pan,                     // Move by view_dx, view_dy pixels
    input signed [8:0] view_dx,    // + means look further right
    input signed [8:0] view_dy,    // + means look further up
    output reg signed [31:0] cx = 0,
    output reg signed [31:0] cy = 0,
    output reg [4:0] pw_shift = 13,
    output reg changed = 0
    );

    parameter DEFAULT_SHIFT = 13;      // 1 pixel = 1/8
    parameter MIN_SHIFT = 6;           // Most zoomed in: 1 pixel = 1/1024
    parameter MAX_SHIFT = 20;          // Most zoomed out: 1 pixel = 16
    parameter LIMIT = 536870912;       // Limit for the centre (8192.0)

    // Signed = can be negative; >>> and <<< keep the sign

    // How far the anchor pixel is from the centre, in pixels
    wire signed [31:0] a_col = {25'd0, anchor_col};
    wire signed [31:0] a_row = {26'd0, anchor_row};
    wire signed [31:0] a_dx = a_col - 48;
    wire signed [31:0] a_dy = 32 - a_row;

    // The value under the anchor pixel
    wire signed [31:0] a_x = cx + (a_dx <<< pw_shift);
    wire signed [31:0] a_y = cy + (a_dy <<< pw_shift);

    // Pixel size after zooming
    wire [4:0] new_shift = zoom_in ? pw_shift - 1 : pw_shift + 1;

    // New centre, so the anchor pixel keeps its value
    wire [31:0] keep_whole = ~((32'd1 << new_shift) - 1);
    wire signed [31:0] zoom_cx = (a_x - (a_dx <<< new_shift)) & keep_whole;
    wire signed [31:0] zoom_cy = (a_y - (a_dy <<< new_shift)) & keep_whole;

    // New centre after panning
    wire signed [31:0] dx32 = view_dx;
    wire signed [31:0] dy32 = view_dy;
    wire signed [31:0] pan_cx = cx + (dx32 <<< pw_shift);
    wire signed [31:0] pan_cy = cy + (dy32 <<< pw_shift);

    // The new centre, depending on the request
    wire signed [31:0] new_cx = set_view ? set_cx : (zoom_in || zoom_out) ? zoom_cx : pan_cx;
    wire signed [31:0] new_cy = set_view ? set_cy : (zoom_in || zoom_out) ? zoom_cy : pan_cy;

    // Keep it within +-LIMIT
    wire signed [31:0] new_cx_ok = (new_cx > LIMIT) ? LIMIT : (new_cx < -LIMIT) ? -LIMIT : new_cx;
    wire signed [31:0] new_cy_ok = (new_cy > LIMIT) ? LIMIT : (new_cy < -LIMIT) ? -LIMIT : new_cy;

    // Can we zoom further?
    wire can_zoom_in = zoom_in && (pw_shift > MIN_SHIFT);
    wire can_zoom_out = zoom_out && (pw_shift < MAX_SHIFT);

    always @ (posedge clk) begin
        changed <= 0;

        if (reset || reset_view) begin
            cx <= 0;
            cy <= 0;
            pw_shift <= DEFAULT_SHIFT;
            changed <= 1;
        end
        else if (set_view) begin
            cx <= new_cx_ok;
            cy <= new_cy_ok;
            pw_shift <= (set_shift < MIN_SHIFT) ? MIN_SHIFT :
                        (set_shift > MAX_SHIFT) ? MAX_SHIFT : set_shift;
            changed <= 1;
        end
        else if (can_zoom_in || can_zoom_out) begin
            cx <= new_cx_ok;
            cy <= new_cy_ok;
            pw_shift <= new_shift;
            changed <= 1;
        end
        else if (pan && (view_dx != 0 || view_dy != 0)) begin
            cx <= new_cx_ok;
            cy <= new_cy_ok;
            changed <= 1;
        end
    end

endmodule
