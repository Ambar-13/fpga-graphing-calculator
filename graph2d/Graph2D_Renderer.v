`timescale 1ns / 1ps

// Draws one full picture, back to front:
// clear, shading, grid, axes, labels, curves, derivative, tangent, markers, text
// It works on every third clock: the value -> pixel converter takes two clocks, and those
// happen in between, so it keeps up with the 50 MHz clock.

module Graph2D_Renderer (
    input clk,
    input start,
    // settings (Graph2D_Mode keeps these steady while busy)
    input signed [31:0] cx,
    input signed [31:0] cy,
    input [4:0] pw_shift,
    input [2:0] slot_used,
    input trace_on,
    input tangent_on,
    input [6:0] trace_col,
    input [1:0] trace_slot,
    input [1:0] int_count,           // 0 none, 1 first limit, 2 both
    input [1:0] int_slot,
    input signed [31:0] int_a,
    input signed [31:0] int_b,
    // results from the analyser
    input trace_valid,
    input signed [31:0] trace_x,
    input signed [31:0] trace_y,
    input slope_valid,
    input signed [31:0] slope,
    input area_valid,
    input signed [31:0] area,
    input [4:0] mk_count,
    output [4:0] mk_rd,
    input [67:0] mk_data,
    output [6:0] smp_raddr,
    input [131:0] smp_rdata,
    // drawing unit
    output draw_start,
    output [2:0] draw_cmd,
    output signed [11:0] draw_x0,
    output signed [11:0] draw_y0,
    output signed [11:0] draw_x1,
    output signed [11:0] draw_y1,
    output [7:0] draw_colour,
    output [7:0] draw_char,
    input draw_busy,
    output busy,
    output done
);

    // colours: {hue, shade} numbers of the shared palette (calc/model/make_mem.py)
    localparam WHITE  = 8'hFF;
    localparam GRID   = 8'h0E;       // light grey
    localparam BLACK  = 8'h00;
    localparam LABEL  = 8'h06;       // dark grey
    localparam RED    = 8'h3F;       // f1
    localparam BLUE   = 8'h5F;       // f2
    localparam TEAL   = 8'h7F;       // f3
    localparam PURPLE = 8'h6F;       // derivative, minima
    localparam ORANGE = 8'h2F;       // tangent, maxima
    localparam SHADE  = 8'hAF;       // integral area

    // drawing unit commands
    localparam CMD_CLEAR = 3'd0, CMD_PIXEL = 3'd1, CMD_LINE = 3'd2, CMD_RECT = 3'd4, CMD_FLIP = 3'd6;

    localparam MIN_TICK_PX = 20;     // min pixels between ticks

    // states
    localparam IDLE             = 6'd0;
    localparam AXES             = 6'd1;    // where are the axes?
    localparam CLEAR            = 6'd2;
    localparam SHADE_LINE       = 6'd3;    // first integral limit (a line)
    localparam SHADE_READ       = 6'd4;    // integral shading, one column at a time
    localparam SHADE_WAIT       = 6'd5;
    localparam SHADE_DRAW       = 6'd6;
    localparam SHADE_NEXT       = 6'd7;
    localparam STEP             = 6'd8;    // pick the tick step
    localparam XFLOOR_START     = 6'd9;    // first x tick
    localparam XFLOOR_WAIT      = 6'd10;
    localparam XGRID            = 6'd11;   // vertical grid lines
    localparam YFLOOR_START     = 6'd12;   // first y tick
    localparam YFLOOR_WAIT      = 6'd13;
    localparam YGRID            = 6'd14;   // horizontal grid lines
    localparam AXIS_Y           = 6'd15;
    localparam AXIS_X           = 6'd16;
    localparam XTICK            = 6'd17;   // tick mark on the x axis
    localparam XLABEL_START     = 6'd18;   // its number
    localparam XLABEL_WAIT      = 6'd19;
    localparam XNEXT            = 6'd20;
    localparam YTICK            = 6'd21;   // tick mark on the y axis
    localparam YLABEL_START     = 6'd22;
    localparam YLABEL_WAIT      = 6'd23;
    localparam YNEXT            = 6'd24;
    localparam CURVE_PICK       = 6'd25;   // next curve (f1, f2, f3, derivative)
    localparam CURVE_READ       = 6'd26;   // one column at a time
    localparam CURVE_WAIT       = 6'd27;
    localparam CURVE_DRAW       = 6'd28;
    localparam CURVE_NEXT       = 6'd29;
    localparam TAN_LEFT         = 6'd30;   // tangent: left end
    localparam TAN_RIGHT        = 6'd31;   // tangent: right end, draw it
    localparam MARK_DOT         = 6'd32;   // one marker
    localparam MARK_LABEL_START = 6'd33;   // "x,y" for a crossing
    localparam MARK_LABEL_WAIT  = 6'd34;
    localparam MARK_NEXT        = 6'd35;
    localparam TRACE_H          = 6'd36;   // trace cross
    localparam TRACE_V          = 6'd37;
    localparam TRACE_BOX        = 6'd38;   // white box for x=, y=, m=
    localparam TX_START         = 6'd39;
    localparam TX_WAIT          = 6'd40;
    localparam TY_START         = 6'd41;
    localparam TY_WAIT          = 6'd42;
    localparam TM_START         = 6'd43;
    localparam TM_WAIT          = 6'd44;
    localparam AREA_BOX         = 6'd45;   // white box for A=
    localparam AREA_START       = 6'd46;
    localparam AREA_WAIT        = 6'd47;
    localparam LAST_WAIT        = 6'd48;   // wait for the last command
    localparam FLIP             = 6'd49;   // show the new picture
    localparam FINISH           = 6'd50;

    reg [5:0] state = IDLE;
    reg [5:0] next_state;

    reg [1:0] ph = 0;
    wire ce = (ph == 2);                // high on the clocks this machine works on
    reg start_q = 0;                    // a start that came on a clock in between
    always @ (posedge clk) begin
        ph <= ce ? 2'd0 : ph + 1;
        start_q <= ce ? 1'b0 : (start_q | start);
    end
    wire go = start || start_q;

    assign busy = (state != IDLE);
    assign done = (state == FINISH) && ce;

    // loop counters and saved values
    reg signed [11:0] ax_col = 0, ax_row = 0;     // where the axes are (may be off screen)
    reg [6:0] cc = 0;                             // column
    reg signed [31:0] sh_x = 0;                   // x of that column (for shading)
    reg [4:0] step_idx = 0;                       // which tick step
    reg signed [31:0] step = 0;                   // tick step
    reg signed [31:0] xt0 = 0, yt0 = 0;           // first tick in x and in y
    reg signed [31:0] t = 0;                      // tick being drawn
    reg signed [11:0] label_min = 0;              // x labels must start after this
    reg [2:0] cv_slot = 0;                        // 0..2 = f1..f3, 3 = derivative
    reg prev_ok = 0;                              // curve existed in the last column
    reg signed [11:0] prev_row = 0;               // and its row
    reg signed [11:0] tan_ra = 0;                 // tangent row at the left edge
    reg [4:0] mi = 0;                             // marker number
    reg signed [11:0] mcol = 0, mrow = 0;         // marker position

    assign smp_raddr = cc;
    assign mk_rd = mi;

    // the visible range (the view does not change while drawing, so these are kept in registers)
    reg signed [31:0] pixel = 0, x_min = 0, x_max = 0, y_min = 0, y_max = 0, min_step = 0;
    always @ (posedge clk) begin
        pixel <= 32'd1 << pw_shift;
        x_min <= cx - (48 <<< pw_shift);
        x_max <= cx + (47 <<< pw_shift);
        y_min <= cy - (31 <<< pw_shift);
        y_max <= cy + (32 <<< pw_shift);
        min_step <= MIN_TICK_PX << pw_shift;
    end

    // one sample from the memory
    wire [2:0] sel = (state == SHADE_DRAW) ? {1'b0, int_slot} : cv_slot;
    wire [32:0] sample = (sel == 0) ? smp_rdata[32:0] : (sel == 1) ? smp_rdata[65:33] :
                         (sel == 2) ? smp_rdata[98:66] : smp_rdata[131:99];
    wire sample_ok = sample[32];
    wire signed [31:0] sample_v = sample[31:0];

    // tangent: y = trace_y + slope * (x - trace_x), worked out early for both edges
    reg signed [32:0] tan_dl = 0, tan_dr = 0;
    reg signed [64:0] tan_ml = 0, tan_mr = 0;
    always @ (posedge clk) begin
        tan_dl <= x_min - trace_x;
        tan_dr <= x_max - trace_x;
        tan_ml <= slope * tan_dl;
        tan_mr <= slope * tan_dr;
    end
    wire signed [64:0] tan_mult = (state == TAN_LEFT) ? tan_ml : tan_mr;
    wire signed [64:0] tan_rise = tan_mult >>> 16;
    wire signed [31:0] tan_y = trace_y + tan_rise[31:0];
    wire tan_far_up = (tan_rise > 1073741824);         // far above the screen
    wire tan_far_down = (tan_rise < -1073741824);      // far below

    // one shared value -> pixel converter, in two steps (each state picks what goes in):
    // first the distance from the centre of the view, then shifted and clamped to a pixel
    reg signed [31:0] cv_x, cv_y;
    always @ (*) begin
        cv_x = t;
        cv_y = t;
        case (state)
            AXES:       begin cv_x = 0;               cv_y = 0; end
            SHADE_LINE: begin cv_x = int_a;           cv_y = 0; end
            SHADE_DRAW,
            CURVE_DRAW: begin cv_x = 0;               cv_y = sample_v; end
            MARK_DOT:   begin cv_x = mk_data[63:32];  cv_y = mk_data[31:0]; end
            TRACE_H,
            TRACE_V:    begin cv_x = 0;               cv_y = trace_y; end
            TAN_LEFT,
            TAN_RIGHT:  begin cv_x = 0;               cv_y = tan_y; end
        endcase
    end
    reg signed [32:0] dx = 0, dy = 0;
    wire signed [32:0] col_c = (dx >>> pw_shift) + 48;
    wire signed [32:0] row_c = 32 - (dy >>> pw_shift);
    reg signed [11:0] col_w = 0, row_w = 0;
    always @ (posedge clk) begin
        dx <= cv_x - cx;
        dy <= cv_y - cy;
        col_w <= (col_c > 2047) ? 2047 : (col_c < -2048) ? -2048 : col_c[11:0];
        row_w <= (row_c > 2047) ? 2047 : (row_c < -2048) ? -2048 : row_c[11:0];
    end

    // things worked out from the converter
    wire col_on = (col_w >= 0) && (col_w <= 95);
    wire row_on = (row_w >= 0) && (row_w <= 63);
    wire ax_col_on = (ax_col >= 0) && (ax_col <= 95);
    wire ax_row_on = (ax_row >= 0) && (ax_row <= 63);

    // x labels go just under the x axis, but stay on the screen
    wire signed [11:0] xl_row = (ax_row < -1) ? 1 :
                                (ax_row > 54) ? ((ax_row <= 63) ? ax_row - 8 : 56) :
                                ax_row + 2;
    // y labels go right of the y axis, or left of it near the right edge
    wire signed [11:0] yl_x = (ax_col > 70) ? ((ax_col > 95) ? 95 : ax_col - 2) :
                                              ((ax_col < -2) ? 1 : ax_col + 2);

    // is there a tick here that needs a mark and a label?
    wire xtick_here = (t != 0) && col_on;
    wire ytick_here = (t != 0) && (row_w >= 3) && (row_w <= 59);

    // tick step: 0.01, 0.02, 0.05, 0.1, ... 5000 (Q16.16)
    reg [31:0] step_value;
    always @ (*) begin
        case (step_idx)
            0:  step_value = 655;          // 0.01
            1:  step_value = 1311;         // 0.02
            2:  step_value = 3277;         // 0.05
            3:  step_value = 6554;         // 0.1
            4:  step_value = 13107;        // 0.2
            5:  step_value = 32768;        // 0.5
            6:  step_value = 65536;        // 1
            7:  step_value = 131072;       // 2
            8:  step_value = 327680;       // 5
            9:  step_value = 655360;       // 10
            10: step_value = 1310720;      // 20
            11: step_value = 3276800;      // 50
            12: step_value = 6553600;      // 100
            13: step_value = 13107200;     // 200
            14: step_value = 32768000;     // 500
            15: step_value = 65536000;     // 1000
            16: step_value = 131072000;    // 2000
            default: step_value = 327680000;   // 5000
        endcase
    end
    // the smallest step that is at least MIN_TICK_PX pixels
    wire step_ok = (step_idx == 17) || (step_value >= min_step);

    // shading
    reg signed [31:0] sh_lo = 0, sh_hi = 0;
    always @ (posedge clk) begin
        sh_lo <= (int_a < int_b) ? int_a : int_b;
        sh_hi <= (int_a < int_b) ? int_b : int_a;
    end
    wire signed [11:0] sh_r = (row_w < -1) ? -1 : (row_w > 64) ? 64 : row_w;
    wire signed [11:0] sh_a = (ax_row < -1) ? -1 : (ax_row > 64) ? 64 : ax_row;
    wire shade_here = sample_ok && (sh_x >= sh_lo) && (sh_x <= sh_hi);

    // curves
    wire curve_exists = ((cv_slot < 3) && slot_used[cv_slot]) ||
                        ((cv_slot == 3) && tangent_on && slot_used[trace_slot]);
    wire signed [11:0] r = (row_w < -2) ? -2 : (row_w > 65) ? 65 : row_w;
    wire dash_gap = (cv_slot == 3) && cc[2];            // derivative: 4 columns on, 4 off
    // a jump from above the screen to below it (or back) is not joined (1/x, tan x)
    wire jump = ((r < 0) && (prev_row > 63)) || ((r > 63) && (prev_row < 0));
    wire curve_draw = sample_ok && !dash_gap && (prev_ok ? !jump : (r >= 0 && r <= 63));
    wire [7:0] curve_colour = (cv_slot == 0) ? RED : (cv_slot == 1) ? BLUE :
                              (cv_slot == 2) ? TEAL : PURPLE;
    wire [7:0] trace_colour = (trace_slot == 0) ? RED : (trace_slot == 1) ? BLUE : TEAL;

    // markers
    wire [1:0] mk_type = mk_data[67:66];
    wire is_cross = (mk_type == 3);
    wire [7:0] mark_colour = (mk_type == 1) ? ORANGE : (mk_type == 2) ? PURPLE : BLACK;
    wire tan_show = tangent_on && trace_valid && slope_valid;
    wire signed [11:0] tan_row = tan_far_up ? -2048 : tan_far_down ? 2047 : row_w;

    // what to draw in each state
    reg want;                                   // 1 if this state has something to draw
    reg [2:0] r_cmd;
    reg signed [11:0] r_x0, r_y0, r_x1, r_y1;
    reg [7:0] r_colour;
    always @ (*) begin
        want = 0;
        r_cmd = CMD_LINE;
        r_x0 = 0; r_y0 = 0; r_x1 = 0; r_y1 = 0;
        r_colour = BLACK;
        case (state)
            CLEAR: begin
                want = 1; r_cmd = CMD_CLEAR; r_x1 = 95; r_y1 = 63; r_colour = WHITE;
            end
            SHADE_LINE: begin                   // first integral limit only
                want = (int_count == 1);
                r_x0 = col_w; r_y0 = 0; r_x1 = col_w; r_y1 = 63; r_colour = SHADE;
            end
            SHADE_DRAW: begin                   // from the x axis to the curve
                want = shade_here; r_cmd = CMD_RECT;
                r_x0 = cc; r_x1 = cc;
                r_y0 = (sh_r < sh_a) ? sh_r : sh_a;
                r_y1 = (sh_r < sh_a) ? sh_a : sh_r;
                r_colour = SHADE;
            end
            XGRID: begin
                want = (t <= x_max) && (t != 0) && col_on;
                r_x0 = col_w; r_y0 = 0; r_x1 = col_w; r_y1 = 63; r_colour = GRID;
            end
            YGRID: begin
                want = (t <= y_max) && (t != 0) && row_on;
                r_x0 = 0; r_y0 = row_w; r_x1 = 95; r_y1 = row_w; r_colour = GRID;
            end
            AXIS_Y: begin
                want = ax_col_on;
                r_x0 = ax_col; r_y0 = 0; r_x1 = ax_col; r_y1 = 63;
            end
            AXIS_X: begin
                want = ax_row_on;
                r_x0 = 0; r_y0 = ax_row; r_x1 = 95; r_y1 = ax_row;
            end
            XTICK: begin                        // 3-pixel mark across the x axis
                want = (t <= x_max) && xtick_here && ax_row_on;
                r_x0 = col_w; r_y0 = ax_row - 1; r_x1 = col_w; r_y1 = ax_row + 1;
            end
            YTICK: begin                        // 3-pixel mark across the y axis
                want = (t <= y_max) && ytick_here && ax_col_on;
                r_x0 = ax_col - 1; r_y0 = row_w; r_x1 = ax_col + 1; r_y1 = row_w;
            end
            CURVE_DRAW: begin                   // join to the last column (or one pixel)
                want = curve_draw;
                r_cmd = prev_ok ? CMD_LINE : CMD_PIXEL;
                r_x0 = prev_ok ? cc - 1 : cc; r_y0 = prev_ok ? prev_row : r;
                r_x1 = cc; r_y1 = r;
                r_colour = curve_colour;
            end
            TAN_RIGHT: begin
                want = 1;
                r_x0 = 0; r_y0 = tan_ra; r_x1 = 95; r_y1 = tan_row; r_colour = ORANGE;
            end
            MARK_DOT: begin                     // 3 x 3 dot
                want = (mi != mk_count) && col_on && row_on;
                r_cmd = CMD_RECT;
                r_x0 = col_w - 1; r_y0 = row_w - 1; r_x1 = col_w + 1; r_y1 = row_w + 1;
                r_colour = mark_colour;
            end
            TRACE_H: begin                      // cross at the trace point
                want = trace_on && trace_valid;
                r_x0 = trace_col - 3; r_y0 = row_w; r_x1 = trace_col + 3; r_y1 = row_w;
            end
            TRACE_V: begin
                want = 1;
                r_x0 = trace_col; r_y0 = row_w - 3; r_x1 = trace_col; r_y1 = row_w + 3;
            end
            TRACE_BOX: begin
                want = 1; r_cmd = CMD_RECT;
                r_x0 = 0; r_y0 = 0; r_x1 = 59; r_y1 = tangent_on ? 25 : 17; r_colour = WHITE;
            end
            AREA_BOX: begin
                want = (int_count == 2); r_cmd = CMD_RECT;
                r_x0 = 0; r_y0 = 55; r_x1 = 59; r_y1 = 63; r_colour = WHITE;
            end
            FLIP: begin
                want = 1; r_cmd = CMD_FLIP;
            end
        endcase
    end

    // send the command when the drawing unit is free
    wire r_go = want && !draw_busy;
    // "stay here": we have something to draw but the drawing unit is busy
    wire hold = want && draw_busy;

    // text printer
    reg pr_start;
    reg signed [31:0] pr_value, pr_value2;
    reg pr_two, pr_invalid, pr_box, pr_check;
    reg [7:0] pr_pre0, pr_pre1;
    reg [1:0] pr_dec, pr_align;
    reg signed [11:0] pr_x, pr_y;
    reg [7:0] pr_colour;
    always @ (*) begin
        pr_start = 1;
        pr_value = t; pr_value2 = 0;
        pr_two = 0; pr_invalid = 0; pr_box = 0; pr_check = 0;
        pr_pre0 = 0; pr_pre1 = 0; pr_dec = 3; pr_align = 0;
        pr_x = 1; pr_y = 1; pr_colour = BLACK;
        case (state)
            XLABEL_START: begin                 // x-axis number, centred under its tick
                pr_x = col_w; pr_y = xl_row; pr_align = 1; pr_colour = LABEL; pr_check = 1;
            end
            YLABEL_START: begin                 // y-axis number beside its tick
                pr_x = yl_x; pr_y = row_w - 3; pr_align = (ax_col > 70) ? 2 : 0; pr_colour = LABEL;
            end
            MARK_LABEL_START: begin             // "x,y" beside a crossing
                pr_value = mk_data[63:32]; pr_value2 = mk_data[31:0]; pr_two = 1;
                pr_dec = 2; pr_box = 1;
                pr_x = (mcol < 48) ? mcol + 3 : mcol - 3;
                pr_y = (mrow < 10) ? mrow + 3 : mrow - 9;
                pr_align = (mcol < 48) ? 0 : 2;
            end
            TX_START: begin
                pr_value = trace_x; pr_pre0 = "x"; pr_pre1 = "="; pr_x = 1; pr_y = 1;
            end
            TY_START: begin
                pr_value = trace_y; pr_invalid = !trace_valid; pr_pre0 = "y"; pr_pre1 = "=";
                pr_x = 1; pr_y = 9; pr_colour = trace_colour;
            end
            TM_START: begin
                pr_value = slope; pr_invalid = !slope_valid; pr_pre0 = "m"; pr_pre1 = "=";
                pr_x = 1; pr_y = 17; pr_colour = ORANGE;
            end
            AREA_START: begin
                pr_value = area; pr_invalid = !area_valid; pr_pre0 = "A"; pr_pre1 = "=";
                pr_x = 1; pr_y = 56;
            end
            default: pr_start = 0;
        endcase
    end

    wire pr_busy, pr_done, pr_printed;
    wire signed [11:0] pr_end_x;
    wire pr_draw_start;
    wire [2:0] pr_cmd;
    wire signed [11:0] pr_x0, pr_y0, pr_x1, pr_y1;
    wire [7:0] pr_draw_colour;
    wire [7:0] pr_char;
    Text_Printer printer (
        .clk(clk), .ce(ce), .start(pr_start),
        .value(pr_value), .value2(pr_value2), .two(pr_two), .invalid(pr_invalid),
        .pre0(pr_pre0), .pre1(pr_pre1), .decimals(pr_dec),
        .x(pr_x), .y(pr_y), .align(pr_align), .colour(pr_colour),
        .box(pr_box), .check(pr_check), .min_x(label_min),
        .end_x(pr_end_x), .printed(pr_printed),
        .draw_start(pr_draw_start), .draw_cmd(pr_cmd),
        .draw_x0(pr_x0), .draw_y0(pr_y0), .draw_x1(pr_x1), .draw_y1(pr_y1),
        .draw_colour(pr_draw_colour), .draw_char(pr_char), .draw_busy(draw_busy),
        .busy(pr_busy), .done(pr_done)
        );

    // the drawing unit listens to the printer while it is busy, otherwise to us
    assign draw_start  = (pr_busy ? pr_draw_start : r_go) && ce;
    assign draw_cmd    = pr_busy ? pr_cmd : r_cmd;
    assign draw_x0     = pr_busy ? pr_x0 : r_x0;
    assign draw_y0     = pr_busy ? pr_y0 : r_y0;
    assign draw_x1     = pr_busy ? pr_x1 : r_x1;
    assign draw_y1     = pr_busy ? pr_y1 : r_y1;
    assign draw_colour = pr_busy ? pr_draw_colour : r_colour;
    assign draw_char   = pr_char;

    // first tick (Tick_Floor submachine)
    wire floor_done;
    wire signed [31:0] floor_tick;
    Tick_Floor floor (
        .clk(clk), .ce(ce), .start(state == XFLOOR_START || state == YFLOOR_START),
        .value((state == XFLOOR_START) ? x_min : y_min), .step(step),
        .done(floor_done), .tick(floor_tick)
        );

    // next state logic
    always @ (*) begin
        case (state)
            IDLE:          next_state = go ? AXES : IDLE;
            AXES:          next_state = CLEAR;
            CLEAR:         next_state = hold ? CLEAR : SHADE_LINE;
            SHADE_LINE: begin
                if (hold)
                    next_state = SHADE_LINE;
                else
                    next_state = (int_count == 2 && slot_used[int_slot]) ? SHADE_READ : STEP;
            end
            SHADE_READ:    next_state = SHADE_WAIT;
            SHADE_WAIT:    next_state = SHADE_DRAW;
            SHADE_DRAW:    next_state = hold ? SHADE_DRAW : SHADE_NEXT;
            SHADE_NEXT:    next_state = (cc == 95) ? STEP : SHADE_READ;
            STEP:          next_state = step_ok ? XFLOOR_START : STEP;
            XFLOOR_START:  next_state = XFLOOR_WAIT;
            XFLOOR_WAIT:   next_state = floor_done ? XGRID : XFLOOR_WAIT;
            XGRID:         next_state = (t > x_max) ? YFLOOR_START : XGRID;
            YFLOOR_START:  next_state = YFLOOR_WAIT;
            YFLOOR_WAIT:   next_state = floor_done ? YGRID : YFLOOR_WAIT;
            YGRID:         next_state = (t > y_max) ? AXIS_Y : YGRID;
            AXIS_Y:        next_state = hold ? AXIS_Y : AXIS_X;
            AXIS_X:        next_state = hold ? AXIS_X : XTICK;
            XTICK: begin
                if (t > x_max)
                    next_state = YTICK;                 // all x ticks done
                else if (!xtick_here)
                    next_state = XNEXT;                 // nothing here
                else
                    next_state = hold ? XTICK : XLABEL_START;
            end
            XLABEL_START:  next_state = XLABEL_WAIT;
            XLABEL_WAIT:   next_state = pr_done ? XNEXT : XLABEL_WAIT;
            XNEXT:         next_state = XTICK;
            YTICK: begin
                if (t > y_max)
                    next_state = CURVE_PICK;            // all y ticks done
                else if (!ytick_here)
                    next_state = YNEXT;
                else
                    next_state = hold ? YTICK : YLABEL_START;
            end
            YLABEL_START:  next_state = YLABEL_WAIT;
            YLABEL_WAIT:   next_state = pr_done ? YNEXT : YLABEL_WAIT;
            YNEXT:         next_state = YTICK;
            CURVE_PICK: begin
                if (cv_slot == 4)
                    next_state = TAN_LEFT;              // all curves done
                else
                    next_state = curve_exists ? CURVE_READ : CURVE_PICK;
            end
            CURVE_READ:    next_state = CURVE_WAIT;
            CURVE_WAIT:    next_state = CURVE_DRAW;
            CURVE_DRAW:    next_state = hold ? CURVE_DRAW : CURVE_NEXT;
            CURVE_NEXT:    next_state = (cc == 95) ? CURVE_PICK : CURVE_READ;
            TAN_LEFT:      next_state = tan_show ? TAN_RIGHT : MARK_DOT;
            TAN_RIGHT:     next_state = hold ? TAN_RIGHT : MARK_DOT;
            MARK_DOT: begin
                if (mi == mk_count)
                    next_state = TRACE_H;               // all markers done
                else if (hold)
                    next_state = MARK_DOT;
                else
                    next_state = (want && is_cross) ? MARK_LABEL_START : MARK_NEXT;
            end
            MARK_LABEL_START: next_state = MARK_LABEL_WAIT;
            MARK_LABEL_WAIT:  next_state = pr_done ? MARK_NEXT : MARK_LABEL_WAIT;
            MARK_NEXT:     next_state = MARK_DOT;
            TRACE_H: begin
                if (!trace_on)
                    next_state = AREA_BOX;
                else if (!trace_valid)
                    next_state = TRACE_BOX;             // no point to mark, just the box
                else
                    next_state = hold ? TRACE_H : TRACE_V;
            end
            TRACE_V:       next_state = hold ? TRACE_V : TRACE_BOX;
            TRACE_BOX:     next_state = hold ? TRACE_BOX : TX_START;
            TX_START:      next_state = TX_WAIT;
            TX_WAIT:       next_state = pr_done ? TY_START : TX_WAIT;
            TY_START:      next_state = TY_WAIT;
            TY_WAIT:       next_state = pr_done ? (tangent_on ? TM_START : AREA_BOX) : TY_WAIT;
            TM_START:      next_state = TM_WAIT;
            TM_WAIT:       next_state = pr_done ? AREA_BOX : TM_WAIT;
            AREA_BOX: begin
                if (int_count != 2)
                    next_state = LAST_WAIT;
                else
                    next_state = hold ? AREA_BOX : AREA_START;
            end
            AREA_START:    next_state = AREA_WAIT;
            AREA_WAIT:     next_state = pr_done ? LAST_WAIT : AREA_WAIT;
            LAST_WAIT:     next_state = draw_busy ? LAST_WAIT : FLIP;
            FLIP:          next_state = hold ? FLIP : FINISH;
            FINISH:        next_state = IDLE;
            default:       next_state = IDLE;
        endcase
    end

    // state register and loop counters
    always @ (posedge clk) if (ce) begin
        state <= next_state;

        case (state)
            IDLE: begin
                cv_slot <= 0;
                step_idx <= 0;
            end

            AXES: begin                         // the converters were given 0, 0
                ax_col <= col_w;
                ax_row <= row_w;
            end

            SHADE_LINE: begin
                cc <= 0;
                sh_x <= x_min;
            end

            SHADE_NEXT: begin
                cc <= cc + 1;
                sh_x <= sh_x + pixel;
            end

            STEP: begin
                if (step_ok)
                    step <= step_value;
                else
                    step_idx <= step_idx + 1;
            end

            XFLOOR_WAIT: begin
                if (floor_done) begin
                    xt0 <= floor_tick;
                    t <= floor_tick;
                end
            end

            XGRID: begin                        // next tick once this one is drawn
                if (t <= x_max && !hold)
                    t <= t + step;
            end

            YFLOOR_WAIT: begin
                if (floor_done) begin
                    yt0 <= floor_tick;
                    t <= floor_tick;
                end
            end

            YGRID: begin
                if (t <= y_max && !hold)
                    t <= t + step;
            end

            AXIS_X: begin                       // get ready for the x labels
                t <= xt0;
                label_min <= -100;
            end

            XTICK: begin
                if (t > x_max)
                    t <= yt0;                   // get ready for the y labels
            end

            XLABEL_WAIT: begin
                if (pr_done && pr_printed)
                    label_min <= pr_end_x + 2;  // next label must start after this one
            end

            XNEXT: t <= t + step;
            YNEXT: t <= t + step;

            CURVE_PICK: begin
                cc <= 0;
                prev_ok <= 0;
                if (cv_slot != 4 && !curve_exists)
                    cv_slot <= cv_slot + 1;     // skip a curve that does not exist
            end

            CURVE_DRAW: begin
                if (!hold) begin                // remember this column for the next line
                    prev_ok <= sample_ok;
                    prev_row <= r;
                end
            end

            CURVE_NEXT: begin
                if (cc == 95)
                    cv_slot <= cv_slot + 1;
                else
                    cc <= cc + 1;
            end

            TAN_LEFT: begin
                tan_ra <= tan_row;
                mi <= 0;
            end

            MARK_DOT: begin
                mcol <= col_w;
                mrow <= row_w;
            end

            MARK_NEXT: mi <= mi + 1;
        endcase
    end

endmodule
