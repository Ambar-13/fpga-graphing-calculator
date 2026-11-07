`timescale 1ns / 1ps

//////////////////////////////////////////////////////////////////////////////////
//  FILL IN THE FOLLOWING INFORMATION:
//  STUDENT A NAME: Ambar
//  STUDENT B NAME:
//  STUDENT C NAME:
//  STUDENT D NAME:
//////////////////////////////////////////////////////////////////////////////////

// The whole calculator on one board: USB keyboard, typing OLED on JA, graph OLED on JC.
// Both screens are always on. A good formula hands the keys to the graph, Esc swaps them, and
// typing takes them back to the formula.
// Typing: F1-F3 pick a 2D curve, F4-F7 a 3D shape, Enter draws, F8 and the buttons use the toolbar.
// Graph, keys or buttons: arrows move, + and - zoom, Enter selects.
//   sw[15] data mode, else sw[14] 3D mode, else 2D mode.   sw[11] the menu preview of that mode.
//   sw[13] degrees.
//   2D: sw[12] up/down zoom; flip sw[0] trace, sw[1] roots, sw[2] intersect, sw[3] tangent,
//       sw[5] reset view, sw[6] clear tools.
//   3D: Enter reset view; flip sw[0] spin, sw[2] intersections, sw[5] range box;
//       sw[3] arrows pan instead, sw[4] up/down zoom instead.
//   Data: arrows move the cross, Enter adds a point, Backspace removes the one under the cross.
//   sw[10] up = mouse in the USB port, down = keyboard. Flip it after swapping them; the typing stays.
//   Mouse: 2D moves the trace, click picks a curve, drag moves the graph, wheel zooms.
//          3D drag turns, right drag moves along the floor, wheel zooms.
//          Data left click adds a point, right click removes one.
// Most of it runs at 50 MHz (clk / 2); the mouse at 100 MHz.

module My_Top_Module (
    input clk,
    input [15:0] sw,
    input btnC, btnU, btnL, btnR, btnD,
    output [15:0] led,
    output reg [6:0] seg = 7'b1111111,
    output dp,
    output reg [3:0] an = 4'b1111,
    output [7:0] JA,
    output [7:0] JC,
    inout PS2Clk,
    inout PS2Data
);

    reg sclk = 0;
    always @ (posedge clk) sclk <= ~sclk;

    // 60 Hz tick
    reg [19:0] tcnt = 0;
    reg tick = 0;
    always @ (posedge sclk) begin
        tick <= (tcnt == 20'd833332);
        tcnt <= (tcnt == 20'd833332) ? 0 : tcnt + 1;
    end

    // buttons are read at 60 Hz (that is the debounce); switches through two flip-flops
    reg [4:0] b1 = 0, b2 = 0, bt = 0, bt_d = 0;        // {C, U, D, L, R}
    reg [15:0] s1 = 0, s2 = 0, s3 = 0;
    always @ (posedge sclk) begin
        b1 <= {btnC, btnU, btnD, btnL, btnR}; b2 <= b1;
        s1 <= sw; s2 <= s1; s3 <= s2;
        if (tick) begin bt <= b2; bt_d <= bt; end
    end
    wire [4:0] press = tick ? (b2 & ~bt) : 5'd0;       // one pulse per press
    wire [15:0] flip = s2 ^ s3;

    // mode
    localparam M_2D = 0, M_3D = 1, M_DATA = 2;
    reg [1:0] want_mode = M_2D;
    reg [1:0] mode = M_2D;
    wire g2_busy, g3_busy, dm_busy;
    // a mode lets go of the engine and the drawing unit only when it is idle
    always @ (posedge sclk)
        if (want_mode != mode && !(mode == M_2D && g2_busy) && !(mode == M_3D && g3_busy) && !(mode == M_DATA && dm_busy))
            mode <= want_mode;
    wire is2 = (mode == M_2D), is3 = (mode == M_3D);
    wire pre = s2[11];

    wire mouse_on = s2[10];                  // what is in the USB port

    // both screens stay on; show_graph says which one the keys work on
    reg show_graph = 0;
    wire [12:0] pix;
    wire [6:0] x = pix % 96;
    wire [5:0] y = pix / 96;
    wire frame_begin;
    wire [15:0] k_colour, k_led;
    wire k_valid, k_eaten, p_done, p_bad, p_blank, pw_we;
    wire [7:0] k_code;
    wire [3:0] k_arrows, done_slot;
    wire [9:0] pw_addr;
    wire [39:0] pw_data;
    wire typing = !show_graph;
    Keyboard_Board keys (.clk(sclk), .graph_view(show_graph), .mouse_on(mouse_on),
        .btnC(btnC && typing), .btnU(btnU && typing), .btnD(btnD && typing), .btnL(btnL && typing),
        .btnR(btnR && typing), .PS2Clk(PS2Clk), .PS2Data(PS2Data),
        .frame_begin(frame_begin), .pixel_index(pix), .colour(k_colour),
        .key_valid(k_valid), .key_code(k_code), .key_eaten(k_eaten), .arrows(k_arrows),
        .pw_we(pw_we), .pw_addr(pw_addr), .pw_data(pw_data), .parse_done(p_done), .done_slot(done_slot),
        .parse_bad(p_bad), .parse_blank(p_blank), .led(k_led));

    always @ (posedge sclk)
        if (k_valid && k_code == 8'hC1) show_graph <= !show_graph;              // Esc
        else if (k_valid && !k_eaten) show_graph <= 0;
        else if (p_done && !p_bad) show_graph <= 1;
        else if (flip[10]) show_graph <= s2[10];
        else if (flip[15:14] != 0 || flip[11] || flip[6:0] != 0) show_graph <= 1;

    // mouse
    wire [7:0] m_px;
    wire [5:0] m_py;
    wire [3:0] m_pz;
    wire m_l, m_m, m_r, m_btn_ev, m_ev;
    wire [7:0] cur_on, cur_col;
    Mouse_Cursor mouse (.clk(clk), .off(!mouse_on), .ps2_clk(PS2Clk), .ps2_data(PS2Data),
        .pointer_x(m_px), .pointer_y(m_py), .pointer_z(m_pz),
        .left_mouse_btn(m_l), .middle_mouse_btn(m_m), .right_mouse_btn(m_r),
        .btn_event(m_btn_ev), .mouse_event(m_ev),
        .screen_x({1'b0, x}), .screen_y(y),
        .is_part_of_cursor(cur_on), .cursor_color(cur_col));

    // each mouse report flips a bit; the 50 MHz side sees the flip and reads the (now steady) position
    reg ev_t = 0;
    reg [3:0] wz = 0;
    always @ (posedge clk) if (m_ev) begin ev_t <= ~ev_t; wz <= m_pz; end
    reg [2:0] evs = 0;
    reg [7:0] mx = 0;
    reg [5:0] my = 0;
    reg ml = 0, mr = 0;
    reg m_new = 0, m_click = 0;
    reg signed [8:0] mdx = 0, mdy = 0;
    reg signed [3:0] mwh = 0;
    always @ (posedge sclk) begin
        evs <= {evs[1:0], ev_t};
        m_new <= 0;
        m_click <= 0;
        if (!mouse_on) begin ml <= 0; mr <= 0; end
        else if (evs[2] != evs[1]) begin
            mx <= m_px; my <= m_py;
            mdx <= $signed({1'b0, m_px}) - $signed({1'b0, mx});
            mdy <= $signed({3'b0, m_py}) - $signed({3'b0, my});
            mwh <= wz;
            ml <= m_l; mr <= m_r;
            m_click <= m_l && !ml;
            m_new <= 1;
        end
    end

    // the switches pick the mode, and a new formula shows its own graph
    always @ (posedge sclk)
        if (flip[15] || flip[14]) want_mode <= s2[15] ? M_DATA : s2[14] ? M_3D : M_2D;
        else if (p_done && !p_bad) want_mode <= (done_slot < 3) ? M_2D : M_3D;

    // keys on the graph, joined with the buttons. A held arrow steps about 8 times a second.
    reg [3:0] arrows_d = 0;
    reg [2:0] rep = 0;
    always @ (posedge sclk) begin
        arrows_d <= k_arrows;
        if (tick) rep <= rep + 1;
    end
    wire [3:0] k_step = (k_arrows & ~arrows_d) | ((tick && rep == 0) ? k_arrows : 4'd0);
    wire [3:0] step = show_graph ? (press[3:0] | k_step) : 4'd0;             // {up, down, left, right}
    wire on_key = show_graph && k_valid;
    wire select = (show_graph && press[4]) || (on_key && k_code == 8'h0D);
    wire zoom_in = on_key && (k_code == "+" || k_code == "=");
    wire zoom_out = on_key && k_code == "-";
    wire remove = on_key && (k_code == 8'h08 || k_code == 8'h09);

    // engine
    wire ev_start, ev_valid, ev_eq, ev_done, rf_we, aux_start, aux_v0, aux_v1, aux_v2, aux_done, ebusy;
    wire [3:0] ev_slot;
    wire signed [31:0] ev_x, ev_y, ev_z, ev_value, aux_a, aux_b, aux_r0, aux_r1, aux_r2;
    wire [5:0] rf_addr;
    wire [32:0] rf_wdata, rf_rdata;
    wire [2:0] aux_op;
    // 3D side
    wire g3_ev_start, g3_rf_we, g3_aux_start;
    wire [3:0] g3_ev_slot;
    wire signed [31:0] g3_ev_x, g3_ev_y, g3_ev_z, g3_aux_a, g3_aux_b;
    wire [5:0] g3_rf_addr;
    wire [32:0] g3_rf_wdata;
    wire [2:0] g3_aux_op;
    // 2D side
    wire g2_ev_start;
    wire [1:0] g2_ev_slot;
    wire signed [31:0] g2_ev_x, g2_ev_y;
    // drawing unit's divides
    wire d_div_go;
    wire signed [31:0] d_div_a, d_div_b;

    assign ev_start = is2 ? g2_ev_start : g3_ev_start;
    assign ev_slot  = is2 ? {2'b00, g2_ev_slot} : g3_ev_slot;
    assign ev_x     = is2 ? g2_ev_x : g3_ev_x;
    assign ev_y     = is2 ? g2_ev_y : g3_ev_y;
    assign ev_z     = is2 ? 32'sd0 : g3_ev_z;
    assign rf_we    = is3 && g3_rf_we;
    assign rf_addr  = g3_rf_addr;
    assign rf_wdata = g3_rf_wdata;
    wire dm_go;
    wire [2:0] dm_cmd;
    wire signed [11:0] dm_x0, dm_y0, dm_x1, dm_y1;
    wire [7:0] dm_col;
    wire isd = (mode == M_DATA);
    assign aux_start = is3 ? g3_aux_start : d_div_go;
    assign aux_op    = is3 ? g3_aux_op : 3'd0;
    assign aux_a     = is3 ? g3_aux_a : d_div_a;
    assign aux_b     = is3 ? g3_aux_b : d_div_b;

    Calc_Engine eng (.clk(sclk), .deg(s2[13]), .ans(32'sd0),
        .ev_start(ev_start), .ev_slot(ev_slot), .ev_x(ev_x), .ev_y(ev_y), .ev_z(ev_z),
        .ev_value(ev_value), .ev_valid(ev_valid), .ev_has_eq(ev_eq), .ev_done(ev_done),
        .pw_we(pw_we), .pw_addr(pw_addr), .pw_data(pw_data),
        .rf_we(rf_we), .rf_addr(rf_addr), .rf_wdata(rf_wdata), .rf_rdata(rf_rdata),
        .aux_start(aux_start), .aux_op(aux_op), .aux_a(aux_a), .aux_b(aux_b),
        .aux_r0(aux_r0), .aux_r1(aux_r1), .aux_r2(aux_r2), .aux_v0(aux_v0), .aux_v1(aux_v1), .aux_v2(aux_v2),
        .aux_done(aux_done), .busy(ebusy));

    // which of f1, f2, f3 have a formula, and a redraw when one changes
    reg [2:0] f_used = 0;
    reg f_redraw = 0;
    always @ (posedge sclk) begin
        f_redraw <= 0;
        if (p_done && done_slot < 3) begin
            f_used[done_slot] <= !p_bad && !p_blank;
            f_redraw <= 1;
        end
    end

    // 2D mode
    // tool keys from switch flips (placeholder codes, as in Graph2D_Mode)
    reg k2_valid = 0;
    reg [7:0] k2_code = 0;
    always @ (posedge sclk) begin
        k2_valid <= is2 && (flip[3:0] != 0 || flip[6:5] != 0);
        k2_code <= flip[0] ? 8'hE0 : flip[1] ? 8'hE1 : flip[2] ? 8'hE2 : flip[3] ? 8'hE3 :
                   flip[5] ? 8'hE7 : 8'hE6;
    end
    wire g2_draw_go, g2_frame, g2_tv_valid;
    wire [2:0] g2_cmd;
    wire signed [11:0] g2_x0, g2_y0, g2_x1, g2_y1;
    wire [7:0] g2_col, g2_ch;
    wire [3:0] g2_tools;
    wire [4:0] g2_ic;
    wire signed [31:0] g2_tv, g2_vx, g2_vy;
    wire [67:0] g2_id;
    wire [4:0] g2_vs;
    wire d_busy;
    Graph2D_Mode g2 (.clk(sclk), .reset(1'b0), .active(is2 && !pre), .preview_on(is2 && pre),
        .redraw(f_redraw), .slot_used(f_used),
        .key_code(k2_code), .key_valid(k2_valid),
        .btn_up(is2 && (step[3] || zoom_in)), .btn_down(is2 && (step[2] || zoom_out)), .btn_left(is2 && step[1]),
        .btn_right(is2 && step[0]), .btn_select(is2 && select), .btn_zoom(s2[12] || zoom_in || zoom_out),
        .mouse_x(mx + 8'd96), .mouse_y(my), .mouse_left(ml), .mouse_click(is2 && m_click),
        .wheel_up(is2 && m_new && mwh < 0), .wheel_down(is2 && m_new && mwh > 0),
        .eval_start(g2_ev_start), .eval_slot(g2_ev_slot), .eval_x(g2_ev_x), .eval_y(g2_ev_y),
        .eval_value(ev_value), .eval_valid(ev_valid), .eval_done(is2 && ev_done),
        .draw_start(g2_draw_go), .draw_cmd(g2_cmd), .draw_x0(g2_x0), .draw_y0(g2_y0),
        .draw_x1(g2_x1), .draw_y1(g2_y1), .draw_colour(g2_col), .draw_char(g2_ch),
        .draw_busy(d_busy), .frame_done(g2_frame), .busy(g2_busy),
        .trace_value(g2_tv), .trace_value_valid(g2_tv_valid), .tool_leds(g2_tools),
        .preset_request(), .preset_index(),
        .info_index(5'd0), .info_count(g2_ic), .info_data(g2_id),
        .set_view(1'b0), .set_cx(32'sd0), .set_cy(32'sd0), .set_shift(5'd0),
        .view_cx(g2_vx), .view_cy(g2_vy), .view_shift(g2_vs));

    // 2D commands go through one register on the way to the drawing unit
    reg q2_go = 0;
    reg [2:0] q2_cmd = 0;
    reg signed [11:0] q2_x0 = 0, q2_y0 = 0, q2_x1 = 0, q2_y1 = 0;
    reg [7:0] q2_col = 0;
    reg [6:0] q2_ch = 0;
    always @ (posedge sclk) begin
        q2_go <= is2 && g2_draw_go;
        if (g2_draw_go) begin
            q2_cmd <= g2_cmd; q2_col <= g2_col; q2_ch <= g2_ch[6:0];
            q2_x0 <= g2_x0; q2_y0 <= g2_y0; q2_x1 <= g2_x1; q2_y1 <= g2_y1;
        end
    end

    // 3D mode
    reg k3_valid = 0;
    reg [7:0] k3_code = 0;
    reg m3_valid = 0, m3_right = 0;
    reg signed [8:0] m3_dx = 0, m3_dy = 0;
    reg signed [3:0] m3_wh = 0;
    wire turn = !s2[3] && !s2[4];
    wire [3:0] held = show_graph ? (b2[3:0] | k_arrows) : 4'd0;
    always @ (posedge sclk) begin
        k3_valid <= 0;
        m3_valid <= 0;
        if (select) begin k3_valid <= 1; k3_code <= 8'hA1; end        // reset view
        else if (flip[0]) begin k3_valid <= 1; k3_code <= 8'hA2; end            // spin
        else if (flip[2]) begin k3_valid <= 1; k3_code <= 8'hA3; end            // intersections
        else if (flip[5]) begin k3_valid <= 1; k3_code <= 8'hA4; end            // range box
        else if (s2[3] && step != 0) begin                                      // pan one step
            m3_valid <= 1; m3_right <= 1; m3_wh <= 0;
            m3_dx <= step[0] ? 9'sd4 : step[1] ? -9'sd4 : 9'sd0;
            m3_dy <= step[3] ? 9'sd4 : step[2] ? -9'sd4 : 9'sd0;
        end
        else if ((s2[4] && (step[3] || step[2])) || zoom_in || zoom_out) begin  // zoom one step
            m3_valid <= 1; m3_right <= 0; m3_dx <= 0; m3_dy <= 0;
            m3_wh <= (step[3] || zoom_in) ? 4'sd1 : -4'sd1;
        end
        else if (m_new) begin                                                   // the mouse
            m3_valid <= 1; m3_right <= mr; m3_dx <= mdx; m3_dy <= mdy; m3_wh <= -mwh;
        end
    end

    wire [2:0] d3_cmd;
    wire d3_go, d3_depth, d3_clip, building;
    wire signed [11:0] d3_x0, d3_y0, d3_x1, d3_y1, d3_x2, d3_y2;
    wire signed [15:0] d3_d0, d3_d1, d3_d2, d3_k0, d3_k1, d3_k2, d3_klim;
    wire [7:0] d3_col, yaw, pitch;
    wire [6:0] d3_ch;
    wire [3:0] slots_on;
    Graph3D g3 (.clk(sclk), .active(is3 && !pre), .preview(is3 && pre), .tick(tick),
        .slot_ready(p_done), .ready_slot(done_slot),
        .btn_l(held[1] && turn && is3), .btn_r(held[0] && turn && is3), .btn_u(held[3] && turn && is3),
        .btn_d(held[2] && turn && is3),
        .m_valid(is3 && m3_valid), .m_dx(m3_dx), .m_dy(m3_dy), .m_left(ml), .m_right(m3_right),
        .m_wheel(m3_wh),
        .key_valid(is3 && k3_valid), .key_code(k3_code),
        .ev_start(g3_ev_start), .ev_slot(g3_ev_slot), .ev_x(g3_ev_x), .ev_y(g3_ev_y), .ev_z(g3_ev_z),
        .ev_value(ev_value), .ev_valid(ev_valid), .ev_has_eq(ev_eq), .ev_done(is3 && ev_done),
        .rf_we(g3_rf_we), .rf_addr(g3_rf_addr), .rf_wdata(g3_rf_wdata), .rf_rdata(rf_rdata),
        .aux_start(g3_aux_start), .aux_op(g3_aux_op), .aux_a(g3_aux_a), .aux_b(g3_aux_b),
        .aux_r0(aux_r0), .aux_v0(aux_v0), .aux_done(is3 && aux_done),
        .d_go(d3_go), .d_cmd(d3_cmd), .d_x0(d3_x0), .d_y0(d3_y0), .d_x1(d3_x1), .d_y1(d3_y1),
        .d_x2(d3_x2), .d_y2(d3_y2), .d_d0(d3_d0), .d_d1(d3_d1), .d_d2(d3_d2),
        .d_k0(d3_k0), .d_k1(d3_k1), .d_k2(d3_k2), .d_klim(d3_klim),
        .d_col(d3_col), .d_ch(d3_ch), .d_depth(d3_depth), .d_clip(d3_clip), .d_busy(d_busy),
        .d_div_go(d_div_go), .d_div_a(d_div_a), .d_div_b(d_div_b),
        .building(building), .busy(g3_busy),
        .view_yaw(yaw), .view_pitch(pitch), .slots_on(slots_on));

    // drawing unit and the right screen's picture
    wire we;
    wire [12:0] wa;
    wire [7:0] wd;
    wire pflip;
    wire [9:0] faddr_d;
    wire [7:0] fdata_d, fdata_u;
    Draw_Unit du (.clk(sclk), .go(is3 ? d3_go : isd ? dm_go : q2_go), .cmd(is3 ? d3_cmd : isd ? dm_cmd : q2_cmd), .busy(d_busy),
        .x0(is3 ? d3_x0 : isd ? dm_x0 : q2_x0), .y0(is3 ? d3_y0 : isd ? dm_y0 : q2_y0),
        .x1(is3 ? d3_x1 : isd ? dm_x1 : q2_x1), .y1(is3 ? d3_y1 : isd ? dm_y1 : q2_y1),
        .x2(d3_x2), .y2(d3_y2), .d0(d3_d0), .d1(d3_d1), .d2(d3_d2),
        .k0(d3_k0), .k1(d3_k1), .k2(d3_k2), .klim(d3_klim),
        .col(is3 ? d3_col : isd ? dm_col : q2_col), .ch(is3 ? d3_ch : q2_ch),
        .use_depth(is3 && d3_depth), .use_clip(is3 && d3_clip),
        .we(we), .wa(wa), .wd(wd), .flip(pflip), .font_addr(faddr_d), .font_data(fdata_d),
        .div_go(d_div_go), .div_a(d_div_a), .div_b(d_div_b), .div_done(aux_done), .div_q(aux_r0), .div_ok(aux_v0));

    Font_Rom fr (.clk(sclk), .addr_a(10'd0), .data_a(fdata_u), .addr_b(faddr_d), .data_b(fdata_d));

    wire [7:0] picture;
    Picture_Memory pm (.clk(sclk), .we(we), .waddr(wa), .wdata(wd), .flip(pflip), .raddr(pix), .rdata(picture));

    // data mode: the mouse, or the arrows move a cross, Enter adds a point there, Backspace takes one away
    reg [6:0] px = 48;
    reg [5:0] py = 32;
    reg [5:0] removing = 0;                 // long enough for Data_Mode to look at every point
    always @ (posedge sclk) begin
        if (isd && step[0]) px <= (px > 93) ? 7'd95 : px + 2;
        if (isd && step[1]) px <= (px < 2) ? 7'd0 : px - 2;
        if (isd && step[2]) py <= (py > 61) ? 6'd63 : py + 2;
        if (isd && step[3]) py <= (py < 2) ? 6'd0 : py - 2;
        if (isd && remove) removing <= 6'd63;
        else if (removing != 0) removing <= removing - 1;
    end
    wire add_point = isd && select;
    // the debounced buttons, brought over to 50 MHz; a change is a click or a let-go
    reg [2:0] bl = 0, br = 0;
    always @ (posedge sclk) begin
        bl <= {bl[1:0], m_l};
        br <= {br[1:0], m_r};
    end
    wire m_btn_change = (bl[2] != bl[1]) || (br[2] != br[1]);
    Data_Mode dm (.clk(sclk), .active(isd), .pointer_x(mouse_on ? mx : {1'b0, px}), .pointer_y(mouse_on ? my : py),
        .left_mouse_btn(mouse_on ? bl[1] : add_point), .right_mouse_btn(mouse_on ? br[1] : removing != 0),
        .mouse_btn_event(mouse_on ? m_btn_change : add_point),
        .busy(dm_busy), .d_go(dm_go), .d_cmd(dm_cmd), .d_x0(dm_x0), .d_y0(dm_y0), .d_x1(dm_x1), .d_y1(dm_y1),
        .d_col(dm_col), .d_busy(d_busy));

    // OLED
    reg [15:0] palette [0:255];
    initial $readmemh("palette.mem", palette);
    wire [7:0] cross_x = {1'b0, x} + 8'd2 - {1'b0, px};
    wire [7:0] cross_y = {2'b0, y} + 8'd2 - {2'b0, py};
    wire on_cross = isd && !mouse_on && ((x == px && cross_y < 5) || (y == py && cross_x < 5));
    wire [7:0] graph_px = (mouse_on && cur_on[0]) ? cur_col : on_cross ? 8'h00 : picture;

    reg [2:0] cdiv = 0;
    reg clk6p25m = 0;
    always @ (posedge clk) begin
        cdiv <= cdiv + 1;
        if (cdiv == 3'd7) clk6p25m <= ~clk6p25m;           // 100 MHz / 16
    end
    reg [7:0] por = 0;
    always @ (posedge clk6p25m) if (por != 8'hFF) por <= por + 1;

    // same clock and reset, so the two drivers run in step and pix works for both
    Oled_Display oled_graph (.clk(clk6p25m), .reset(por != 8'hFF),
        .frame_begin(frame_begin), .sending_pixels(), .sample_pixel(),
        .pixel_index(pix), .pixel_data(palette[graph_px]),
        .cs(JC[0]), .sdin(JC[1]), .sclk(JC[3]), .d_cn(JC[4]), .resn(JC[5]), .vccen(JC[6]), .pmoden(JC[7]));
    assign JC[2] = 1'b0;

    Oled_Display oled_typing (.clk(clk6p25m), .reset(por != 8'hFF),
        .frame_begin(), .sending_pixels(), .sample_pixel(),
        .pixel_index(), .pixel_data(k_colour),
        .cs(JA[0]), .sdin(JA[1]), .sclk(JA[3]), .d_cn(JA[4]), .resn(JA[5]), .vccen(JA[6]), .pmoden(JA[7]));
    assign JA[2] = 1'b0;

    // LEDs and 7-segment
    reg [22:0] bhold = 0;                   // keeps LED 0 on a moment after a 3D build
    always @ (posedge sclk) bhold <= building ? 23'h7FFFFF : (bhold != 0) ? bhold - 1 : 0;
    reg last_bad = 0;                       // the last formula parsed had an error
    always @ (posedge sclk) if (p_done) last_bad <= p_bad;
    assign led = typing ? k_led : {mode, 3'd0, last_bad, f_used, 1'b0, g2_tools, d_busy, building || bhold != 0};

    // "2d", "3d" or "dA" for the mode, "Ed" while typing
    reg [17:0] refresh = 0;
    always @ (posedge sclk) begin
        refresh <= refresh + 1;
        case (refresh[17:16])
            2'd0: begin an <= 4'b1110; seg <= (show_graph && mode == M_DATA) ? 7'b0001000 : 7'b0100001; end
            2'd1: begin an <= 4'b1101; seg <= typing ? 7'b0000110 : (mode == M_DATA) ? 7'b0100001 : (mode == M_3D) ? 7'b0110000 : 7'b0100100; end
            default: begin an <= 4'b1111; seg <= 7'b1111111; end
        endcase
    end
    assign dp = 1;

endmodule
