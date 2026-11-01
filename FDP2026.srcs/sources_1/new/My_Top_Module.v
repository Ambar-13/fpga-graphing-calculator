`timescale 1ns / 1ps

//////////////////////////////////////////////////////////////////////////////////
//  FILL IN THE FOLLOWING INFORMATION:
//  STUDENT A NAME: Ambar
//  STUDENT B NAME:
//  STUDENT C NAME:
//  STUDENT D NAME:
//////////////////////////////////////////////////////////////////////////////////

// The whole calculator. Left OLED (JB): the typed formulas. Right OLED (JC): the graph.
// The menu and keyboard are not in yet, so for now switches pick the mode and the tools:
//   sw[15] data mode, else sw[14] 3D mode, else 2D mode.   sw[11] the menu preview of that mode.
//   sw[13] degrees.   btnC + btnU together load the next demo formulas.
//   2D: buttons pan, sw[12] up/down zoom; flip sw[0] trace, sw[1] roots, sw[2] intersect,
//       sw[3] tangent, sw[4] integral, sw[5] reset view, sw[6] clear tools. btnC = click at the trace.
//   3D: buttons turn and tilt, btnC reset view; flip sw[0] spin, sw[2] intersections, sw[5] range box;
//       sw[3] buttons pan instead, sw[4] up/down zoom instead.
// Mouse: across both screens (192 x 64). Most of it runs at 50 MHz (clk / 2); the mouse at 100 MHz.

module My_Top_Module (
    input clk,
    input [15:0] sw,
    input btnC, btnU, btnL, btnR, btnD,
    output [15:0] led,
    output reg [6:0] seg = 7'b1111111,
    output dp,
    output reg [3:0] an = 4'b1111,
    output [7:0] JB,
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

    // ---------------- mode ----------------
    localparam M_2D = 0, M_3D = 1, M_DATA = 2;
    wire [1:0] want_mode = s2[15] ? M_DATA : s2[14] ? M_3D : M_2D;
    reg [1:0] mode = M_2D;
    wire g2_busy, g3_busy;
    // a mode lets go of the engine and the drawing unit only when it is idle
    always @ (posedge sclk)
        if (want_mode != mode && !(mode == M_2D && g2_busy) && !(mode == M_3D && g3_busy))
            mode <= want_mode;
    wire is2 = (mode == M_2D), is3 = (mode == M_3D);
    wire pre = s2[11];

    // ---------------- mouse ----------------
    wire [7:0] m_px;
    wire [5:0] m_py;
    wire [3:0] m_pz;
    wire m_l, m_m, m_r, m_btn_ev, m_ev;
    wire [7:0] cur_on, cur_col;
    wire [12:0] pix_l;
    wire [6:0] x = pix_l % 96;
    wire [5:0] y = pix_l / 96;
    Mouse_Cursor mouse (.clk(clk), .ps2_clk(PS2Clk), .ps2_data(PS2Data),
        .pointer_x(m_px), .pointer_y(m_py), .pointer_z(m_pz),
        .left_mouse_btn(m_l), .middle_mouse_btn(m_m), .right_mouse_btn(m_r),
        .btn_event(m_btn_ev), .mouse_event(m_ev),
        .screen_x((m_px >= 96) ? x + 8'd96 : {1'b0, x}), .screen_y(y),
        .is_part_of_cursor(cur_on), .cursor_color(cur_col));

    // each mouse report flips a bit; the 50 MHz side sees the flip and reads the (now steady) position
    reg ev_t = 0;
    reg [3:0] wz = 0;
    always @ (posedge clk) if (m_ev) begin ev_t <= ~ev_t; wz <= m_pz; end
    reg [2:0] evs = 0;
    reg [7:0] mx = 0, mx0 = 0;
    reg [5:0] my = 0, my0 = 0;
    reg ml = 0, mr = 0, ml0 = 0;
    reg m_new = 0, m_click = 0;
    reg signed [8:0] mdx = 0, mdy = 0;
    reg signed [3:0] mwh = 0;
    always @ (posedge sclk) begin
        evs <= {evs[1:0], ev_t};
        m_new <= 0;
        m_click <= 0;
        if (evs[2] != evs[1]) begin
            mx0 <= mx; my0 <= my;
            mx <= m_px; my <= m_py;
            mdx <= $signed({1'b0, m_px}) - $signed({1'b0, mx});
            mdy <= $signed({3'b0, m_py}) - $signed({3'b0, my});
            mwh <= wz;
            ml <= m_l; mr <= m_r; ml0 <= ml;
            m_click <= m_l && !ml;
            m_new <= 1;
        end
    end
    wire m_right_scr = (mx >= 96);
    wire [7:0] mx_r = mx - 8'd96;            // column on the right screen

    // ---------------- engine ----------------
    wire ev_start, ev_valid, ev_eq, ev_done, rf_we, aux_start, aux_v0, aux_v1, aux_v2, aux_done, ebusy;
    wire [3:0] ev_slot;
    wire signed [31:0] ev_x, ev_y, ev_z, ev_value, aux_a, aux_b, aux_r0, aux_r1, aux_r2;
    wire [5:0] rf_addr;
    wire [32:0] rf_wdata, rf_rdata;
    wire [2:0] aux_op;
    wire pw_we;
    wire [9:0] pw_addr;
    wire [39:0] pw_data;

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
    wire dm_div_go;
    wire signed [31:0] dm_div_a, dm_div_b;
    wire isd = (mode == M_DATA);
    assign aux_start = is3 ? g3_aux_start : isd ? dm_div_go : d_div_go;
    assign aux_op    = is3 ? g3_aux_op : 3'd0;
    assign aux_a     = is3 ? g3_aux_a : isd ? dm_div_a : d_div_a;
    assign aux_b     = is3 ? g3_aux_b : isd ? dm_div_b : d_div_b;

    Calc_Engine eng (.clk(sclk), .deg(s2[13]), .ans(32'sd0),
        .ev_start(ev_start), .ev_slot(ev_slot), .ev_x(ev_x), .ev_y(ev_y), .ev_z(ev_z),
        .ev_value(ev_value), .ev_valid(ev_valid), .ev_has_eq(ev_eq), .ev_done(ev_done),
        .pw_we(pw_we), .pw_addr(pw_addr), .pw_data(pw_data),
        .rf_we(rf_we), .rf_addr(rf_addr), .rf_wdata(rf_wdata), .rf_rdata(rf_rdata),
        .aux_start(aux_start), .aux_op(aux_op), .aux_a(aux_a), .aux_b(aux_b),
        .aux_r0(aux_r0), .aux_r1(aux_r1), .aux_r2(aux_r2), .aux_v0(aux_v0), .aux_v1(aux_v1), .aux_v2(aux_v2),
        .aux_done(aux_done), .busy(ebusy));

    // ---------------- typed formulas and the parser ----------------
    // demo formulas: 2D and 3D at start, then btnC + btnU (or the 2D preset key) for the next 2D set
    reg [9:0] startup = 0;
    always @ (posedge sclk) if (startup != 10'h3FF) startup <= startup + 1;
    wire g2_preset_req;
    wire [1:0] g2_preset_idx;
    reg [1:0] demo = 0;
    wire demo_key = press[4] && b2[3];
    always @ (posedge sclk) if (demo_key) demo <= (demo == 2) ? 0 : demo + 1;
    reg pre_go = 0;
    reg [2:0] pre_id = 0;
    always @ (posedge sclk) begin
        pre_go <= 0;
        if (startup == 10'h100) begin pre_go <= 1; pre_id <= 0; end
        else if (startup == 10'h200) begin pre_go <= 1; pre_id <= 1; end
        else if (g2_preset_req) begin pre_go <= 1; pre_id <= (g2_preset_idx == 0) ? 3'd0 : {1'b0, g2_preset_idx} + 3'd1; end
        else if (demo_key) begin pre_go <= 1; pre_id <= (demo == 0) ? 3'd2 : (demo == 1) ? 3'd3 : 3'd0; end
    end

    wire enter_valid, p_busy, p_done, p_bad, p_blank;
    wire [3:0] enter_slot, p_slot, done_slot;
    wire [4:0] p_idx, bad_pos;
    wire [7:0] p_tok;
    wire [5:0] p_len;
    wire [3:0] d_slot;
    wire [4:0] d_idx, d_errpos;
    wire [7:0] d_tok, version;
    wire [5:0] d_len, d_cur;
    wire d_err;
    Expression_Buffer xb (.clk(sclk), .key_valid(1'b0), .key_code(8'd0), .act_slot(is3 ? 4'd3 : 4'd0),
        .preset_go(pre_go), .preset_id(pre_id), .enter_valid(enter_valid), .enter_slot(enter_slot),
        .parse_busy(p_busy), .p_slot(p_slot), .p_idx(p_idx), .p_tok(p_tok), .p_len(p_len),
        .err_set(p_done), .err_slot(done_slot), .err_on(p_bad), .err_pos(bad_pos),
        .d_slot(d_slot), .d_idx(d_idx), .d_tok(d_tok), .d_len(d_len), .d_cur(d_cur),
        .d_err(d_err), .d_errpos(d_errpos), .version(version));

    Parser parser (.clk(sclk), .start(enter_valid), .slot(enter_slot), .busy(p_busy),
        .t_slot(p_slot), .t_idx(p_idx), .t_tok(p_tok), .t_len(p_len),
        .pw_we(pw_we), .pw_addr(pw_addr), .pw_data(pw_data),
        .done(p_done), .done_slot(done_slot), .bad(p_bad), .blank(p_blank), .bad_pos(bad_pos));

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

    // ---------------- 2D mode ----------------
    // tool keys from switch flips (placeholder codes, as in Graph2D_Mode)
    reg k2_valid = 0;
    reg [7:0] k2_code = 0;
    always @ (posedge sclk) begin
        k2_valid <= is2 && flip[6:0] != 0;
        k2_code <= flip[0] ? 8'hE0 : flip[1] ? 8'hE1 : flip[2] ? 8'hE2 : flip[3] ? 8'hE3 :
                   flip[4] ? 8'hE4 : flip[5] ? 8'hE7 : 8'hE6;
    end
    wire g2_draw_go, g2_frame, g2_tv_valid;
    wire [2:0] g2_cmd;
    wire signed [11:0] g2_x0, g2_y0, g2_x1, g2_y1;
    wire [7:0] g2_col, g2_ch;
    wire [4:0] g2_tools, g2_ic;
    wire signed [31:0] g2_tv, g2_ia, g2_vx, g2_vy;
    wire [67:0] g2_id;
    wire [4:0] g2_vs;
    wire g2_ias, g2_iav;
    wire d_busy;
    Graph2D_Mode g2 (.clk(sclk), .reset(1'b0), .active(is2 && !pre), .preview_on(is2 && pre),
        .redraw(f_redraw), .slot_used(f_used),
        .key_code(k2_code), .key_valid(k2_valid),
        .btn_up(is2 && press[3]), .btn_down(is2 && press[2]), .btn_left(is2 && press[1]),
        .btn_right(is2 && press[0]), .btn_select(is2 && press[4] && !b2[3]), .btn_zoom(s2[12]),
        .mouse_x(mx), .mouse_y(my), .mouse_left(ml), .mouse_click(is2 && m_click),
        .wheel_up(is2 && m_new && mwh < 0), .wheel_down(is2 && m_new && mwh > 0),
        .eval_start(g2_ev_start), .eval_slot(g2_ev_slot), .eval_x(g2_ev_x), .eval_y(g2_ev_y),
        .eval_value(ev_value), .eval_valid(ev_valid), .eval_done(is2 && ev_done),
        .draw_start(g2_draw_go), .draw_cmd(g2_cmd), .draw_x0(g2_x0), .draw_y0(g2_y0),
        .draw_x1(g2_x1), .draw_y1(g2_y1), .draw_colour(g2_col), .draw_char(g2_ch),
        .draw_busy(d_busy), .frame_done(g2_frame), .busy(g2_busy),
        .trace_value(g2_tv), .trace_value_valid(g2_tv_valid), .tool_leds(g2_tools),
        .preset_request(g2_preset_req), .preset_index(g2_preset_idx),
        .info_index(5'd0), .info_count(g2_ic), .info_data(g2_id),
        .info_area_shown(g2_ias), .info_area_valid(g2_iav), .info_area(g2_ia),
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

    // ---------------- 3D mode ----------------
    reg k3_valid = 0;
    reg [7:0] k3_code = 0;
    reg m3_valid = 0, m3_right = 0;
    reg signed [8:0] m3_dx = 0, m3_dy = 0;
    reg signed [3:0] m3_wh = 0;
    wire turn = !s2[3] && !s2[4];
    always @ (posedge sclk) begin
        k3_valid <= 0;
        m3_valid <= 0;
        if (press[4] && !b2[3]) begin k3_valid <= 1; k3_code <= 8'hA1; end      // reset view
        else if (flip[0]) begin k3_valid <= 1; k3_code <= 8'hA2; end            // spin
        else if (flip[2]) begin k3_valid <= 1; k3_code <= 8'hA3; end            // intersections
        else if (flip[5]) begin k3_valid <= 1; k3_code <= 8'hA4; end            // range box
        else if (s2[3] && press[3:0] != 0) begin                                // pan one step
            m3_valid <= 1; m3_right <= 1; m3_wh <= 0;
            m3_dx <= press[0] ? 9'sd4 : press[1] ? -9'sd4 : 9'sd0;
            m3_dy <= press[3] ? 9'sd4 : press[2] ? -9'sd4 : 9'sd0;
        end
        else if (s2[4] && (press[3] || press[2])) begin                         // zoom one step
            m3_valid <= 1; m3_right <= 0; m3_dx <= 0; m3_dy <= 0;
            m3_wh <= press[3] ? 4'sd1 : -4'sd1;
        end
        else if (m_new && m_right_scr) begin                                     // the real mouse
            m3_valid <= 1; m3_right <= mr; m3_dx <= mdx; m3_dy <= mdy; m3_wh <= -mwh;
        end
    end

    wire [2:0] d3_cmd;
    wire d3_go, d3_depth, d3_clip, building;
    wire signed [11:0] d3_x0, d3_y0, d3_x1, d3_y1, d3_x2, d3_y2;
    wire signed [15:0] d3_d0, d3_d1, d3_d2, d3_k0, d3_k1, d3_k2, d3_klim, z_rdata;
    wire [7:0] d3_col, yaw, pitch;
    wire [6:0] d3_ch;
    wire [12:0] z_raddr;
    wire [3:0] slots_on;
    Graph3D g3 (.clk(sclk), .active(is3 && !pre), .preview(is3 && pre), .tick(tick),
        .slot_ready(p_done), .ready_slot(done_slot),
        .btn_l(b2[1] && turn && is3), .btn_r(b2[0] && turn && is3), .btn_u(b2[3] && turn && is3 && !b2[4]),
        .btn_d(b2[2] && turn && is3),
        .m_valid(is3 && m3_valid), .m_dx(m3_dx), .m_dy(m3_dy), .m_left(ml && m_right_scr), .m_right(m3_right),
        .m_wheel(m3_wh), .m_in(m_right_scr), .m_x(mx_r[6:0]), .m_y(my),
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
        .z_raddr(z_raddr), .z_rdata(z_rdata), .building(building), .busy(g3_busy),
        .view_yaw(yaw), .view_pitch(pitch), .slots_on(slots_on));

    // ---------------- drawing unit and the right screen's picture ----------------
    wire we;
    wire [12:0] wa;
    wire [7:0] wd;
    wire pflip;
    wire [9:0] faddr_d, faddr_t;
    wire [7:0] fdata_d, fdata_t;
    Draw_Unit du (.clk(sclk), .go(is3 ? d3_go : q2_go), .cmd(is3 ? d3_cmd : q2_cmd), .busy(d_busy),
        .x0(is3 ? d3_x0 : q2_x0), .y0(is3 ? d3_y0 : q2_y0), .x1(is3 ? d3_x1 : q2_x1), .y1(is3 ? d3_y1 : q2_y1),
        .x2(d3_x2), .y2(d3_y2), .d0(d3_d0), .d1(d3_d1), .d2(d3_d2),
        .k0(d3_k0), .k1(d3_k1), .k2(d3_k2), .klim(d3_klim),
        .col(is3 ? d3_col : q2_col), .ch(is3 ? d3_ch : q2_ch),
        .use_depth(is3 && d3_depth), .use_clip(is3 && d3_clip),
        .we(we), .wa(wa), .wd(wd), .flip(pflip), .font_addr(faddr_d), .font_data(fdata_d),
        .div_go(d_div_go), .div_a(d_div_a), .div_b(d_div_b), .div_done(aux_done), .div_q(aux_r0), .div_ok(aux_v0),
        .zr_addr(z_raddr), .zr_data(z_rdata));

    Font_Rom fr (.clk(sclk), .addr_a(faddr_t), .data_a(fdata_t), .addr_b(faddr_d), .data_b(fdata_d));

    wire [12:0] pix_r;
    wire [6:0] xr = pix_r % 96;
    wire [5:0] yr = pix_r / 96;
    wire [7:0] picture;
    Picture_Memory pm (.clk(sclk), .we(we), .waddr(wa), .wdata(wd), .flip(pflip), .raddr(pix_r), .rdata(picture));

    // ---------------- data mode (draws its own pixels) ----------------
    // the debounced buttons, brought over to 50 MHz; a change is a click or a let-go
    reg [2:0] bl = 0, br = 0;
    always @ (posedge sclk) begin
        bl <= {bl[1:0], m_l};
        br <= {br[1:0], m_r};
    end
    wire [7:0] data_col;
    wire signed [31:0] fit_m, fit_c;
    wire fit_ok;
    Data_Mode dm (.clk(sclk), .active(isd), .pointer_x(mx_r), .pointer_y(my),
        .left_mouse_btn(bl[1]), .right_mouse_btn(br[1]), .mouse_btn_event((bl[2] != bl[1]) || (br[2] != br[1])),
        .screen_x(xr), .screen_y(yr), .color(data_col),
        .div_go(dm_div_go), .div_a(dm_div_a), .div_b(dm_div_b),
        .div_done(isd && aux_done), .div_q(aux_r0), .div_ok(aux_v0),
        .gradient(fit_m), .intercept(fit_c), .fit_ok(fit_ok));

    // ---------------- left screen: typed formulas, two rows per slot pair ----------------
    wire t_on, t_cur, t_mark, t_dot;
    wire [7:0] t_dotcol;
    wire [3:0] row_a = is3 ? 4'd3 : 4'd0, row_b = is3 ? 4'd4 : 4'd1;
    wire [3:0] row_c = is3 ? 4'd5 : 4'd2, row_d = is3 ? 4'd6 : 4'd15;
    Typed_Line tl (.clk(sclk), .slot0(y < 16 ? row_a : row_c), .slot1(y < 16 ? row_b : row_d),
        .act_slot(4'd15), .version(version), .blink(tcnt[19]),
        .d_slot(d_slot), .d_idx(d_idx), .d_tok(d_tok), .d_len(d_len), .d_cur(d_cur), .d_err(d_err),
        .d_errpos(d_errpos), .font_addr(faddr_t), .font_data(fdata_t),
        .px(x), .py(y[3:0]), .on(t_on), .cursor(t_cur), .mark(t_mark), .dot(t_dot), .dot_col(t_dotcol));

    // ---------------- OLEDs ----------------
    reg [15:0] palette [0:255];
    initial $readmemh("palette.mem", palette);
    wire cur_l = cur_on[0] && m_px < 96, cur_r = cur_on[0] && m_px >= 96;
    wire [7:0] left_px = cur_l ? cur_col : (y >= 32 || mode == M_DATA) ? 8'hFF :
                         t_dot ? t_dotcol : (t_mark || t_on || t_cur) ? 8'h00 : 8'hFF;
    wire [7:0] right_px = cur_r ? cur_col : (mode == M_DATA) ? data_col : picture;

    reg [2:0] cdiv = 0;
    reg clk6p25m = 0;
    always @ (posedge clk) begin
        cdiv <= cdiv + 1;
        if (cdiv == 3'd7) clk6p25m <= ~clk6p25m;           // 100 MHz / 16
    end
    reg [7:0] por = 0;
    always @ (posedge clk6p25m) if (por != 8'hFF) por <= por + 1;

    Oled_Display oled_l (.clk(clk6p25m), .reset(por != 8'hFF),
        .frame_begin(), .sending_pixels(), .sample_pixel(),
        .pixel_index(pix_l), .pixel_data(palette[left_px]),
        .cs(JB[0]), .sdin(JB[1]), .sclk(JB[3]), .d_cn(JB[4]), .resn(JB[5]), .vccen(JB[6]), .pmoden(JB[7]));
    assign JB[2] = 1'b0;

    Oled_Display oled_r (.clk(clk6p25m), .reset(por != 8'hFF),
        .frame_begin(), .sending_pixels(), .sample_pixel(),
        .pixel_index(pix_r), .pixel_data(palette[right_px]),
        .cs(JC[0]), .sdin(JC[1]), .sclk(JC[3]), .d_cn(JC[4]), .resn(JC[5]), .vccen(JC[6]), .pmoden(JC[7]));
    assign JC[2] = 1'b0;

    // ---------------- LEDs and 7-segment ----------------
    reg [22:0] bhold = 0;                   // keeps LED 0 on a moment after a 3D build
    always @ (posedge sclk) bhold <= building ? 23'h7FFFFF : (bhold != 0) ? bhold - 1 : 0;
    reg last_bad = 0;                       // the last formula parsed had an error
    always @ (posedge sclk) if (p_done) last_bad <= p_bad;
    assign led = {mode, 3'd0, last_bad, f_used, g2_tools, d_busy, building || bhold != 0};

    // "2d", "3d" or "dA" for the mode
    reg [17:0] refresh = 0;
    always @ (posedge sclk) begin
        refresh <= refresh + 1;
        case (refresh[17:16])
            2'd0: begin an <= 4'b1110; seg <= (mode == M_DATA) ? 7'b0001000 : 7'b0100001; end
            2'd1: begin an <= 4'b1101; seg <= (mode == M_DATA) ? 7'b0100001 : (mode == M_3D) ? 7'b0110000 : 7'b0100100; end
            default: begin an <= 4'b1111; seg <= 7'b1111111; end
        endcase
    end
    assign dp = 1;

endmodule
