`timescale 1ns / 1ps

// The 2D graphing mode: up to three functions, pan and zoom, and the tools
// (trace, roots, max/min, crossings, tangent, integral).
// Something changes -> need_full -> analyse -> draw -> frame_done.

module Graph2D_Mode (
    input clk,
    input reset,
    // mode control
    input active,                      // 2D mode is open
    input preview_on,                  // menu is open with 2D highlighted
    input redraw,                      // a function was entered or changed
    input [2:0] slot_used,             // which of f1, f2, f3 have a formula
    // keyboard and buttons (one pulse per press)
    input [7:0] key_code,
    input key_valid,
    input btn_up,
    input btn_down,
    input btn_left,
    input btn_right,
    input btn_select,
    input btn_zoom,                    // held: up/down zoom instead of pan
    // mouse
    input [7:0] mouse_x,               // 0 to 191 across both screens
    input [5:0] mouse_y,
    input mouse_left,                  // left button held
    input mouse_click,                 // pulse when the left button is pressed
    input wheel_up,
    input wheel_down,
    // evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    output signed [31:0] eval_y,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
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
    output frame_done,                 // picture finished
    output busy,                       // using the evaluator or the drawing unit
    // seven-segment display and LEDs
    output signed [31:0] trace_value,
    output trace_value_valid,
    output [4:0] tool_leds,            // {integral, tangent, intersect, roots, trace}
    // ask for the next demo formulas (the shared preset list)
    output reg preset_request = 0,
    output reg [1:0] preset_index = 0,
    // info panel
    input [4:0] info_index,
    output [4:0] info_count,
    output [67:0] info_data,           // {type, slot, x, y}
    output info_area_shown,
    output info_area_valid,
    output signed [31:0] info_area,
    // shared view (data mode)
    input set_view,
    input signed [31:0] set_cx,
    input signed [31:0] set_cy,
    input [4:0] set_shift,
    output signed [31:0] view_cx,
    output signed [31:0] view_cy,
    output [4:0] view_shift
);

    // tools-page key codes: placeholders until the table is final
    localparam KEY_TRACE      = 8'hE0;
    localparam KEY_ROOTS      = 8'hE1;
    localparam KEY_INTERSECT  = 8'hE2;
    localparam KEY_TANGENT    = 8'hE3;
    localparam KEY_INTEGRAL   = 8'hE4;
    localparam KEY_PRESET     = 8'hE5;
    localparam KEY_CLEAR      = 8'hE6;
    localparam KEY_RESET_VIEW = 8'hE7;
    localparam RIGHT_X0       = 96;     // where the right screen starts
    localparam PREVIEW_FRAME_CLOCKS = 1000000;

    // what a click does
    localparam PICK_NONE = 2'd0, PICK_CURVES = 2'd1, PICK_LIMITS = 2'd2;

    // states of the picture maker
    localparam IDLE          = 4'd0;
    localparam PICK_READ     = 4'd1;    // a click: read the samples there
    localparam PICK_WAIT     = 4'd2;
    localparam PICK_DIST     = 4'd3;    // how far each curve is
    localparam PICK_DO       = 4'd4;    // choose the nearest curve
    localparam ANALYSE_START = 4'd5;
    localparam ANALYSE_WAIT  = 4'd6;
    localparam DRAW_START    = 4'd7;
    localparam DRAW_WAIT     = 4'd8;

    reg [3:0] state = IDLE;
    reg [3:0] next_state;

    assign eval_y = 0;                 // 2D mode only uses x

    // a new picture is needed: need_full = everything, need_trace = only the trace moved
    reg need_full = 1, need_trace = 0;

    // view
    reg v_reset = 0, v_zoom_in = 0, v_zoom_out = 0, v_pan = 0;
    reg [6:0] v_col = 48;
    reg [5:0] v_row = 32;
    reg signed [8:0] v_dx = 0, v_dy = 0;
    wire signed [31:0] cx, cy;
    wire [4:0] pw;
    wire view_changed;

    XY_View view (
        .clk(clk), .reset(reset), .reset_view(v_reset),
        .set_view(set_view), .set_cx(set_cx), .set_cy(set_cy), .set_shift(set_shift),
        .zoom_in(v_zoom_in), .zoom_out(v_zoom_out), .anchor_col(v_col), .anchor_row(v_row),
        .pan(v_pan), .view_dx(v_dx), .view_dy(v_dy),
        .cx(cx), .cy(cy), .pw_shift(pw), .changed(view_changed)
        );
    assign view_cx = cx;
    assign view_cy = cy;
    assign view_shift = pw;

    // tools
    reg trace_on = 0, roots_on = 0, isect_on = 0, tangent_on = 0, int_on = 0;
    reg [6:0] trace_col = 48;
    reg [1:0] trace_slot = 0;
    reg [1:0] pick_mode = PICK_NONE;
    reg [1:0] pick_count = 0;
    reg [1:0] pair_a = 0, pair_b = 1;
    reg [1:0] int_count = 0;
    reg [1:0] int_slot = 0;
    reg signed [31:0] int_a = 0, int_b = 0;
    assign tool_leds = {int_on, tangent_on, isect_on, roots_on, trace_on};

    // settings copy (steady while analysing and drawing)
    reg signed [31:0] s_cx = 0, s_cy = 0, s_int_a = 0, s_int_b = 0;
    reg [4:0] s_pw = 13;
    reg [2:0] s_used = 0;
    reg s_roots = 0, s_isect = 0, s_trace = 0, s_tangent = 0;
    reg [1:0] s_pa = 0, s_pb = 1, s_int_count = 0, s_int_slot = 0, s_trace_slot = 0;
    reg [6:0] s_trace_col = 48;

    // sample memory
    wire [6:0] an_waddr, an_dwaddr, an_raddr, rn_raddr;
    wire [2:0] an_we;
    wire an_dwe;
    wire [32:0] an_wdata, an_dwdata;
    reg [6:0] pick_col = 0;
    wire an_busy, an_done, rn_busy, rn_done;
    wire [131:0] smp_rdata;

    // whoever is working reads the memory
    wire [6:0] smp_raddr = an_busy ? an_raddr : rn_busy ? rn_raddr : pick_col;

    Graph2D_Samples samples (
        .clk(clk),
        .waddr(an_waddr), .we(an_we), .wdata(an_wdata),
        .dwaddr(an_dwaddr), .dwe(an_dwe), .dwdata(an_dwdata),
        .raddr(smp_raddr), .rdata(smp_rdata)
        );

    // analyser
    wire [4:0] mk_count, rn_mk_rd;
    wire [67:0] rn_mk_data;
    wire area_valid, trace_valid, slope_valid;
    wire signed [31:0] area, trace_x, trace_y, slope;

    Graph2D_Analyser analyser (
        .clk(clk), .start(state == ANALYSE_START), .full(need_full),
        .cx(s_cx), .cy(s_cy), .pw_shift(s_pw), .slot_used(s_used),
        .roots_on(s_roots), .intersect_on(s_isect), .pair_a(s_pa), .pair_b(s_pb),
        .integral_ready(s_int_count == 2), .int_slot(s_int_slot), .int_a(s_int_a), .int_b(s_int_b),
        .trace_on(s_trace), .tangent_on(s_tangent), .trace_col(s_trace_col), .trace_slot(s_trace_slot),
        .eval_start(eval_start), .eval_slot(eval_slot), .eval_x(eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .smp_waddr(an_waddr), .smp_we(an_we), .smp_wdata(an_wdata),
        .smp_dwaddr(an_dwaddr), .smp_dwe(an_dwe), .smp_dwdata(an_dwdata),
        .smp_raddr(an_raddr), .smp_rdata(smp_rdata),
        .mk_count(mk_count), .mk_rd_a(rn_mk_rd), .mk_data_a(rn_mk_data),
        .mk_rd_b(info_index), .mk_data_b(info_data),
        .area_valid(area_valid), .area(area),
        .trace_valid(trace_valid), .trace_x(trace_x), .trace_y(trace_y),
        .slope_valid(slope_valid), .slope(slope),
        .busy(an_busy), .done(an_done)
        );

    assign trace_value = trace_y;
    assign trace_value_valid = trace_valid && s_trace;
    assign info_count = mk_count;
    assign info_area_shown = (s_int_count == 2);
    assign info_area_valid = area_valid;
    assign info_area = area;

    // renderer
    wire rn_draw_start;
    wire [2:0] rn_cmd;
    wire signed [11:0] rn_x0, rn_y0, rn_x1, rn_y1;
    wire [7:0] rn_colour;
    wire [7:0] rn_char;

    Graph2D_Renderer renderer (
        .clk(clk), .start(state == DRAW_START),
        .cx(s_cx), .cy(s_cy), .pw_shift(s_pw), .slot_used(s_used),
        .trace_on(s_trace), .tangent_on(s_tangent), .trace_col(s_trace_col), .trace_slot(s_trace_slot),
        .int_count(s_int_count), .int_slot(s_int_slot), .int_a(s_int_a), .int_b(s_int_b),
        .trace_valid(trace_valid), .trace_x(trace_x), .trace_y(trace_y),
        .slope_valid(slope_valid), .slope(slope),
        .area_valid(area_valid), .area(area),
        .mk_count(mk_count), .mk_rd(rn_mk_rd), .mk_data(rn_mk_data),
        .smp_raddr(rn_raddr), .smp_rdata(smp_rdata),
        .draw_start(rn_draw_start), .draw_cmd(rn_cmd),
        .draw_x0(rn_x0), .draw_y0(rn_y0), .draw_x1(rn_x1), .draw_y1(rn_y1),
        .draw_colour(rn_colour), .draw_char(rn_char), .draw_busy(draw_busy),
        .busy(rn_busy), .done(rn_done)
        );

    // menu preview
    reg preview_owns = 0;              // the preview is using the drawing unit
    wire pv_draw_start, pv_frame, pv_busy;
    wire [2:0] pv_cmd;
    wire signed [11:0] pv_x0, pv_y0, pv_x1, pv_y1;
    wire [7:0] pv_colour;

    Graph2D_Preview #(.FRAME_CLOCKS(PREVIEW_FRAME_CLOCKS)) preview (
        .clk(clk), .enable(preview_owns && preview_on && !active),
        .draw_start(pv_draw_start), .draw_cmd(pv_cmd),
        .draw_x0(pv_x0), .draw_y0(pv_y0), .draw_x1(pv_x1), .draw_y1(pv_y1),
        .draw_colour(pv_colour), .draw_busy(draw_busy),
        .frame_done(pv_frame), .busy(pv_busy)
        );

    // the drawing unit listens to the preview or to the renderer
    assign draw_start  = preview_owns ? pv_draw_start : rn_draw_start;
    assign draw_cmd    = preview_owns ? pv_cmd : rn_cmd;
    assign draw_x0     = preview_owns ? pv_x0 : rn_x0;
    assign draw_y0     = preview_owns ? pv_y0 : rn_y0;
    assign draw_x1     = preview_owns ? pv_x1 : rn_x1;
    assign draw_y1     = preview_owns ? pv_y1 : rn_y1;
    assign draw_colour = preview_owns ? pv_colour : rn_colour;
    assign draw_char   = rn_char;
    assign frame_done  = (state == DRAW_WAIT && rn_done) || pv_frame;
    assign busy = (state != IDLE) || rn_busy || pv_busy;

    // first slot in use (f1 if none)
    wire [1:0] first_used = slot_used[0] ? 0 : slot_used[1] ? 1 : slot_used[2] ? 2 : 0;
    // next slot in use going up (f1 -> f2 -> f3 -> f1) and going down
    wire [1:0] up1   = (trace_slot == 2) ? 0 : trace_slot + 1;
    wire [1:0] up2   = (up1 == 2) ? 0 : up1 + 1;
    wire [1:0] down1 = (trace_slot == 0) ? 2 : trace_slot - 1;
    wire [1:0] down2 = (down1 == 0) ? 2 : down1 - 1;
    wire [1:0] slot_up   = slot_used[up1] ? up1 : slot_used[up2] ? up2 : trace_slot;
    wire [1:0] slot_down = slot_used[down1] ? down1 : slot_used[down2] ? down2 : trace_slot;

    // the mouse on the right screen
    wire on_right = (mouse_x >= RIGHT_X0);
    wire [7:0] mouse_col = mouse_x - RIGHT_X0;
    wire [6:0] mx = (mouse_col > 95) ? 95 : mouse_col[6:0];
    wire [5:0] my = mouse_y;
    reg [6:0] last_mx = 0, drag_x = 0;
    reg [5:0] last_my = 0, drag_y = 0;
    reg dragging = 0;
    wire mouse_moved = (mx != last_mx) || (my != last_my);

    // x value under the mouse, or under the trace cursor for btn_select
    wire [6:0] click_col = btn_select ? trace_col : mx;
    wire signed [31:0] click_col32 = {25'd0, click_col};
    wire signed [31:0] click_x = cx + ((click_col32 - 48) <<< pw);

    // nearest curve to a click
    reg pick_req = 0;
    reg [5:0] pick_row = 0;
    // y value of the clicked row, in the view the samples were taken with
    wire signed [32:0] pick_row33 = {27'd0, pick_row};
    reg signed [32:0] click_y = 0, near = 0;
    // how far each curve is from the click (kept in registers: ready in PICK_DO)
    wire signed [31:0] f1v = smp_rdata[31:0], f2v = smp_rdata[64:33], f3v = smp_rdata[97:66];
    wire signed [32:0] d1 = f1v - click_y, d2 = f2v - click_y, d3 = f3v - click_y;
    reg signed [32:0] dist1 = 0, dist2 = 0, dist3 = 0;
    reg ok1 = 0, ok2 = 0, ok3 = 0;
    always @ (posedge clk) begin
        click_y <= s_cy + ((32 - pick_row33) <<< s_pw);
        near <= 6 <<< s_pw;                                     // within 6 pixels
        dist1 <= (d1 < 0) ? -d1 : d1;
        dist2 <= (d2 < 0) ? -d2 : d2;
        dist3 <= (d3 < 0) ? -d3 : d3;
        ok1 <= s_used[0] && smp_rdata[32] && ((d1 < 0 ? -d1 : d1) <= near);
        ok2 <= s_used[1] && smp_rdata[65] && ((d2 < 0 ? -d2 : d2) <= near);
        ok3 <= s_used[2] && smp_rdata[98] && ((d3 < 0 ? -d3 : d3) <= near);
    end
    // pick the closest of the ones that are near
    wire take2 = ok2 && (!ok1 || dist2 < dist1);
    wire [32:0] best12 = take2 ? dist2 : dist1;
    wire take3 = ok3 && (!(ok1 || ok2) || dist3 < best12);
    wire [1:0] picked = take3 ? 2 : take2 ? 1 : 0;
    wire found = ok1 || ok2 || ok3;

    // when to make a picture
    reg [2:0] slot_used_d = 0;
    reg active_d = 0;

    // next state logic
    always @ (*) begin
        case (state)
            IDLE: begin
                if (!active || preview_owns)
                    next_state = IDLE;
                else if (pick_req)
                    next_state = PICK_READ;
                else if (need_full || need_trace)
                    next_state = ANALYSE_START;
                else
                    next_state = IDLE;
            end
            PICK_READ:     next_state = PICK_WAIT;
            PICK_WAIT:     next_state = PICK_DIST;
            PICK_DIST:     next_state = PICK_DO;
            PICK_DO:       next_state = IDLE;
            ANALYSE_START: next_state = ANALYSE_WAIT;
            ANALYSE_WAIT:  next_state = an_done ? DRAW_START : ANALYSE_WAIT;
            DRAW_START:    next_state = DRAW_WAIT;
            DRAW_WAIT:     next_state = rn_done ? IDLE : DRAW_WAIT;
            default:       next_state = IDLE;
        endcase
    end

    // state register, inputs and tools
    always @ (posedge clk) begin
        state <= next_state;

        // pulses are 0 unless set below
        v_reset <= 0;
        v_zoom_in <= 0;
        v_zoom_out <= 0;
        v_pan <= 0;
        preset_request <= 0;

        slot_used_d <= slot_used;
        active_d <= active;
        last_mx <= mx;
        last_my <= my;

        if (reset) begin
            trace_on <= 0; roots_on <= 0; isect_on <= 0; tangent_on <= 0; int_on <= 0;
            pick_mode <= PICK_NONE; int_count <= 0; trace_col <= 48; trace_slot <= 0;
            pick_req <= 0; need_full <= 1; need_trace <= 0; preview_owns <= 0;
        end
        else begin
            // the picture maker
            if (state == ANALYSE_START) begin
                need_full <= 0;
                need_trace <= 0;
            end
            if (state == IDLE && next_state == ANALYSE_START) begin
                // copy the settings so they stay steady
                s_cx <= cx;  s_cy <= cy;  s_pw <= pw;  s_used <= slot_used;
                s_roots <= roots_on;  s_isect <= isect_on;  s_pa <= pair_a;  s_pb <= pair_b;
                s_int_count <= int_count;  s_int_slot <= int_slot;
                s_int_a <= int_a;  s_int_b <= int_b;
                s_trace <= trace_on;  s_tangent <= tangent_on;
                s_trace_col <= trace_col;  s_trace_slot <= trace_slot;
            end

            // anything that needs a new picture
            if (view_changed || redraw || (slot_used != slot_used_d) || (active && !active_d))
                need_full <= 1;

            // who uses the drawing unit: renderer or preview
            if (!rn_busy && !pv_busy && state == IDLE)
                preview_owns <= preview_on && !active;

            // drag to pan
            if (active && mouse_left && on_right) begin
                if (dragging && (mx != drag_x || my != drag_y)) begin
                    v_pan <= 1;
                    v_dx <= drag_x - mx;        // mouse moves right -> look left
                    v_dy <= my - drag_y;        // mouse moves down  -> look up
                end
                dragging <= 1;
                drag_x <= mx;
                drag_y <= my;
            end
            else
                dragging <= 0;

            // the trace follows the mouse
            if (active && trace_on && on_right && !mouse_left && mouse_moved) begin
                trace_col <= mx;
                need_trace <= 1;
            end

            // keys from the tools page
            if (active && key_valid) begin
                case (key_code)
                    KEY_TRACE: begin
                        trace_on <= !trace_on;
                        if (!trace_on) begin            // turning on: start in the middle
                            trace_col <= 48;
                            trace_slot <= first_used;
                        end
                        else
                            tangent_on <= 0;            // no tangent without the trace
                        need_full <= 1;
                    end
                    KEY_ROOTS: begin
                        roots_on <= !roots_on;
                        need_full <= 1;
                    end
                    KEY_INTERSECT: begin
                        if (!isect_on) begin
                            isect_on <= 1;
                            pick_mode <= PICK_CURVES;   // next two clicks pick the curves
                            pick_count <= 0;
                            pair_a <= 0;                // f1 and f2 until then
                            pair_b <= 1;
                        end
                        else begin
                            isect_on <= 0;
                            if (pick_mode == PICK_CURVES) pick_mode <= PICK_NONE;
                        end
                        need_full <= 1;
                    end
                    KEY_TANGENT: begin
                        tangent_on <= !tangent_on;
                        if (!tangent_on && !trace_on) begin    // tangent needs the trace
                            trace_on <= 1;
                            trace_col <= 48;
                            trace_slot <= first_used;
                        end
                        need_full <= 1;
                    end
                    KEY_INTEGRAL: begin
                        if (!int_on) begin
                            int_on <= 1;
                            int_count <= 0;
                            pick_mode <= PICK_LIMITS;   // next two clicks are the limits
                            int_slot <= trace_on ? trace_slot : first_used;
                        end
                        else begin
                            int_on <= 0;
                            int_count <= 0;
                            if (pick_mode == PICK_LIMITS) pick_mode <= PICK_NONE;
                        end
                        need_full <= 1;
                    end
                    KEY_CLEAR: begin
                        trace_on <= 0; roots_on <= 0; isect_on <= 0; tangent_on <= 0; int_on <= 0;
                        int_count <= 0; pick_mode <= PICK_NONE;
                        v_reset <= 1;
                        need_full <= 1;
                    end
                    KEY_RESET_VIEW: v_reset <= 1;
                    KEY_PRESET: begin
                        preset_request <= 1;
                        preset_index <= (preset_index == 2) ? 0 : preset_index + 1;
                        v_reset <= 1;
                    end
                endcase
            end

            // buttons
            else if (active && btn_zoom && (btn_up || btn_down)) begin
                v_col <= trace_on ? trace_col : 48;
                v_row <= 32;
                v_zoom_in <= btn_up;
                v_zoom_out <= btn_down;
            end
            else if (active && trace_on && (btn_left || btn_right)) begin
                if (btn_left)  trace_col <= (trace_col < 2) ? 0 : trace_col - 2;
                if (btn_right) trace_col <= (trace_col > 93) ? 95 : trace_col + 2;
                need_trace <= 1;
            end
            else if (active && trace_on && (btn_up || btn_down)) begin
                trace_slot <= btn_up ? slot_up : slot_down;
                need_full <= 1;
            end
            else if (active && (btn_left || btn_right || btn_up || btn_down)) begin
                v_pan <= 1;
                v_dx <= btn_left ? -8 : btn_right ? 8 : 0;
                v_dy <= btn_up ? 8 : btn_down ? -8 : 0;
            end

            // mouse wheel: zoom about the cursor
            else if (active && (wheel_up || wheel_down)) begin
                v_col <= on_right ? mx : 48;
                v_row <= on_right ? my : 32;
                v_zoom_in <= wheel_up;
                v_zoom_out <= wheel_down;
            end

            // clicks and the select button
            else if (active && ((mouse_click && on_right) || btn_select)) begin
                if (pick_mode == PICK_LIMITS) begin
                    if (int_count == 0) begin
                        int_a <= click_x;
                        int_count <= 1;
                    end
                    else begin
                        int_b <= click_x;
                        int_count <= 2;
                        pick_mode <= PICK_NONE;
                    end
                    need_full <= 1;
                end
                else if (btn_select) begin
                    // the select button picks the traced curve
                    if (pick_mode == PICK_CURVES) begin
                        if (pick_count == 0) begin
                            pair_a <= trace_slot;
                            pick_count <= 1;
                        end
                        else if (trace_slot != pair_a) begin
                            pair_b <= trace_slot;
                            pick_count <= 2;
                            pick_mode <= PICK_NONE;
                        end
                        need_full <= 1;
                    end
                end
                else if (pick_mode == PICK_CURVES || trace_on) begin
                    pick_req <= 1;               // find the nearest curve when idle
                    pick_col <= mx;
                    pick_row <= my;
                end
            end

            // nearest curve to a click (memory has been read)
            if (state == PICK_READ)
                pick_req <= 0;
            if (state == PICK_DO && found) begin
                if (pick_mode == PICK_CURVES) begin
                    if (pick_count == 0) begin
                        pair_a <= picked;
                        pick_count <= 1;
                    end
                    else if (picked != pair_a) begin
                        pair_b <= picked;
                        pick_count <= 2;
                        pick_mode <= PICK_NONE;
                    end
                end
                else if (trace_on)
                    trace_slot <= picked;
                need_full <= 1;
            end
        end
    end

endmodule
