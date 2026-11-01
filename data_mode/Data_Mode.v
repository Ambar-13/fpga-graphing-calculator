`timescale 1ns / 1ps

// Data mode: click points in (left button) and out (right button) on the right screen, and the
// least-squares line through them is drawn as soon as there are two. Up to 32 points.
// The screen is drawn one pixel at a time: color is the colour of pixel (screen_x, screen_y).

module Data_Mode (
    input clk,
    input active,

    input [7:0] pointer_x,              // column on the right screen, over 95 = not on it
    input [5:0] pointer_y,
    input left_mouse_btn,
    input right_mouse_btn,
    input mouse_btn_event,

    input [6:0] screen_x,
    input [5:0] screen_y,
    output reg [7:0] color = 8'hFF,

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
    wire fit_busy;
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

    // the fit
    wire [4:0] f_idx;
    wire fit_done;
    Linear_Regression fit (.clk(clk), .start(fit_go), .busy(fit_busy), .done(fit_done),
        .count(n), .idx(f_idx), .px({9'd0, px[f_idx], 16'd0}), .py({10'd0, py[f_idx], 16'd0}),
        .div_go(div_go), .div_a(div_a), .div_b(div_b), .div_done(div_done), .div_q(div_q), .div_ok(div_ok),
        .gradient(gradient), .intercept(intercept), .ok(fit_ok));

    // row of the line at this column, rounded
    wire signed [39:0] ly = gradient * $signed({1'b0, screen_x}) + intercept + 40'sh8000;
    wire on_line = fit_ok && n >= 2 && (ly[39:16] == {18'd0, screen_y});

    // each point is a small cross; while the right button is held they show as a red dash
    reg hit, dash;
    always @ (*) begin
        hit = 0;
        dash = 0;
        for (i = 0; i < 32; i = i + 1)
            if (i < n && px[i] + 1 >= screen_x && px[i] <= screen_x + 1 && py[i] + 1 >= screen_y && py[i] <= screen_y + 1) begin
                if ((px[i] == screen_x) == (py[i] == screen_y)) hit = 1;
                if (py[i] == screen_y) dash = 1;
            end
        if (right_mouse_btn && dash) color = RED;
        else if (!right_mouse_btn && hit) color = (left_mouse_btn && n >= MAX_POINTS) ? RED : BLUE;
        else if (on_line) color = TEAL;
        else color = WHITE;
    end

endmodule
