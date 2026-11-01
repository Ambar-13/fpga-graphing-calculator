`timescale 1ns / 1ps

// Data mode: click points in (left button) and out (right button) on the right screen, and the
// least-squares line through them is drawn as soon as there are two. Up to 32 points.
// The picture goes through the shared drawing unit, redrawn whenever something on it changes.

module Data_Mode (
    input clk,
    input active,
    output busy,                        // fitting or drawing

    input [7:0] pointer_x,              // column on the right screen, over 95 = not on it
    input [5:0] pointer_y,
    input left_mouse_btn,
    input right_mouse_btn,
    input mouse_btn_event,

    // drawing unit
    output reg d_go = 0,
    output reg [2:0] d_cmd = 0,
    output reg signed [11:0] d_x0 = 0,
    output reg signed [11:0] d_y0 = 0,
    output reg signed [11:0] d_x1 = 0,
    output reg signed [11:0] d_y1 = 0,
    output reg [7:0] d_col = 0,
    input d_busy,

    // shared divider (for the fit)
    output div_go,
    output signed [31:0] div_a,
    output signed [31:0] div_b,
    input div_done,
    input signed [31:0] div_q,
    input div_ok,

    output signed [31:0] gradient,
    output signed [31:0] intercept,
    output fit_ok
);

    localparam MAX_POINTS = 32;
    localparam BLUE = 8'h5F, RED = 8'h3F, TEAL = 8'h7F, WHITE = 8'hFF;
    localparam C_CLEAR = 0, C_PIXEL = 1, C_RECT = 4, C_FLIP = 6;

    reg [6:0] px [0:31];
    reg [5:0] py [0:31];
    reg [5:0] n = 0;                    // points in use
    integer i;
    initial for (i = 0; i < 32; i = i + 1) begin px[i] = 0; py[i] = 0; end

    // add a point on a left click; remove one on a right click near it (within 1 pixel)
    reg [4:0] k = 0;                    // point being looked at (one a clock)
    reg deleting = 0;
    reg changed = 0;                    // the points changed: fit again
    wire [6:0] mx = pointer_x[6:0];
    wire on_screen = (pointer_x <= 95);
    wire near = (px[k] + 1 >= mx) && (px[k] <= mx + 1) && (py[k] + 1 >= pointer_y) && (py[k] <= pointer_y + 1);
    wire fit_busy, fit_done;
    wire fit_go = changed && !fit_busy && !deleting;
    always @ (posedge clk) begin
        if (fit_go) changed <= 0;
        if (active && mouse_btn_event && left_mouse_btn && on_screen && n < MAX_POINTS && !deleting) begin
            px[n] <= mx;
            py[n] <= pointer_y;
            n <= n + 1;
            changed <= 1;
        end
        else if (deleting) begin                    // move the later points down by one
            if (k + 1 >= n) begin
                n <= n - 1;
                deleting <= 0;
                k <= 0;
                changed <= 1;
            end
            else begin
                px[k] <= px[k + 1];
                py[k] <= py[k + 1];
                k <= k + 1;
            end
        end
        else if (active && right_mouse_btn && on_screen && k < n && near)
            deleting <= 1;                          // point k goes
        else
            k <= (k + 1 >= n) ? 5'd0 : k + 1;
    end

    wire [4:0] f_idx;
    Linear_Regression fit (.clk(clk), .start(fit_go), .busy(fit_busy), .done(fit_done),
        .count(n), .idx(f_idx), .px(px[f_idx]), .py(py[f_idx]),
        .div_go(div_go), .div_a(div_a), .div_b(div_b), .div_done(div_done), .div_q(div_q), .div_ok(div_ok),
        .gradient(gradient), .intercept(intercept), .ok(fit_ok));

    // the line: one pixel a column at gradient * x + intercept, rounded (a running sum, x = 0 to 95)
    reg [6:0] lc = 0;
    reg signed [39:0] ly = 0;
    wire signed [23:0] lrow = ly[39:16];

    // drawing
    // a new picture when the points, the fit or the buttons change, or on coming back to this mode
    localparam R_IDLE = 0, R_CLEAR = 1, R_LINE = 2, R_POINT = 3, R_FLIP = 4;
    reg [2:0] rs = R_IDLE;
    reg [2:0] part = 0;                 // which pixel of the cross
    reg [5:0] dj = 0;                   // point being drawn
    reg dirty = 1;
    reg active_d = 0, r_d = 0, full_d = 0;
    reg [5:0] n_d = 0;
    wire full_left = left_mouse_btn && n >= MAX_POINTS;
    assign busy = fit_busy || rs != R_IDLE;

    wire [6:0] cx = px[dj[4:0]];
    wire [5:0] cy = py[dj[4:0]];
    wire send = !d_busy && !d_go;

    always @ (posedge clk) begin
        d_go <= 0;
        active_d <= active;
        r_d <= right_mouse_btn;
        full_d <= full_left;
        n_d <= n;
        if ((active && !active_d) || fit_done || n != n_d || right_mouse_btn != r_d || full_left != full_d)
            dirty <= 1;

        case (rs)
            R_IDLE: if (active && dirty && !fit_busy && !deleting && !changed) begin
                dirty <= 0;
                rs <= R_CLEAR;
            end
            R_CLEAR: if (send) begin
                d_go <= 1; d_cmd <= C_CLEAR; d_col <= WHITE;
                lc <= 0;
                ly <= intercept + 40'sh8000;
                dj <= 0; part <= 0;
                rs <= (fit_ok && n >= 2) ? R_LINE : R_POINT;
            end
            R_LINE: if (lrow < 0 || lrow > 63 || send) begin
                if (lrow >= 0 && lrow <= 63) begin
                    d_go <= 1; d_cmd <= C_PIXEL; d_col <= TEAL;
                    d_x0 <= lc; d_y0 <= lrow[5:0];
                end
                lc <= lc + 1;
                ly <= ly + gradient;
                if (lc == 95) rs <= R_POINT;
            end
            // each point: a cross of five pixels, or a red dash while the right button is held
            R_POINT: if (dj >= n) rs <= R_FLIP;
            else if (send) begin
                d_go <= 1;
                d_col <= full_left ? RED : BLUE;
                d_cmd <= C_PIXEL;
                case (part)
                    0: begin d_x0 <= cx;     d_y0 <= cy;     end
                    1: begin d_x0 <= cx - 1; d_y0 <= cy - 1; end
                    2: begin d_x0 <= cx + 1; d_y0 <= cy - 1; end
                    3: begin d_x0 <= cx - 1; d_y0 <= cy + 1; end
                    default: begin d_x0 <= cx + 1; d_y0 <= cy + 1; end
                endcase
                if (right_mouse_btn) begin
                    d_cmd <= C_RECT; d_col <= RED;
                    d_x0 <= cx - 1; d_y0 <= cy; d_x1 <= cx + 1; d_y1 <= cy;
                end
                if (right_mouse_btn || part == 4) begin
                    part <= 0;
                    dj <= dj + 1;
                end
                else part <= part + 1;
            end
            R_FLIP: if (send) begin
                d_go <= 1; d_cmd <= C_FLIP;
                rs <= R_IDLE;
            end
        endcase
    end

endmodule
