`timescale 1ns / 1ps

// The 3D graphing mode. Slots 3-6 hold what was typed (z = f(x, y) or any equation in x, y, z).
// Slot 7 is the menu preview: a built-in surface (step slot 7) drawn turning slowly while the
// menu has 3D highlighted (preview = 1).
// Build (when a slot changes): each slot is tried as a plane (linear in x, y, z), then as a surface
// solved for z, y or x (linear in it), then as a quadric (quadratic in z, y or x: a sphere, a
// cylinder, a cone), which gives two sheets. Surfaces are sampled on a 13 x 13 grid with one
// shading normal per square. Then the line where
// two planes meet and the point where three meet are worked out with the built-in programs.
// Draw (every frame tick): floor grid, surfaces, planes, axes with tick marks, intersection
// lines, the point, axis letters, the range in view in the top right corner when turned on
// (-5<=x<=5 and so on) and a bottom line of text (trace under the mouse, the point, or a message), all through
// Draw_Unit with the depth buffer.
// Everything is kept in "box" units: the box is +-5 across (+-4 high) and stands for the part of
// x, y, z in view. A box point b is the world point u * (b + m): u is the zoom step (one box
// unit, 0.2 to 20) and m the pan (in box units). Only the typed formulas see world values.

module Graph3D (
    input clk,
    input active,
    input preview,                  // the menu has 3D highlighted: draw the turning preview
    input tick,
    input slot_ready,               // the parser has a new step list for ready_slot
    input [3:0] ready_slot,

    // controls
    input btn_l, btn_r, btn_u, btn_d,
    input m_valid,
    input signed [8:0] m_dx, m_dy,
    input m_left,                   // left drag turns the view
    input m_right,                  // right drag pans
    input signed [3:0] m_wheel,     // wheel zooms
    input m_in,                     // mouse cursor is over the right screen
    input [6:0] m_x,
    input [5:0] m_y,
    input key_valid,
    input [7:0] key_code,

    // engine
    output reg ev_start = 0,
    output reg [3:0] ev_slot = 0,
    output reg signed [31:0] ev_x = 0,
    output reg signed [31:0] ev_y = 0,
    output reg signed [31:0] ev_z = 0,
    input signed [31:0] ev_value,
    input ev_valid,
    input ev_has_eq,
    input ev_done,
    output reg rf_we = 0,
    output reg [5:0] rf_addr = 0,
    output reg [32:0] rf_wdata = 0,
    input [32:0] rf_rdata,
    output aux_start,
    output [2:0] aux_op,
    output signed [31:0] aux_a,
    output signed [31:0] aux_b,
    input signed [31:0] aux_r0,
    input aux_v0,
    input aux_done,

    // drawing unit
    output reg d_go = 0,
    output reg [2:0] d_cmd = 0,
    output reg signed [11:0] d_x0 = 0,
    output reg signed [11:0] d_y0 = 0,
    output reg signed [11:0] d_x1 = 0,
    output reg signed [11:0] d_y1 = 0,
    output reg signed [11:0] d_x2 = 0,
    output reg signed [11:0] d_y2 = 0,
    output reg signed [15:0] d_d0 = 0,
    output reg signed [15:0] d_d1 = 0,
    output reg signed [15:0] d_d2 = 0,
    output reg signed [15:0] d_k0 = 0,
    output reg signed [15:0] d_k1 = 0,
    output reg signed [15:0] d_k2 = 0,
    output signed [15:0] d_klim,
    output reg [7:0] d_col = 0,
    output reg [6:0] d_ch = 0,
    output reg d_depth = 0,
    output reg d_clip = 0,
    input d_busy,
    input d_div_go,                 // the drawing unit's divides, passed on to the engine
    input signed [31:0] d_div_a,
    input signed [31:0] d_div_b,
    output reg [12:0] z_raddr = 0,
    input signed [15:0] z_rdata,

    output building,
    output busy,                    // building or drawing: the engine and drawing unit are in use
    output [7:0] view_yaw,
    output [7:0] view_pitch,
    output [3:0] slots_on           // which 3D slots have something to draw
);

    localparam signed [31:0] ONE = 65536, BOX = 327680, ZBOX = 262144, ZCLAMP = 32'sd3932160, STEP = 54613;
    localparam signed [31:0] U = 20480, V = 28672, W = 12288;
    localparam TOL = 64;
    localparam NONE = 0, SURF = 1, PLANE = 2, QUAD = 3;
    localparam P_NONE = 0, P_LINE = 1, P_PAR = 2, P_SAME = 3, P_POINT = 4;
    localparam [7:0] BG = 8'hFF, GRID = 8'h0A, BLACK = 8'h00, POINT_COL = 8'h3F;
    localparam signed [15:0] LX = -16'sd10240, LY = -16'sd8533, LZ = 16'sd10240;
    localparam K_RESET = 8'hA1, K_ROTATE = 8'hA2, K_PLANES = 8'hA3, K_RANGE = 8'hA4;

    // view controls
    reg [7:0] yaw = 96, pitch = 44;      // start at an angle where the planes in the demo are all lit
    reg [11:0] scale = 998;
    reg spin = 0, show_int = 1, show_rng = 0;
    assign view_yaw = yaw;
    assign view_pitch = pitch;
    wire signed [8:0] pnext = $signed({pitch[7], pitch}) + (m_dy >>> 1);

    // pan and zoom: m in box units, zoom step lv 0-6 = shapes reach +-1, 2, 5, 10, 20, 50, 100
    reg signed [7:0] mx = 0, my = 0, mz = 0;
    reg [2:0] lv = 2;
    reg signed [8:0] hacc = 0, vacc = 0;           // drag left over, less than one step (4 pixels)
    reg vchg = 0;                                  // the view moved: build again
    function [20:0] uq(input [2:0] l);             // one box unit, Q16.16
        case (l)
            0: uq = 13107;  1: uq = 26214;  2: uq = 65536;  3: uq = 131072;
            4: uq = 262144; 5: uq = 655360; default: uq = 1310720;
        endcase
    endfunction
    function [7:0] u10(input [2:0] l);             // one box unit, in tenths
        case (l)
            0: u10 = 2;  1: u10 = 4;  2: u10 = 10;  3: u10 = 20;
            4: u10 = 40; 5: u10 = 100; default: u10 = 200;
        endcase
    endfunction
    function signed [7:0] pan(input signed [7:0] m, input signed [8:0] d);    // m + d, kept to +-99
        reg signed [9:0] t;
        begin
            t = m + d;
            pan = (t > 99) ? 8'sd99 : (t < -99) ? -8'sd99 : t[7:0];
        end
    endfunction
    // a right drag slides the view along the floor: across = whichever of x / y points most to the
    // right on screen, up / down = the other one (into the screen); never in z, so nothing slides off
    // the top or bottom. Whole steps only, so the tick marks stay on round numbers
    wire signed [9:0] hsum = hacc + m_dx;
    wire signed [9:0] vsum = vacc + m_dy;
    wire signed [8:0] hst = hsum >>> 2;
    wire signed [8:0] vst = vsum >>> 2;
    wire [1:0] quad = (yaw + 8'd32) >> 6;          // right / into the screen: 0 +x/+y, 1 -y/+x, 2 -x/-y, 3 +y/-x
    // the step in x and in y for each of the four directions
    wire signed [8:0] dmx = (quad == 0) ? -hst : (quad == 1) ? -vst : (quad == 2) ? hst : vst;
    wire signed [8:0] dmy = (quad == 0) ? -vst : (quad == 1) ? hst : (quad == 2) ? vst : -hst;

    always @ (posedge clk) begin
        vchg <= 0;
        if (active && key_valid) begin
            if (key_code == K_RESET) begin
                yaw <= 96; pitch <= 44; scale <= 998; spin <= 0;
                mx <= 0; my <= 0; mz <= 0; lv <= 2;
                vchg <= 1;
            end
            if (key_code == K_ROTATE) spin <= !spin;
            if (key_code == K_PLANES) show_int <= !show_int;
            if (key_code == K_RANGE) show_rng <= !show_rng;
        end
        else if (active && m_valid) begin
            if (m_left) begin
                yaw <= yaw + m_dx[8:1];
                pitch <= (pnext > 56) ? 8'd56 : (pnext < -56) ? -8'sd56 : pnext[7:0];
            end
            if (m_right) begin
                hacc <= hsum - (hst <<< 2);
                vacc <= vsum - (vst <<< 2);
                mx <= pan(mx, dmx);
                my <= pan(my, dmy);
                if (hst != 0 || vst != 0) vchg <= 1;
            end
            if (m_wheel > 0 && lv != 0) begin
                lv <= lv - 1;
                vchg <= 1;
            end
            else if (m_wheel < 0 && lv != 6) begin
                lv <= lv + 1;
                vchg <= 1;
            end
        end
        else if (active && tick) begin
            if (btn_r) yaw <= yaw + 1;
            else if (btn_l) yaw <= yaw - 1;
            else if (spin) yaw <= yaw + 1;
            if (btn_u && $signed(pitch) < 56) pitch <= pitch + 1;
            if (btn_d && $signed(pitch) > -56) pitch <= pitch - 1;
        end
    end

    reg [7:0] pyaw = 96;                 // the preview turns on its own
    always @ (posedge clk) if (preview && tick) pyaw <= pyaw + 1;

    reg drawing = 0;                     // a frame is being drawn
    reg rdraw = 0;

    // what was built
    reg [1:0] kind [3:7];
    // {sheet, slot - 3, j * 13 + i}: {rim, valid, z Q8.8}; rim = no root here, z is where the two
    // sheets of a quadric meet (used only next to real points, to close the seam).
    // One memory per sheet (2048 deep each).
    reg [17:0] zmem0 [0:2047];
    reg [17:0] zmem1 [0:2047];
    reg [47:0] nmem0 [0:2047];           // {sheet, slot - 3, j * 12 + i}: normal Q1.14 x3
    reg [47:0] nmem1 [0:2047];
    // planes: n and d stay in engine registers 32 + 4 * (slot - 3); the shading normal is in
    // nmem at {slot - 3, 200} and the four corner values in zmem at {slot - 3, 200 + corner}.
    // Intersection lines are in nmem at {0, 210 + 2 * pair} (point, direction), points at {0, 230 + n}.
    reg [1:0] paxis [3:7];
    reg [1:0] saxis [3:7];          // coordinate each surface is solved for
    reg [2:0] pst [0:5];
    reg [2:0] npairs = 0;
    reg [2:0] tst [0:3];
    reg [2:0] ntriples = 0;
    reg fp_ok = 0;                       // the first point found, for the bottom line
    reg signed [15:0] fpx = 0, fpy = 0, fpz = 0;
    integer n;
    initial begin
        for (n = 3; n <= 7; n = n + 1) kind[n] = NONE;
        for (n = 0; n < 6; n = n + 1) pst[n] = P_NONE;
        for (n = 0; n < 4; n = n + 1) tst[n] = P_NONE;
    end

    reg [17:0] zq0 = 0, zq1 = 0;
    reg [47:0] nq0 = 0, nq1 = 0;
    reg zsh = 0, nsh = 0;                // which sheet the read was from
    wire [17:0] zq = zsh ? zq1 : zq0;
    wire [47:0] nq = nsh ? nq1 : nq0;
    reg [11:0] za_b = 0, za_r = 0, na = 0;
    wire [11:0] za = rdraw ? za_r : za_b;
    reg zwe = 0, nwe = 0;
    reg [11:0] zwa = 0, nwa = 0;
    reg [17:0] zwd = 0;
    reg [47:0] nwd = 0;
    always @ (posedge clk) begin
        zq0 <= zmem0[za[10:0]];
        zq1 <= zmem1[za[10:0]];
        zsh <= za[11];
        nq0 <= nmem0[na[10:0]];
        nq1 <= nmem1[na[10:0]];
        nsh <= na[11];
        if (zwe && !zwa[11]) zmem0[zwa[10:0]] <= zwd;
        if (zwe && zwa[11]) zmem1[zwa[10:0]] <= zwd;
        if (nwe && !nwa[11]) nmem0[nwa[10:0]] <= nwd;
        if (nwe && nwa[11]) nmem1[nwa[10:0]] <= nwd;
    end

    function signed [31:0] gq(input [3:0] i);      // grid x or y, Q16.16
        case (i)
            0: gq = -327680; 1: gq = -273067; 2: gq = -218454; 3: gq = -163841; 4: gq = -109228;
            5: gq = -54615;  6: gq = -2;      7: gq = 54611;   8: gq = 109224;  9: gq = 163837;
            10: gq = 218450; 11: gq = 273063; default: gq = 327676;
        endcase
    endfunction
    function signed [31:0] gz(input [3:0] i);      // grid z (shapes solved for x or y), -4 to 4, Q16.16
        case (i)
            0: gz = -262144; 1: gz = -218453; 2: gz = -174762; 3: gz = -131071; 4: gz = -87380;
            5: gz = -43689;  6: gz = 2;       7: gz = 43693;   8: gz = 87384;   9: gz = 131075;
            10: gz = 174766; 11: gz = 218457; default: gz = 262148;
        endcase
    endfunction
    function signed [31:0] gv(input [1:0] ax, input [3:0] i);   // second free coordinate: z unless z is solved
        gv = (ax == 2) ? gq(i) : gz(i);
    endfunction
    function signed [15:0] cl8(input signed [31:0] v);     // clamp to +-60 (0x3C0000), then Q8.8
        cl8 = (!v[31] && (|v[30:22] || (&v[21:18] && |v[17:0]))) ? 16'sd15360 :
              (v[31] && (!(&v[30:22]) || v[21:18] == 4'd0)) ? -16'sd15360 : v[23:8];
    endfunction
    // a point with free coordinates u, v and solved coordinate t (axis = which one is solved)
    function signed [31:0] put_x(input [1:0] ax, input signed [31:0] u, input signed [31:0] v, input signed [31:0] t);
        put_x = (ax == 0) ? t : u;
    endfunction
    function signed [31:0] put_y(input [1:0] ax, input signed [31:0] u, input signed [31:0] v, input signed [31:0] t);
        put_y = (ax == 2) ? v : (ax == 1) ? t : u;
    endfunction
    function signed [31:0] put_z(input [1:0] ax, input signed [31:0] u, input signed [31:0] v, input signed [31:0] t);
        put_z = (ax == 2) ? t : v;
    endfunction
    function inbox(input signed [15:0] v);         // |v| <= 1300 (5.08)
        inbox = (v >= -16'sd1300) && (v <= 16'sd1300);
    endfunction
    function inboxz(input signed [15:0] v);        // |v| <= 1044 (4.08)
        inboxz = (v >= -16'sd1044) && (v <= 16'sd1044);
    endfunction
    function tiny(input signed [35:0] v);          // |v| <= TOL (64), read off the top bits
        tiny = (v[35:7] == 0 && (!v[6] || v[5:0] == 0)) || (&v[35:6]);
    endfunction
    function big21(input signed [35:0] v);         // |v| >= 2^21
        big21 = !(v[35:21] == 0 || (&v[35:21] && |v[20:0]));
    endfunction
    function signed [35:0] iabs(input signed [35:0] v);
        iabs = v[35] ? -v : v;
    endfunction

    assign slots_on = {kind[6] != NONE, kind[5] != NONE, kind[4] != NONE, kind[3] != NONE};

    // engine helpers (builder only)
    reg [15:0] dirty = 16'b0000_0000_1111_1000;    // build slots 3-7 once at start
    reg baux_go = 0;
    reg signed [31:0] baux_a = 0, baux_b = 0;
    reg [2:0] baux_op = 0;
    reg rqp = 0, raux_go = 0;                      // renderer working out 2^32 / scale
    reg [11:0] fscale = 998;
    assign aux_start = drawing ? (rqp ? raux_go : d_div_go) : baux_go;
    assign aux_op = drawing ? 3'd0 : baux_op;
    assign aux_a = drawing ? (rqp ? 32'sd65536 : d_div_a) : baux_a;
    assign aux_b = drawing ? (rqp ? $signed({20'd0, fscale}) : d_div_b) : baux_b;

    localparam B_IDLE = 0, B_EVW = 1, B_RW = 2, B_RR0 = 3, B_RR1 = 4,
               B_C0 = 5, B_C1 = 6, B_C2 = 7, B_C3 = 8,
               B_P0 = 9, B_P1 = 10, B_P2 = 11, B_P3 = 12, B_P4 = 13, B_P5 = 14,
               B_S0 = 16, B_S1 = 17, B_S2 = 18, B_S3 = 19, B_S4 = 20,
               B_N0 = 21, B_N1 = 22, B_N2 = 23, B_N3 = 24, B_N4 = 25, B_N5 = 26, B_N6 = 27, B_N7 = 28, B_N8 = 29,
               B_I0 = 30, B_I1 = 31, B_I2 = 32, B_I3 = 33, B_I4 = 34, B_I5 = 35, B_I6 = 36, B_I7 = 37, B_I8 = 38,
               B_T0 = 39, B_T1 = 40, B_T2 = 41, B_T3 = 42, B_T4 = 43, B_T5 = 44, B_T6 = 45,
               B_AUXW = 46, B_NEXT = 47, B_C4 = 48, B_I9 = 49, B_CP0 = 50, B_CP1 = 51, B_CP2 = 52,
               B_P6 = 53, B_I10 = 55, B_T7 = 56, B_N9 = 57, B_W0 = 58, B_W1 = 59, B_W2 = 60,
               B_Q0 = 61, B_Q1 = 62, B_Q2 = 63, B_Q3 = 64, B_Q4 = 65, B_Q5 = 66, B_W3 = 67, B_W4 = 68;
    reg [6:0] bs = B_IDLE, bret = B_IDLE;
    assign building = (bs != B_IDLE);
    assign busy = building || drawing;

    reg [3:0] s = 3;
    reg [3:0] k = 0;
    reg [3:0] bi = 0, bj = 0;
    reg [7:0] bidx = 0;
    reg signed [31:0] fv [0:11];
    reg [11:0] fok = 0;
    reg signed [35:0] ca = 0, cb = 0, cc = 0;
    reg signed [37:0] cd = 0;

    // the classifier sums, one term a clock through one adder (52 terms):
    //   ca = f1 - f0, cb = f2 - f0, cc = f3 - f0         (f = fv, the 12 samples)
    //   sxx = f6 - 2 f1 + f0 (and y, z)                  second differences
    //   txx = f9 - 3 f6 + 3 f1 - f0 (and y, z)           third differences
    //   res4 = f4 + 2 f0 - f1 - f2 - f3, res5 = f5 - 2 f1 + f2 - 3 f3 + 3 f0
    //   cd = ((5 ca + 7 cb + 3 cc) >>> 4) - f0
    // term = {first, target, source (0-11 fv, 12-14 ca cb cc), shift, subtract}
    function [11:0] cterm(input [5:0] t);
        case (t)
            0: cterm = {1'b1, 4'd0, 4'd1, 2'd0, 1'b0};   1: cterm = {1'b0, 4'd0, 4'd0, 2'd0, 1'b1};
            2: cterm = {1'b1, 4'd1, 4'd2, 2'd0, 1'b0};   3: cterm = {1'b0, 4'd1, 4'd0, 2'd0, 1'b1};
            4: cterm = {1'b1, 4'd2, 4'd3, 2'd0, 1'b0};   5: cterm = {1'b0, 4'd2, 4'd0, 2'd0, 1'b1};
            6: cterm = {1'b1, 4'd3, 4'd6, 2'd0, 1'b0};   7: cterm = {1'b0, 4'd3, 4'd1, 2'd1, 1'b1};
            8: cterm = {1'b0, 4'd3, 4'd0, 2'd0, 1'b0};
            9: cterm = {1'b1, 4'd4, 4'd7, 2'd0, 1'b0};   10: cterm = {1'b0, 4'd4, 4'd2, 2'd1, 1'b1};
            11: cterm = {1'b0, 4'd4, 4'd0, 2'd0, 1'b0};
            12: cterm = {1'b1, 4'd5, 4'd8, 2'd0, 1'b0};  13: cterm = {1'b0, 4'd5, 4'd3, 2'd1, 1'b1};
            14: cterm = {1'b0, 4'd5, 4'd0, 2'd0, 1'b0};
            15: cterm = {1'b1, 4'd6, 4'd9, 2'd0, 1'b0};  16: cterm = {1'b0, 4'd6, 4'd6, 2'd1, 1'b1};
            17: cterm = {1'b0, 4'd6, 4'd6, 2'd0, 1'b1};  18: cterm = {1'b0, 4'd6, 4'd1, 2'd1, 1'b0};
            19: cterm = {1'b0, 4'd6, 4'd1, 2'd0, 1'b0};  20: cterm = {1'b0, 4'd6, 4'd0, 2'd0, 1'b1};
            21: cterm = {1'b1, 4'd7, 4'd10, 2'd0, 1'b0}; 22: cterm = {1'b0, 4'd7, 4'd7, 2'd1, 1'b1};
            23: cterm = {1'b0, 4'd7, 4'd7, 2'd0, 1'b1};  24: cterm = {1'b0, 4'd7, 4'd2, 2'd1, 1'b0};
            25: cterm = {1'b0, 4'd7, 4'd2, 2'd0, 1'b0};  26: cterm = {1'b0, 4'd7, 4'd0, 2'd0, 1'b1};
            27: cterm = {1'b1, 4'd8, 4'd11, 2'd0, 1'b0}; 28: cterm = {1'b0, 4'd8, 4'd8, 2'd1, 1'b1};
            29: cterm = {1'b0, 4'd8, 4'd8, 2'd0, 1'b1};  30: cterm = {1'b0, 4'd8, 4'd3, 2'd1, 1'b0};
            31: cterm = {1'b0, 4'd8, 4'd3, 2'd0, 1'b0};  32: cterm = {1'b0, 4'd8, 4'd0, 2'd0, 1'b1};
            33: cterm = {1'b1, 4'd9, 4'd4, 2'd0, 1'b0};  34: cterm = {1'b0, 4'd9, 4'd0, 2'd1, 1'b0};
            35: cterm = {1'b0, 4'd9, 4'd1, 2'd0, 1'b1};  36: cterm = {1'b0, 4'd9, 4'd2, 2'd0, 1'b1};
            37: cterm = {1'b0, 4'd9, 4'd3, 2'd0, 1'b1};
            38: cterm = {1'b1, 4'd10, 4'd5, 2'd0, 1'b0}; 39: cterm = {1'b0, 4'd10, 4'd1, 2'd1, 1'b1};
            40: cterm = {1'b0, 4'd10, 4'd2, 2'd0, 1'b0}; 41: cterm = {1'b0, 4'd10, 4'd3, 2'd1, 1'b1};
            42: cterm = {1'b0, 4'd10, 4'd3, 2'd0, 1'b1}; 43: cterm = {1'b0, 4'd10, 4'd0, 2'd1, 1'b0};
            44: cterm = {1'b0, 4'd10, 4'd0, 2'd0, 1'b0};
            45: cterm = {1'b1, 4'd11, 4'd12, 2'd2, 1'b0}; 46: cterm = {1'b0, 4'd11, 4'd12, 2'd0, 1'b0};
            47: cterm = {1'b0, 4'd11, 4'd13, 2'd3, 1'b0}; 48: cterm = {1'b0, 4'd11, 4'd13, 2'd0, 1'b1};
            49: cterm = {1'b0, 4'd11, 4'd14, 2'd1, 1'b0}; 50: cterm = {1'b0, 4'd11, 4'd14, 2'd0, 1'b0};
            default: cterm = {1'b1, 4'd12, 4'd0, 2'd0, 1'b1};   // cd: starts from the sum >>> 4
        endcase
    endfunction
    reg [5:0] tn = 0;
    (* use_dsp = "yes" *) reg signed [37:0] acc = 0;
    wire [11:0] ct = cterm(tn);
    wire [3:0] t_dst = ct[10:7], t_src = ct[6:3];
    wire signed [37:0] t_val = (t_src == 12) ? ca : (t_src == 13) ? cb : (t_src == 14) ? cc : fv[t_src];
    wire signed [37:0] t_op = t_val <<< ct[2:1];
    wire signed [37:0] t_base = !ct[11] ? acc : (t_dst == 12) ? (acc >>> 4) : 38'sd0;
    wire signed [37:0] accn = ct[0] ? t_base - t_op : t_base + t_op;
    reg signed [35:0] sxx = 0, syy = 0, szz = 0, res4 = 0, res5 = 0;
    reg signed [35:0] txx = 0, tyy = 0, tzz = 0;    // third differences: zero for a quadratic
    reg t_plane = 0, t_z = 0, t_y = 0, t_x = 0, q_z = 0, q_y = 0, q_x = 0;
    reg sh = 0, bq = 0;                             // sheet being written; this slot is a quadric
    reg signed [31:0] f1 = 0;
    reg f1ok = 0;
    reg signed [34:0] qs = 0;                       // F2 - 2 F1 + F0 = 2a
    reg signed [15:0] qz0 = 0, qz1 = 0, qzm = 0;    // the roots and the middle, clamped
    reg [2:0] qv = 0;
    reg spar = 0;
    reg signed [35:0] ddr = 0;
    reg ev_ok = 0;
    reg signed [31:0] ev_f = 0;                     // F (the value of an equation, z - value otherwise)
    reg ev_fok = 0;
    reg signed [15:0] ev_c = 0, aux_c = 0;          // ev_value and aux_r0 clamped, ready for zmem
    reg signed [15:0] tqx = 0, tqy = 0, tqz = 0;    // three-plane point, clamped
    reg tq_ok = 0;
    reg signed [31:0] f0 = 0;
    reg f0ok = 0;
    wire signed [34:0] qa = qs >>> 1;                                  // a
    wire signed [34:0] qb = $signed({{3{f1[31]}}, f1}) - $signed({{3{f0[31]}}, f0}) - qa;    // b
    reg any_ok = 0;
    reg signed [15:0] z00 = 0, z10 = 0, z11 = 0, z01 = 0;
    // normal slope along the second grid direction (x 1.25 when that is z: its step is 4/5 as long)
    wire signed [31:0] gx_0 = {{16{z10[15]}}, z10} + {{16{z11[15]}}, z11} - {{16{z00[15]}}, z00} - {{16{zq[15]}}, zq[15:0]};
    wire signed [31:0] gy_0 = {{16{zq[15]}}, zq[15:0]} + {{16{z11[15]}}, z11} - {{16{z00[15]}}, z00} - {{16{z10[15]}}, z10};
    wire signed [31:0] gy_n = (saxis[s] == 2) ? gy_0 : gy_0 + (gy_0 >>> 2);
    reg signed [31:0] ngx = 0, ngy = 0;
    reg [3:0] zok = 0;
    reg [2:0] zre = 0;

    // register writes / reads: up to 12 at a time
    reg [3:0] wn = 0, wi = 0;
    reg [5:0] ra [0:5];
    reg [32:0] rv [0:5];
    reg [3:0] rn = 0, ri = 0;

    // plane list and intersection loops
    reg [3:0] pl [0:3];
    reg [2:0] np = 0;
    reg [2:0] ia = 0, ib = 0, ic = 0, pi = 0, ti = 0;

    reg [1:0] wk = 0;
    reg signed [24:0] wb = 0;
    reg signed [47:0] wp = 0;
    reg [23:0] wmag = 0;                 // |wb| (wb is never -2^24)
    reg wneg = 0;
    reg [44:0] wprod = 0;
    wire [20:0] wu = uq(lv);
    wire signed [7:0] wm = (wk == 0) ? mx : (wk == 1) ? my : mz;
    wire signed [31:0] wv = (wk == 0) ? ev_x : (wk == 1) ? ev_y : ev_z;
    // run slot sl at (x, y, z); a typed formula (slots 0-6) gets the box point turned into world first
    task run(input [3:0] sl, input signed [31:0] x, input signed [31:0] y, input signed [31:0] z, input [6:0] back);
        begin
            ev_slot <= sl;
            ev_x <= x; ev_y <= y; ev_z <= z;
            bret <= back;
            if (sl[3] || sl == 7) begin
                ev_start <= 1;
                bs <= B_EVW;
            end
            else begin
                wk <= 0;
                bs <= B_W0;
            end
        end
    endtask

    // register writes: wmode 0 = r28-r31 from ca/cb/cc/cd, 1 = r28-r31 from the plane read back
    // (biggest coefficient last)
    reg wmode = 0;
    reg [5:0] w_a;
    reg signed [31:0] w_d;
    always @ (*) begin
        w_a = 6'd28 + wi[1:0];
        if (!wmode)
            w_d = (wi[1:0] == 0) ? ca[31:0] : (wi[1:0] == 1) ? cb[31:0] : (wi[1:0] == 2) ? cc[31:0] : cd[31:0];
        else case (wi[1:0])
            0: w_d = (paxis[s] == 0) ? rv[1][31:0] : rv[0][31:0];
            1: w_d = (paxis[s] == 2) ? rv[1][31:0] : rv[2][31:0];
            2: w_d = (paxis[s] == 0) ? rv[0][31:0] : (paxis[s] == 1) ? rv[1][31:0] : rv[2][31:0];
            default: w_d = rv[3][31:0];
        endcase
    end

    // register copies: cmode 0 = r28-r31 into this slot's plane registers,
    // 1 = planes pl[ia], pl[ib], pl[ic] into r4-r7, r8-r11, r24-r27
    reg cmode = 0;
    reg [3:0] cn = 0, ci = 0;
    reg [32:0] cpv = 0;
    wire [3:0] csl = (ci[3:2] == 0) ? pl[ia] : (ci[3:2] == 1) ? pl[ib] : pl[ic];
    wire [5:0] c_src = cmode ? {2'b10, csl[1:0] - 2'd3, ci[1:0]} : 6'd28 + ci[1:0];
    wire [5:0] c_dst = cmode ? ((ci[3:2] == 0) ? 6'd4 : (ci[3:2] == 1) ? 6'd8 : 6'd24) + ci[1:0]
                             : {2'b10, s[1:0] - 2'd3, ci[1:0]};
    task copy(input m, input [3:0] cnt, input [6:0] back);
        begin
            cmode <= m;
            cn <= cnt;
            ci <= 0;
            bret <= back;
            bs <= B_CP0;
        end
    endtask

    // F for the classifier: the value for an equation, z - value for a plain expression
    wire signed [32:0] fz = {ev_z[31], ev_z} - {ev_value[31], ev_value};
    wire fz_ok = (fz[32] == fz[31]);                // fits in 32 bits
    wire signed [32:0] dzc = $signed({ev_f[31], ev_f}) - $signed({f0[31], f0});     // F(x, y, 1) - F(x, y, 0)

    always @ (posedge clk) begin
        ev_start <= 0;
        rf_we <= 0;
        baux_go <= 0;
        zwe <= 0;
        nwe <= 0;
        if (slot_ready && ready_slot >= 3 && ready_slot <= 6) dirty[ready_slot] <= 1;
        if (vchg) dirty[6:3] <= 4'b1111;

        case (bs)
            B_IDLE: if ((active || preview) && !drawing && !rdraw && dirty[7:3] != 0) begin
                if (dirty[3]) begin s <= 3; dirty[3] <= 0; end
                else if (dirty[4]) begin s <= 4; dirty[4] <= 0; end
                else if (dirty[5]) begin s <= 5; dirty[5] <= 0; end
                else if (dirty[6]) begin s <= 6; dirty[6] <= 0; end
                else begin s <= 7; dirty[7] <= 0; end
                k <= 0;
                bs <= B_C0;
            end

            // shared waits
            B_EVW: if (ev_done) begin
                ev_ok <= ev_valid;
                ev_c <= cl8(ev_value);
                ev_f <= ev_has_eq ? ev_value : fz[31:0];
                ev_fok <= ev_valid && (ev_has_eq || fz_ok);
                bs <= bret;
            end
            // box to world, one coordinate a time: w = u * (b + m)
            B_W0: begin
                wb <= wv[24:0] + {wm[7], wm, 16'd0};
                bs <= B_W1;
            end
            // multiply the size and put the sign back after, one step a clock: the open tools
            // dropped the top bit of the signed multiply (negative x, y came out huge on the board)
            B_W1: begin
                wmag <= wb[24] ? -wb[23:0] : wb[23:0];
                wneg <= wb[24];
                bs <= B_W3;
            end
            B_W3: begin
                wprod <= wmag * wu;
                bs <= B_W4;
            end
            B_W4: begin
                wp <= wneg ? -$signed({3'd0, wprod}) : $signed({3'd0, wprod});
                bs <= B_W2;
            end
            B_W2: begin
                case (wk)
                    0: ev_x <= wp[47:16];
                    1: ev_y <= wp[47:16];
                    default: ev_z <= wp[47:16];
                endcase
                if (wk == 2) begin
                    ev_start <= 1;
                    bs <= B_EVW;
                end
                else begin
                    wk <= wk + 1;
                    bs <= B_W0;
                end
            end
            B_CP0: begin                    // copy cn registers
                rf_addr <= c_src;
                bs <= B_CP1;
            end
            B_CP1: begin
                cpv <= rf_rdata;
                bs <= B_CP2;
            end
            B_CP2: begin
                rf_we <= 1;
                rf_addr <= c_dst;
                rf_wdata <= cpv;
                ci <= ci + 1;
                bs <= (ci + 1 == cn) ? bret : B_CP0;
            end
            B_RW: begin                     // write wn registers
                rf_we <= 1;
                rf_addr <= w_a;
                rf_wdata <= {1'b1, w_d};
                if (wi + 1 == wn) bs <= bret;
                wi <= wi + 1;
            end
            B_RR0: begin                    // read rn registers
                rf_addr <= ra[ri];
                bs <= B_RR1;
            end
            B_RR1: begin
                rv[ri] <= rf_rdata;
                if (ri + 1 == rn) bs <= bret;
                else begin
                    ri <= ri + 1;
                    bs <= B_RR0;
                end
            end
            B_AUXW: if (aux_done) begin
                aux_c <= cl8(aux_r0);
                bs <= bret;
            end

            // try the slot at the six classifier points
            B_C0: begin
                case (k)
                    0: run(s, U, V, W, B_C1);
                    1: run(s, U + ONE, V, W, B_C1);
                    2: run(s, U, V + ONE, W, B_C1);
                    3: run(s, U, V, W + ONE, B_C1);
                    4: run(s, U + ONE, V + ONE, W + ONE, B_C1);
                    5: run(s, U + 2 * ONE, V - ONE, W + 3 * ONE, B_C1);
                    6: run(s, U + 2 * ONE, V, W, B_C1);
                    7: run(s, U, V + 2 * ONE, W, B_C1);
                    8: run(s, U, V, W + 2 * ONE, B_C1);
                    9: run(s, U + 3 * ONE, V, W, B_C1);
                    10: run(s, U, V + 3 * ONE, W, B_C1);
                    default: run(s, U, V, W + 3 * ONE, B_C1);
                endcase
            end
            B_C1: begin
                fok[k] <= ev_fok;
                fv[k] <= ev_fok ? ev_f : 0;
                tn <= 0;
                if (k == 11) bs <= B_C2;
                else begin
                    k <= k + 1;
                    bs <= B_C0;
                end
            end
            B_C2: begin                       // one term of the classifier sums a clock (see cterm)
                acc <= accn;
                case (t_dst)
                    0: ca <= accn[35:0];
                    1: cb <= accn[35:0];
                    2: cc <= accn[35:0];
                    3: sxx <= accn[35:0];
                    4: syy <= accn[35:0];
                    5: szz <= accn[35:0];
                    6: txx <= accn[35:0];
                    7: tyy <= accn[35:0];
                    8: tzz <= accn[35:0];
                    9: res4 <= accn[35:0];
                    10: res5 <= accn[35:0];
                    12: cd <= accn;
                    default: ;
                endcase
                if (tn == 51) bs <= B_C3;
                else tn <= tn + 1;
            end
            B_C3: begin                       // the tests, stored
                kind[s] <= NONE;
                // (the second differences too: x^2 - y^2 fools points 4 and 5 on their own)
                t_plane <= fok[8:0] == 9'h1FF && tiny(res4) && tiny(res5) && tiny(sxx) && tiny(syy) && tiny(szz) &&
                           !(tiny(ca) && tiny(cb) && tiny(cc));
                t_z <= fok[0] && fok[3] && fok[8] && !tiny(cc) && tiny(szz);
                t_y <= fok[0] && fok[2] && fok[7] && !tiny(cb) && tiny(syy);
                t_x <= fok[0] && fok[1] && fok[6] && !tiny(ca) && tiny(sxx);
                q_z <= fok[0] && fok[3] && fok[8] && fok[11] && !tiny(szz) && tiny(tzz);
                q_y <= fok[0] && fok[2] && fok[7] && fok[10] && !tiny(syy) && tiny(tyy);
                q_x <= fok[0] && fok[1] && fok[6] && fok[9] && !tiny(sxx) && tiny(txx);
                bs <= B_C4;
            end
            B_C4: begin                       // plane, a surface solved for z / y / x, or a quadric in z / y / x
                bj <= 0; bi <= 0; bidx <= 0;
                any_ok <= 0;
                sh <= 0;
                bq <= !t_plane && !t_z && !t_y && !t_x;
                if (t_plane) bs <= B_P0;
                else if (t_z || (!t_y && !t_x && q_z)) begin saxis[s] <= 2; bs <= B_S0; end
                else if (t_y || (!t_x && q_y)) begin saxis[s] <= 1; bs <= B_S0; end
                else if (t_x || q_x) begin saxis[s] <= 0; bs <= B_S0; end
                else bs <= B_NEXT;
            end

            // plane
            B_P0: begin
                if (big21(ca) || big21(cb) || big21(cc)) begin
                    ca <= ca >>> 1; cb <= cb >>> 1; cc <= cc >>> 1; cd <= cd >>> 1;
                end
                else if (!(cd[37:31] == 0 || &cd[37:31])) bs <= B_NEXT;     // does not fit in 32 bits
                else begin
                    wmode <= 0;
                    wn <= 4; wi <= 0; bret <= B_P1;
                    bs <= B_RW;
                end
            end
            B_P1: run(9, 0, 0, 0, B_P2);
            B_P2: begin
                ra[0] <= 28; ra[1] <= 29; ra[2] <= 30; ra[3] <= 31;
                rn <= 4; ri <= 0; bret <= B_P3;
                bs <= B_RR0;
            end
            B_P3: begin
                if (!(rv[0][32] && rv[1][32] && rv[2][32] && rv[3][32])) bs <= B_NEXT;
                else begin
                    nwe <= 1;                      // shading normal
                    nwa <= {sh, s[2:0] - 3'd3, 8'd200};
                    nwd <= {rv[0][17:2], rv[1][17:2], rv[2][17:2]};
                    // the coefficient that is biggest is solved for
                    if (iabs({{4{rv[0][31]}}, rv[0][31:0]}) >= iabs({{4{rv[1][31]}}, rv[1][31:0]}) &&
                        iabs({{4{rv[0][31]}}, rv[0][31:0]}) >= iabs({{4{rv[2][31]}}, rv[2][31:0]})) begin
                        paxis[s] <= 0;
                    end
                    else if (iabs({{4{rv[1][31]}}, rv[1][31:0]}) >= iabs({{4{rv[2][31]}}, rv[2][31:0]})) begin
                        paxis[s] <= 1;
                    end
                    else begin
                        paxis[s] <= 2;
                    end
                    k <= 0;
                    copy(0, 4, B_P6);               // keep n and d for the intersections
                end
            end
            B_P6: begin
                wmode <= 1;
                wn <= 4; wi <= 0; bret <= B_P4;
                bs <= B_RW;
            end
            B_P4: begin
                case (k)
                    0: run(10, -BOX, (paxis[s] == 2) ? -BOX : -ZBOX, 0, B_P5);
                    1: run(10, BOX, (paxis[s] == 2) ? -BOX : -ZBOX, 0, B_P5);
                    2: run(10, BOX, (paxis[s] == 2) ? BOX : ZBOX, 0, B_P5);
                    default: run(10, -BOX, (paxis[s] == 2) ? BOX : ZBOX, 0, B_P5);
                endcase
            end
            B_P5: begin
                if (!ev_ok) bs <= B_NEXT;
                else begin
                    zwe <= 1;
                    zwa <= {sh, s[2:0] - 3'd3, 8'd200 + k[1:0]};
                    zwd <= {2'b01, ev_c};
                    if (k == 3) begin
                        kind[s] <= PLANE;
                        bs <= B_NEXT;
                    end
                    else begin
                        k <= k + 1;
                        bs <= B_P4;
                    end
                end
            end

            // surface: z on a 13 x 13 grid, z = -F(x, y, 0) / (F(x, y, 1) - F(x, y, 0))
            B_S0: run(s, put_x(saxis[s], gq(bi), gv(saxis[s], bj), 0), put_y(saxis[s], gq(bi), gv(saxis[s], bj), 0),
                      put_z(saxis[s], gq(bi), gv(saxis[s], bj), 0), B_S1);
            B_S1: begin
                f0 <= ev_f;
                f0ok <= ev_fok;
                run(s, put_x(saxis[s], gq(bi), gv(saxis[s], bj), ONE), put_y(saxis[s], gq(bi), gv(saxis[s], bj), ONE),
                    put_z(saxis[s], gq(bi), gv(saxis[s], bj), ONE), B_S2);
            end
            B_S2: begin
                if (bq) begin                 // quadric: F at t = 2 as well
                    f1 <= ev_f;
                    f1ok <= ev_fok;
                    run(s, put_x(saxis[s], gq(bi), gv(saxis[s], bj), 2 * ONE), put_y(saxis[s], gq(bi), gv(saxis[s], bj), 2 * ONE),
                        put_z(saxis[s], gq(bi), gv(saxis[s], bj), 2 * ONE), B_Q0);
                end
                else if (f0ok && ev_fok && f0 != 32'h80000000 &&
                    dzc[32] == dzc[31] &&
                    !((dzc[32:7] == 0 && (!dzc[6] || dzc[5:0] == 0)) || &dzc[32:6])) begin     // |dzc| > TOL
                    baux_op <= 0;
                    baux_a <= -f0;
                    baux_b <= ev_f - f0;
                    baux_go <= 1;
                    bret <= B_S3;
                    bs <= B_AUXW;
                end
                else begin
                    zwe <= 1;
                    zwa <= {sh, s[2:0] - 3'd3, bidx};
                    zwd <= 18'd0;
                    bs <= B_S4;
                end
            end
            B_S3: begin
                zwe <= 1;
                zwa <= {sh, s[2:0] - 3'd3, bidx};
                zwd <= aux_v0 ? {2'b01, aux_c} : 18'd0;
                if (aux_v0) any_ok <= 1;
                bs <= B_S4;
            end
            // quadric: F(t) = a t^2 + b t + c through F0, F1, F2; program 10 finds the roots
            B_Q0: begin
                qs <= ev_f - (f1 <<< 1) + f0;
                qv[0] <= f0ok && f1ok && ev_fok;
                bs <= B_Q4;
            end
            B_Q4: begin
                if (qv[0] && (qa[34:31] == 0 || &qa[34:31]) && (qb[34:31] == 0 || &qb[34:31]))
                    run(10, qa[31:0], qb[31:0], f0, B_Q1);
                else begin
                    rv[0] <= 0; rv[1] <= 0; rv[2] <= 0;
                    bs <= B_Q2;
                end
            end
            B_Q1: begin
                ra[0] <= 49; ra[1] <= 50; ra[2] <= 51;
                rn <= 3; ri <= 0; bret <= B_Q2;
                bs <= B_RR0;
            end
            B_Q2: begin                       // clamp first, write next
                qz0 <= cl8(rv[0][31:0]); qz1 <= cl8(rv[1][31:0]); qzm <= cl8(rv[2][31:0]);
                qv <= {rv[2][32], rv[1][32], rv[0][32]};
                bs <= B_Q3;
            end
            B_Q3: begin                       // sheet 0: the first root, or the middle as a rim point
                zwe <= 1;
                zwa <= {1'b0, s[2:0] - 3'd3, bidx};
                zwd <= qv[0] ? {2'b01, qz0} : qv[2] ? {2'b10, qzm} : 18'd0;
                if (qv[0] || qv[1]) any_ok <= 1;
                bs <= B_Q5;
            end
            B_Q5: begin                       // sheet 1: the second root
                zwe <= 1;
                zwa <= {1'b1, s[2:0] - 3'd3, bidx};
                zwd <= qv[1] ? {2'b01, qz1} : qv[2] ? {2'b10, qzm} : 18'd0;
                bs <= B_S4;
            end
            B_S4: begin
                bidx <= bidx + 1;
                if (bi == 12) begin
                    bi <= 0;
                    if (bj == 12) begin
                        bj <= 0; bidx <= 0;
                        bs <= any_ok ? B_N0 : B_NEXT;
                    end
                    else begin
                        bj <= bj + 1;
                        bs <= B_S0;
                    end
                end
                else begin
                    bi <= bi + 1;
                    bs <= B_S0;
                end
            end

            // surface: one normal per square
            B_N0: begin za_b <= {sh, s[2:0] - 3'd3, m13(bj) + bi}; bs <= B_N1; end
            B_N1: begin za_b <= {sh, s[2:0] - 3'd3, m13(bj) + bi + 8'd1}; bs <= B_N2; end
            B_N2: begin
                z00 <= zq[15:0]; zok[0] <= zq[16] | zq[17]; zre[0] <= zq[16];
                za_b <= {sh, s[2:0] - 3'd3, m13(bj) + bi + 8'd14};
                bs <= B_N3;
            end
            B_N3: begin
                z10 <= zq[15:0]; zok[1] <= zq[16] | zq[17]; zre[1] <= zq[16];
                za_b <= {sh, s[2:0] - 3'd3, m13(bj) + bi + 8'd13};
                bs <= B_N4;
            end
            B_N4: begin
                z11 <= zq[15:0]; zok[2] <= zq[16] | zq[17]; zre[2] <= zq[16];
                bs <= B_N5;
            end
            B_N5: begin                       // a square is drawn when every corner is usable and one is real
                if (zok[2:0] == 3'b111 && (zq[16] || zq[17]) && (zre[2:0] != 0 || zq[16])) begin
                    z01 <= zq[15:0];
                    // gx = (z10 + z11) - (z00 + zq), gy = (zq + z11) - (z00 + z10), kept for the next state
                    ngx <= gx_0;
                    ngy <= gy_n;
                    bs <= B_N9;
                end
                else begin
                    nwe <= 1;
                    nwa <= {sh, s[2:0] - 3'd3, m12(bj) + bi};
                    nwd <= {16'd0, 16'd0, 16'd16384};
                    bs <= B_N8;
                end
            end
            B_N9: run(8, -(ngx <<< 4), -(ngy <<< 4), 32'sd6832, B_N6);     // (-gx, -gy, 2h) << 4
            B_N6: begin        // normal done: read r0-r2
                ra[0] <= 0; ra[1] <= 1; ra[2] <= 2;
                rn <= 3; ri <= 0; bret <= B_N7;
                bs <= B_RR0;
            end
            B_N7: begin
                nwe <= 1;
                nwa <= {sh, s[2:0] - 3'd3, m12(bj) + bi};
                // normal in (u, v, solved) order, put back into (x, y, z)
                case (saxis[s])
                    2: nwd <= {rv[0][17:2], rv[1][17:2], rv[2][17:2]};
                    1: nwd <= {rv[0][17:2], rv[2][17:2], rv[1][17:2]};
                    default: nwd <= {rv[2][17:2], rv[0][17:2], rv[1][17:2]};
                endcase
                bs <= B_N8;
            end
            B_N8: begin        // next square
                if (bi == 11) begin
                    bi <= 0;
                    if (bj == 11) begin
                        bj <= 0;
                        if (bq && !sh) begin  // a quadric's second sheet
                            sh <= 1;
                            bs <= B_N0;
                        end
                        else begin
                            kind[s] <= bq ? QUAD : SURF;
                            bs <= B_NEXT;
                        end
                    end
                    else begin
                        bj <= bj + 1;
                        bs <= B_N0;
                    end
                end
                else begin
                    bi <= bi + 1;
                    bs <= B_N0;
                end
            end

            // next dirty slot, or the intersections
            B_NEXT: begin
                if (dirty[7:3] != 0) bs <= B_IDLE;
                else begin
                    np <= 0;
                    k <= 3;
                    bs <= B_I0;
                end
            end
            B_I0: begin        // list the planes
                if (kind[k] == PLANE) begin
                    pl[np] <= k;
                    np <= np + 1;
                end
                if (k == 6) begin
                    ia <= 0; ib <= 1; pi <= 0;
                    bs <= B_I1;
                end
                else k <= k + 1;
            end

            // pairs: u = n1 x n2; parallel if |u|^2 is tiny, else the line
            B_I1: begin
                if (np < 2 || ia + 1 >= np) begin
                    npairs <= pi;
                    ia <= 0; ib <= 1; ic <= 2; ti <= 0;
                    fp_ok <= 0;
                    bs <= B_T0;
                end
                else begin
                    copy(1, 8, B_I2);
                end
            end
            B_I2: run(11, 0, 0, 0, B_I3);
            B_I3: begin
                ra[0] <= 15; ra[1] <= 16; ra[2] <= 7; ra[3] <= 11;
                rn <= 4; ri <= 0; bret <= B_I4;
                bs <= B_RR0;
            end
            B_I4: begin                       // parallel? and how far apart
                spar <= !rv[0][32] || $signed(rv[0][31:0]) < 16;
                ddr <= $signed({{4{rv[2][31]}}, rv[2][31:0]}) -
                       ($signed(rv[1][31:0]) >= 0 ? $signed({{4{rv[3][31]}}, rv[3][31:0]})
                                                   : -$signed({{4{rv[3][31]}}, rv[3][31:0]}));
                bs <= B_I9;
            end
            B_I9: begin
                if (spar) begin
                    pst[pi] <= (ddr > -36'sd655 && ddr < 36'sd655) ? P_SAME : P_PAR;
                    bs <= B_I8;
                end
                else run(12, 0, 0, 0, B_I5);
            end
            B_I5: run(13, 0, 0, 0, B_I6);
            B_I6: begin
                ra[0] <= 17; ra[1] <= 18; ra[2] <= 19; ra[3] <= 20; ra[4] <= 21; ra[5] <= 22;
                rn <= 6; ri <= 0; bret <= B_I7;
                bs <= B_RR0;
            end
            B_I7: begin
                if (rv[0][32] && rv[1][32] && rv[2][32] && rv[3][32] && rv[4][32] && rv[5][32]) begin
                    pst[pi] <= P_LINE;
                    nwe <= 1;
                    nwa <= {4'd0, 8'd210 + {pi, 1'b0}};
                    nwd <= {cl8(rv[0][31:0]), cl8(rv[1][31:0]), cl8(rv[2][31:0])};
                    bs <= B_I10;
                end
                else begin
                    pst[pi] <= P_NONE;
                    bs <= B_I8;
                end
            end
            B_I10: begin
                nwe <= 1;
                nwa <= {4'd0, 8'd211 + {pi, 1'b0}};
                nwd <= {rv[3][17:2], rv[4][17:2], rv[5][17:2]};
                bs <= B_I8;
            end
            B_I8: begin
                pi <= pi + 1;
                if (ib + 1 >= np) begin
                    ia <= ia + 1;
                    ib <= ia + 2;
                end
                else ib <= ib + 1;
                bs <= B_I1;
            end

            // triples: det = n1 . (n2 x n3); a point if it is not tiny and the point is in the box
            B_T0: begin
                if (np < 3 || ia + 2 >= np) begin
                    ntriples <= ti;
                    bs <= B_IDLE;
                end
                else begin
                    copy(1, 12, B_T1);
                end
            end
            B_T1: run(14, 0, 0, 0, B_T2);
            B_T2: begin
                ra[0] <= 15;
                rn <= 1; ri <= 0; bret <= B_T3;
                bs <= B_RR0;
            end
            B_T3: begin
                if (!rv[0][32] || ($signed(rv[0][31:0]) > -655 && $signed(rv[0][31:0]) < 655)) begin
                    tst[ti] <= P_NONE;
                    bs <= B_T6;
                end
                else run(15, 0, 0, 0, B_T4);
            end
            B_T4: begin
                ra[0] <= 17; ra[1] <= 18; ra[2] <= 19;
                rn <= 3; ri <= 0; bret <= B_T7;
                bs <= B_RR0;
            end
            B_T7: begin                       // the point, clamped first
                tqx <= cl8(rv[0][31:0]); tqy <= cl8(rv[1][31:0]); tqz <= cl8(rv[2][31:0]);
                tq_ok <= rv[0][32] && rv[1][32] && rv[2][32];
                bs <= B_T5;
            end
            B_T5: begin
                if (tq_ok) begin
                    nwe <= 1;
                    nwa <= {4'd0, 8'd230 + ti};
                    nwd <= {tqx, tqy, tqz};
                    if (inbox(tqx) && inbox(tqy) && inboxz(tqz)) begin
                        tst[ti] <= P_POINT;
                        if (!fp_ok) begin
                            fp_ok <= 1;
                            fpx <= tqx; fpy <= tqy; fpz <= tqz;
                        end
                    end
                    else tst[ti] <= P_NONE;
                end
                else tst[ti] <= P_NONE;
                bs <= B_T6;
            end
            B_T6: begin
                ti <= ti + 1;
                if (ic + 1 < np) ic <= ic + 1;
                else if (ib + 2 < np) begin
                    ib <= ib + 1;
                    ic <= ib + 2;
                end
                else begin
                    ia <= ia + 1;
                    ib <= ia + 2;
                    ic <= ia + 3;
                end
                bs <= B_T0;
            end

            default: bs <= B_IDLE;
        endcase
    end

    // frame renderer
    reg [7:0] fyaw = 0, fpitch = 0;
    wire signed [11:0] o_sx, o_sy;
    wire signed [15:0] o_x1, o_y2, o_z2;
    reg signed [15:0] px = 0, py = 0, pz = 0;
    // the four sines for this frame, looked up once at the start
    reg signed [15:0] sine [0:255];
    initial $readmemh("sine.mem", sine);
    reg [7:0] sa = 0;
    reg signed [15:0] sq = 0;
    always @ (posedge clk) sq <= sine[sa];
    reg signed [15:0] s_cy = 16384, s_sy = 0, s_cp = 16384, s_sp = 0;

    Project3D p3d (.clk(clk), .scale(fscale), .x(px), .y(py), .z(pz),
                    .sx(o_sx), .sy(o_sy), .x1o(o_x1), .y2o(o_y2), .z2o(o_z2),
                    .cy(s_cy), .syw(s_sy), .cp(s_cp), .sp(s_sp));

    // the point to project is worked out from pmode and its number qc (0-3 corners, 4 normal)
    localparam PM_GRID = 0, PM_SURF = 1, PM_PLANE = 2, PM_AXIS = 3, PM_LINE = 4, PM_POINT = 5, PM_LETTER = 6, PM_TICK = 7;
    reg [2:0] pmode = 0;
    reg signed [15:0] ptx, pty, ptz;
    reg signed [15:0] ptrx = 0, ptry = 0, ptrz = 0;
    reg signed [15:0] pu, pv, pt, pP, pQ;
    reg signed [11:0] rsx [0:4], rsy [0:4];
    reg signed [15:0] rd [0:4];
    reg signed [15:0] nx1 = 0, ny2 = 0, nz2 = 0;      // the turned normal (point 4)
    reg [2:0] qn = 0;
    reg [3:0] qc = 0;

    localparam R_IDLE = 0, R_PROJ = 1, R_DRAW = 2, R_DRAWW = 3, R_Q0 = 4, R_Q1 = 5,
               R_CLR = 6, R_GRID = 7, R_GRID2 = 8, R_GRID3 = 9,
               R_SS = 10, R_SQ0 = 11, R_SQ1 = 12, R_SQ2 = 13, R_SQ3 = 14, R_SQ4 = 15, R_SQ5 = 16,
               R_SQ6 = 17, R_SH0 = 18, R_SH1 = 19, R_T1 = 20, R_T2 = 21, R_SNEXT = 22,
               R_AX = 23, R_AX2 = 24, R_L0 = 25, R_L1 = 26, R_L2 = 27, R_L3 = 28,
               R_PT = 29, R_PT2 = 30, R_LET = 31, R_LET2 = 32, R_TXT = 33, R_TXT2 = 34,
               R_FLIP = 35, R_TR0 = 36, R_TR1 = 37, R_TR2 = 38, R_TR3 = 39, R_TR4 = 40, R_MSG = 41,
               R_PLN = 42, R_TR5 = 43, R_MUL = 44, R_SH2 = 45, R_L4 = 46, R_TR6 = 47, R_FMT = 48, R_FMT2 = 49, R_CLR2 = 50, R_SN = 51, R_LR = 52, R_PTR = 53, R_SH3 = 54,
               R_TK = 55, R_TK2 = 56, R_N1 = 57, R_N2 = 58, R_FMT3 = 59, R_LP0 = 60, R_LP1 = 61, R_LBG = 62,
               R_RG0 = 63, R_RG1 = 64, R_RG2 = 65, R_RG3 = 66, R_RG4 = 67, R_RG5 = 68, R_PC1 = 69;
    reg [6:0] rs = R_IDLE, rret = R_IDLE, rret2 = R_IDLE;

    // the view for this frame: the axes go through the world origin, at box -m
    reg signed [7:0] fmx = 0, fmy = 0, fmz = 0;
    reg [2:0] flv = 2;
    reg fprev = 0;                       // this frame is the menu preview: slot 7 only, no text
    wire signed [15:0] ox = -$signed({fmx, 8'd0}), oy = -$signed({fmy, 8'd0}), oz = -$signed({fmz, 8'd0});
    // an axis is drawn when the origin is near enough to the box
    wire [2:0] axv = {fmx >= -10 && fmx <= 10 && fmy >= -10 && fmy <= 10,
                      fmx >= -10 && fmx <= 10 && fmz >= -7 && fmz <= 7,
                      fmy >= -10 && fmy <= 10 && fmz >= -7 && fmz <= 7};
    reg signed [4:0] tk = 0;             // tick mark position along the axis, box units
    wire signed [15:0] tk16 = {{3{tk[4]}}, tk, 8'd0};

    reg [3:0] rsl = 3;                   // slot being drawn
    reg [3:0] ri_ = 0, rj = 0;
    reg [2:0] rk = 0;
    reg signed [15:0] zc0 = 0, zc1 = 0, zc2 = 0, zc3 = 0;
    reg rpl = 0;                         // drawing a plane (its corners are at 200-203)
    reg rsh = 0;                         // which sheet of a quadric
    reg [2:0] zr = 0;                    // corners that are real points (not rim)
    // shapes stop at +-5 in x and y but +-4 in z
    assign d_klim = ((rpl ? paxis[rsl] : saxis[rsl]) == 2) ? 16'sd1024 : 16'sd1280;
    reg signed [15:0] wp0x = 0, wp0y = 0, wp0z = 0, wux = 0, wuy = 0, wuz = 0, wpx = 0, wpy = 0, wpz = 0;
    reg ptw = 0;
    reg [3:0] zv = 0;
    reg [7:0] qcol = 0;
    reg [7:0] hue = 0;
    reg signed [31:0] sd = 0;
    reg signed [6:0] lk = 0;             // line sample - 32
    reg prev_in = 0;
    reg signed [11:0] prev_sx = 0, prev_sy = 0;
    reg signed [15:0] prev_d = 0;
    reg signed [15:0] lpx = 0, lpy = 0, lpz = 0;
    reg [4:0] tchar_i = 0;
    // where the axis letter goes: the tip, or where the axis leaves the screen (found by halving
    // between the origin, on screen, and the tip, off it)
    reg signed [11:0] lx = 0, ly = 0, lix = 0, liy = 0, lox = 0, loy = 0;
    reg [2:0] lit = 0;
    function lon(input signed [11:0] x, input signed [11:0] y);      // the letter fits on screen
        lon = x >= 2 && x <= 93 && y >= 3 && y <= 51;
    endfunction
    wire signed [11:0] lmx = (lix + lox) >>> 1, lmy = (liy + loy) >>> 1;

    wire [1:0] pc = qc[1:0];
    wire signed [15:0] zcc = (pc == 0) ? zc0 : (pc == 1) ? zc1 : (pc == 2) ? zc2 : zc3;
    always @ (*) begin
        pu = gg13(ri_ + ((pc == 1 || pc == 2) ? 4'd1 : 4'd0));
        pv = (saxis[rsl] == 2) ? gg13(rj + ((pc >= 2) ? 4'd1 : 4'd0)) : gz13(rj + ((pc >= 2) ? 4'd1 : 4'd0));
        pP = (pc == 1 || pc == 2) ? 16'sd1280 : -16'sd1280;
        pQ = (paxis[rsl] == 2) ? ((pc >= 2) ? 16'sd1280 : -16'sd1280) : ((pc >= 2) ? 16'sd1024 : -16'sd1024);
        ptx = 0; pty = 0; ptz = 0;
        case (pmode)
            PM_GRID: begin
                ptx = (pc == 0 || pc == 1) ? gg(rk) : pc[0] ? 16'sd2304 : -16'sd2304;
                pty = (pc == 0 || pc == 1) ? (pc[0] ? 16'sd2304 : -16'sd2304) : gg(rk);
                ptz = -16'sd1024;
            end
            PM_SURF: begin
                if (qc[2]) begin ptx = nq[47:32]; pty = nq[31:16]; ptz = nq[15:0]; end
                else case (saxis[rsl])
                    2: begin ptx = pu; pty = pv; ptz = zcc; end
                    1: begin ptx = pu; pty = zcc; ptz = pv; end
                    default: begin ptx = zcc; pty = pu; ptz = pv; end
                endcase
            end
            PM_PLANE: begin
                if (qc[2]) begin ptx = nq[47:32]; pty = nq[31:16]; ptz = nq[15:0]; end
                else case (paxis[rsl])
                    0: begin ptx = zcc; pty = pP; ptz = pQ; end
                    1: begin ptx = pP; pty = zcc; ptz = pQ; end
                    default: begin ptx = pP; pty = pQ; ptz = zcc; end
                endcase
            end
            PM_AXIS: begin
                ptx = (rk == 0) ? (pc[0] ? 16'sd2560 : -16'sd2560) : ox;
                pty = (rk == 1) ? (pc[0] ? 16'sd2560 : -16'sd2560) : oy;
                ptz = (rk == 2) ? (pc[0] ? 16'sd1792 : -16'sd1792) : oz;    // z shorter: the screen is wide, not tall
            end
            PM_LINE: begin ptx = lpx; pty = lpy; ptz = lpz; end
            PM_POINT: begin ptx = wpx; pty = wpy; ptz = wpz; end
            PM_LETTER: begin                 // 0: the tip, 1: the origin (to see which way the axis runs)
                ptx = (rk == 0 && pc == 0) ? 16'sd2765 : ox;
                pty = (rk == 1 && pc == 0) ? 16'sd2765 : oy;
                ptz = (rk == 2 && pc == 0) ? 16'sd1997 : oz;
            end
            default: begin
                ptx = (rk == 0) ? tk16 : ox;
                pty = (rk == 1) ? tk16 : oy;
                ptz = (rk == 2) ? tk16 : oz;
            end
        endcase
    end
    // k (the clip value) at each corner of the square being drawn
    wire signed [15:0] kv0 = zc0, kv1 = zc1, kv2 = zc2, kv3 = zc3;

    reg [2:0] pi_r = 0;
    reg signed [15:0] mv0 = 0, mv1 = 0, mv2 = 0;
    wire pst_same = (npairs > 0 && pst[0] == P_SAME) || (npairs > 1 && pst[1] == P_SAME) ||
                    (npairs > 2 && pst[2] == P_SAME) || (npairs > 3 && pst[3] == P_SAME) ||
                    (npairs > 4 && pst[4] == P_SAME) || (npairs > 5 && pst[5] == P_SAME);
    wire pst_par = (npairs > 0 && pst[0] == P_PAR) || (npairs > 1 && pst[1] == P_PAR) ||
                   (npairs > 2 && pst[2] == P_PAR) || (npairs > 3 && pst[3] == P_PAR) ||
                   (npairs > 4 && pst[4] == P_PAR) || (npairs > 5 && pst[5] == P_PAR);
    // bottom line
    reg [6:0] msg [0:15];
    reg [4:0] msg_len = 0;
    reg [1:0] fi = 0;
    reg tr_on = 0;
    reg signed [15:0] trx = 0, try_ = 0, trz = 0;
    reg signed [31:0] rq = 0;            // 2^32 / scale
    reg [11:0] rq_scale = 0;
    reg signed [31:0] ux1 = 0, uz2 = 0, uy1 = 0;
    wire signed [31:0] rqv = rq;
    reg signed [15:0] zd = 0;

    wire [31:0] sdabs = sd[31] ? -sd : sd;
    reg [31:0] sda = 0;                  // |n . light|, kept a clock before the shade
    wire [31:0] sraw = 32'd7 + (sda >> 11);  // shade 7-15: no face too dark to see
    wire [3:0] shade = (sraw > 15) ? 4'd15 : sraw[3:0];

    function [7:0] m13(input [3:0] v);
        m13 = (v << 3) + (v << 2) + v;
    endfunction
    function [7:0] m12(input [3:0] v);
        m12 = (v << 3) + (v << 2);
    endfunction

    function [6:0] dig(input [3:0] t);   // 0-9 -> '0'-'9'
        dig = 7'd48 + t;
    endfunction

    // one shared multiplier for the renderer: up to 4 products a batch (mA x mB -> mR)
    reg signed [31:0] mA [0:3], mB [0:3];
    reg signed [47:0] mR [0:3];        // every product used fits in 48 bits
    reg signed [31:0] mula = 0, mulb = 0;
    reg signed [63:0] mulp1 = 0, mulp2 = 0;
    reg [2:0] mn = 0;
    reg [3:0] mcn = 0;
    reg [6:0] mret = 0;
    always @ (posedge clk) begin
        mulp1 <= mula * mulb;
        mulp2 <= mulp1;
    end
    task mul(input [2:0] cnt, input [6:0] back);
        begin
            mn <= cnt;
            mcn <= 0;
            mret <= back;
            rs <= R_MUL;
        end
    endtask

    // a box value on axis a as world text, 4 characters: " 1.4", "-0.4", "  12", "-140".
    // World in tenths = (m * 256 + q) * u10 / 256, rounded; then decimal digits by subtraction.
    reg [6:0] nret = 0;
    // corner rows, drawn right to left from the screen edge, each character on a white cell
    reg signed [11:0] cx = 0, cy = 0;
    reg [2:0] cj = 0;
    reg [1:0] ck = 0;
    reg [6:0] pch = 0, pret = 0;
    reg nneg = 0, nsmall = 0, nzero = 0;
    reg [13:0] nx = 0;
    reg [1:0] npl = 0;
    reg [3:0] nd3 = 0, nd2 = 0, nd1 = 0, nd0 = 0;
    wire signed [39:0] nv = (mR[0] + 48'sd128) >>> 8;
    wire [39:0] nab = nv[39] ? -nv : nv;
    wire [13:0] npw = (npl == 3) ? 14'd1000 : (npl == 2) ? 14'd100 : 14'd10;
    wire [6:0] nsg = (nneg && !nzero) ? "-" : " ";
    wire [6:0] nc0 = nsmall ? nsg : (nd3 == 0) ? " " : nsg;
    wire [6:0] nc1 = nsmall ? dig(nd1) : (nd3 == 0) ? nsg : dig(nd3);
    wire [6:0] nc2 = nsmall ? "." : dig(nd2);
    wire [6:0] nc3 = nsmall ? dig(nd0) : dig(nd1);
    // the corner rows keep a number's characters except spaces and a ".0" ending
    wire [6:0] ncj = (cj == 1) ? nc0 : (cj == 2) ? nc1 : (cj == 3) ? nc2 : nc3;    // character cj - 1
    wire keep = ncj != " " && !(nsmall && nd0 == 0 && cj >= 3);
    task fmt(input signed [15:0] q, input [1:0] a, input [6:0] back);
        begin
            mA[0] <= $signed({(a == 0) ? fmx : (a == 1) ? fmy : fmz, 8'd0}) + q;
            mB[0] <= u10(flv);
            nret <= back;
            mul(1, R_N1);
        end
    endtask

    task putc(input [6:0] ch, input [6:0] back);
        begin
            pch <= ch;
            pret <= back;
            d_cmd <= 4; d_col <= BG;
            d_x0 <= cx - 1; d_y0 <= cy - 1; d_x1 <= cx + 5; d_y1 <= cy + 7;
            draw(R_PC1);
        end
    endtask

    task proj(input [2:0] cnt, input [6:0] back);
        begin
            qn <= cnt;
            qc <= 0;
            rret <= back;
            rs <= R_PROJ;
        end
    endtask
    task draw(input [6:0] back);
        begin
            d_go <= 1;
            rret2 <= back;
            rs <= R_DRAWW;
        end
    endtask

    wire signed [31:0] lk32 = lk;
    wire signed [31:0] lt = (lk32 <<< 6) + (lk32 <<< 2) + (lk32 <<< 1);   // lk * 70: sample position along the line, Q8.8
    wire in_box = (lpx >= -1280 && lpx <= 1280 && lpy >= -1280 && lpy <= 1280 && lpz >= -1024 && lpz <= 1024);
    reg inb = 0;                         // in_box, kept so the draw decision does not wait on the compares

    always @ (posedge clk) begin
        d_go <= 0;
        case (rs)
            R_IDLE: if ((active || preview) && tick && !building && dirty[7:3] == 0 && !vchg) begin
                fprev <= preview;
                fyaw <= preview ? pyaw : yaw;
                fpitch <= preview ? 8'd40 : pitch;
                fscale <= scale;
                fmx <= preview ? 8'sd0 : mx; fmy <= preview ? 8'sd0 : my; fmz <= preview ? 8'sd0 : mz;
                flv <= preview ? 3'd2 : lv;
                rdraw <= 1;
                rk <= 0;
                rs <= R_SN;
            end
            R_SN: begin                       // sines: cos yaw, sin yaw, cos pitch, sin pitch
                case (rk)                     // (each read arrives one clock after its address)
                    0: sa <= fyaw + 8'd64;
                    1: sa <= fyaw;
                    2: begin sa <= fpitch + 8'd64; s_cy <= sq; end
                    3: begin sa <= fpitch; s_sy <= sq; end
                    4: s_cp <= sq;
                    default: s_sp <= sq;
                endcase
                rk <= rk + 1;
                if (rk == 5) rs <= R_Q0;
            end

            // shared: project qn points (qx/qy/qz)
            R_PROJ: begin
                // point qc is picked this clock (ptr), fed in next clock, out 6 clocks after that
                ptrx <= ptx; ptry <= pty; ptrz <= ptz;
                if (qc >= 1 && qc - 1 < qn) begin
                    px <= ptrx;
                    py <= ptry;
                    pz <= ptrz;
                end
                if (qc >= 7 && qc - 7 < qn) begin
                    rsx[qc - 7] <= o_sx; rsy[qc - 7] <= o_sy; rd[qc - 7] <= o_y2;
                    if (qc == 11) begin nx1 <= o_x1; ny2 <= o_y2; nz2 <= o_z2; end
                end
                if (qc == qn + 6) rs <= rret;
                qc <= qc + 1;
            end
            R_DRAWW: if (!d_busy && !d_go) rs <= rret2;
            R_MUL: begin
                if (mcn < mn) begin
                    mula <= mA[mcn[1:0]];
                    mulb <= mB[mcn[1:0]];
                end
                if (mcn >= 3 && mcn - 3 < mn) mR[mcn - 3] <= mulp2;
                if (mcn == mn + 2) rs <= mret;
                mcn <= mcn + 1;
            end

            // 2^32 / scale for the trace, when the zoom changed
            R_Q0: begin
                drawing <= 1;
                if (rq_scale != fscale) begin
                    rqp <= 1;
                    raux_go <= 1;
                    rs <= R_Q1;
                end
                else rs <= R_MSG;
            end
            R_Q1: begin
                raux_go <= 0;
                if (aux_done) begin
                    rq <= aux_r0;
                    rq_scale <= fscale;
                    rqp <= 0;
                    rs <= R_MSG;
                end
            end

            // bottom line text
            R_MSG: begin
                if (fprev) msg_len <= 0;
                else if (tr_on || fp_ok) begin
                    msg_len <= 15;
                    msg[0] <= "x"; msg[5] <= "y"; msg[10] <= "z";
                    msg[15] <= " ";
                end
                else if (pst_same) begin
                    msg_len <= 10;
                    msg[0] <= "s"; msg[1] <= "a"; msg[2] <= "m"; msg[3] <= "e"; msg[4] <= " ";
                    msg[5] <= "p"; msg[6] <= "l"; msg[7] <= "a"; msg[8] <= "n"; msg[9] <= "e";
                end
                else if (pst_par) begin
                    msg_len <= 8;
                    msg[0] <= "p"; msg[1] <= "a"; msg[2] <= "r"; msg[3] <= "a"; msg[4] <= "l";
                    msg[5] <= "l"; msg[6] <= "e"; msg[7] <= "l";
                end
                else msg_len <= 0;
                // numbers: from the trace, else the first point
                if (tr_on) begin
                    mv0 <= trx; mv1 <= try_; mv2 <= trz;
                end
                else begin
                    mv0 <= fpx; mv1 <= fpy; mv2 <= fpz;
                end
                rs <= R_CLR;
            end

            R_CLR: begin
                fi <= 0;
                rs <= (msg_len == 15) ? R_FMT : R_CLR2;
            end
            R_FMT: fmt(fi == 0 ? mv0 : fi == 1 ? mv1 : mv2, fi, R_FMT3);     // numbers into the text
            R_FMT3: begin
                case (fi)
                    0: begin msg[1] <= nc0; msg[2] <= nc1; msg[3] <= nc2; msg[4] <= nc3; end
                    1: begin msg[6] <= nc0; msg[7] <= nc1; msg[8] <= nc2; msg[9] <= nc3; end
                    default: begin msg[11] <= nc0; msg[12] <= nc1; msg[13] <= nc2; msg[14] <= nc3; end
                endcase
                fi <= fi + 1;
                rs <= (fi == 2) ? R_CLR2 : R_FMT;
            end
            R_N1: begin                       // world value: sign, and the number to turn into digits
                nneg <= nv < 0;
                nsmall <= nab < 100;
                nzero <= nab == 0;
                nx <= (nab < 100) ? nab[13:0] : (nab + 5 > 9999) ? 14'd9999 : nab[13:0] + 14'd5;
                nd3 <= 0; nd2 <= 0; nd1 <= 0;
                npl <= 3;
                rs <= R_N2;
            end
            R_N2: begin                       // thousands, hundreds, tens by subtraction, then ones
                if (npl == 0) begin
                    nd0 <= nx[3:0];
                    rs <= nret;
                end
                else if (nx >= npw) begin
                    nx <= nx - npw;
                    case (npl)
                        3: nd3 <= nd3 + 1;
                        2: nd2 <= nd2 + 1;
                        default: nd1 <= nd1 + 1;
                    endcase
                end
                else npl <= npl - 1;
            end
            R_CLR2: begin
                d_cmd <= 0; d_col <= BG; d_depth <= 1; d_clip <= 0;
                rk <= 0;
                draw(R_GRID);
            end

            // floor grid: 14 lines at z = -4
            R_GRID: begin
                if (rk == 7) begin
                    rsl <= fprev ? 7 : 3;
                    rs <= R_SS;
                end
                else begin
                    pmode <= PM_GRID;
                    proj(4, R_GRID2);
                end
            end
            R_GRID2: begin
                d_cmd <= 2; d_col <= GRID; d_depth <= 1; d_clip <= 0;
                d_x0 <= rsx[0]; d_y0 <= rsy[0]; d_x1 <= rsx[1]; d_y1 <= rsy[1];
                d_d0 <= rd[0]; d_d1 <= rd[1];
                draw(R_GRID3);
            end
            R_GRID3: begin
                d_cmd <= 2; d_col <= GRID; d_depth <= 1; d_clip <= 0;
                d_x0 <= rsx[2]; d_y0 <= rsy[2]; d_x1 <= rsx[3]; d_y1 <= rsy[3];
                d_d0 <= rd[2]; d_d1 <= rd[3];
                rk <= rk + 1;
                draw(R_GRID);
            end

            // surfaces and planes, slot by slot
            R_SS: begin
                ri_ <= 0; rj <= 0;
                // orange, teal, magenta, yellow: apart from each other and from the axis colours
                hue <= (rsl == 4) ? 8'd7 : (rsl == 5) ? 8'd9 : (rsl == 6) ? 8'd8 : 8'd2;
                rpl <= (kind[rsl] == PLANE);
                rsh <= 0;
                if (kind[rsl] != NONE) rs <= R_SQ0;
                else rs <= R_SNEXT;
            end
            // the four corner values (a plane's are at 200-203) and the normal
            R_SQ0: begin za_r <= {rsh, rsl[2:0] - 3'd3, rpl ? 8'd200 : m13(rj) + ri_};
                         na <= {rsh, rsl[2:0] - 3'd3, rpl ? 8'd200 : m12(rj) + ri_}; rs <= R_SQ1; end
            R_SQ1: begin za_r <= {rsh, rsl[2:0] - 3'd3, rpl ? 8'd201 : m13(rj) + ri_ + 8'd1}; rs <= R_SQ2; end
            R_SQ2: begin zc0 <= zq[15:0]; zv[0] <= zq[16] | zq[17]; zr[0] <= zq[16]; za_r <= {rsh, rsl[2:0] - 3'd3, rpl ? 8'd202 : m13(rj) + ri_ + 8'd14}; rs <= R_SQ3; end
            R_SQ3: begin zc1 <= zq[15:0]; zv[1] <= zq[16] | zq[17]; zr[1] <= zq[16]; za_r <= {rsh, rsl[2:0] - 3'd3, rpl ? 8'd203 : m13(rj) + ri_ + 8'd13}; rs <= R_SQ4; end
            R_SQ4: begin zc2 <= zq[15:0]; zv[2] <= zq[16] | zq[17]; zr[2] <= zq[16]; rs <= R_SQ5; end
            R_SQ5: begin                      // every corner usable and one real (see B_N5)
                zc3 <= zq[15:0]; zv[3] <= zq[16] | zq[17];
                if (zv[2:0] == 3'b111 && (zq[16] || zq[17]) && (zr != 0 || zq[16])) begin
                    pmode <= rpl ? PM_PLANE : PM_SURF;
                    proj(5, R_SH0);
                end
                else rs <= R_SQ6;
            end
            R_SQ6: begin        // next square
                if (ri_ == 11) begin
                    ri_ <= 0;
                    if (rj == 11) begin
                        rj <= 0;
                        if (kind[rsl] == QUAD && !rsh) begin
                            rsh <= 1;
                            rs <= R_SQ0;
                        end
                        else rs <= R_SNEXT;
                    end
                    else begin
                        rj <= rj + 1;
                        rs <= R_SQ0;
                    end
                end
                else begin
                    ri_ <= ri_ + 1;
                    rs <= R_SQ0;
                end
            end
            R_SH0: begin        // shade from the turned normal: n . light
                mA[0] <= nx1; mB[0] <= LX;
                mA[1] <= ny2; mB[1] <= LY;
                mA[2] <= nz2; mB[2] <= LZ;
                mul(3, R_SH2);
            end
            R_SH2: begin
                sd <= (mR[0] + mR[1] + mR[2]) >>> 14;
                rs <= R_SH1;
            end
            R_SH1: begin
                sda <= sdabs;
                rs <= R_SH3;
            end
            R_SH3: begin
                qcol <= {hue[3:0], shade};
                rs <= R_T1;
            end
            R_T1: begin
                d_cmd <= 3; d_col <= qcol; d_depth <= 1; d_clip <= 1;
                d_x0 <= rsx[0]; d_y0 <= rsy[0]; d_x1 <= rsx[1]; d_y1 <= rsy[1]; d_x2 <= rsx[2]; d_y2 <= rsy[2];
                d_d0 <= rd[0]; d_d1 <= rd[1]; d_d2 <= rd[2];
                d_k0 <= kv0; d_k1 <= kv1; d_k2 <= kv2;
                draw(R_T2);
            end
            R_T2: begin
                d_cmd <= 3; d_col <= qcol; d_depth <= 1; d_clip <= 1;
                d_x0 <= rsx[0]; d_y0 <= rsy[0]; d_x1 <= rsx[2]; d_y1 <= rsy[2]; d_x2 <= rsx[3]; d_y2 <= rsy[3];
                d_d0 <= rd[0]; d_d1 <= rd[2]; d_d2 <= rd[3];
                d_k0 <= kv0; d_k1 <= kv2; d_k2 <= kv3;
                draw(kind[rsl] == PLANE ? R_SNEXT : R_SQ6);
            end
            R_SNEXT: begin
                if (rsl == 6 || fprev) begin
                    rk <= 0;
                    rs <= R_AX;
                end
                else begin
                    rsl <= rsl + 1;
                    rs <= R_SS;
                end
            end

            // axes
            R_AX: begin
                if (rk == 3) begin
                    rk <= 0;
                    tk <= -10;
                    rs <= R_TK;
                end
                else if (!axv[rk]) rk <= rk + 1;
                else begin
                    pmode <= PM_AXIS;
                    proj(2, R_AX2);
                end
            end

            // tick marks: one per box unit along each axis, none at the origin
            R_TK: begin
                if (rk == 3) begin
                    pi_r <= 0;
                    rs <= R_L0;
                end
                else if (!axv[rk] || tk > ((rk == 2) ? 5'sd7 : 5'sd10)) begin
                    rk <= rk + 1;
                    tk <= (rk == 1) ? -5'sd7 : -5'sd10;
                end
                else if (tk == -((rk == 0) ? fmx : (rk == 1) ? fmy : fmz)) tk <= tk + 1;
                else begin
                    pmode <= PM_TICK;
                    proj(1, R_TK2);
                end
            end
            R_TK2: begin                      // 3 pixels across the axis (upright, or flat for z)
                d_cmd <= 2; d_depth <= 1; d_clip <= 0;
                d_col <= (rk == 0) ? 8'h3C : (rk == 1) ? 8'h4C : 8'h5C;
                d_x0 <= (rk == 2) ? rsx[0] - 1 : rsx[0]; d_y0 <= (rk == 2) ? rsy[0] : rsy[0] - 1;
                d_x1 <= (rk == 2) ? rsx[0] + 1 : rsx[0]; d_y1 <= (rk == 2) ? rsy[0] : rsy[0] + 1;
                d_d0 <= rd[0] - 32; d_d1 <= rd[0] - 32;
                tk <= tk + 1;
                draw(R_TK);
            end
            R_AX2: begin
                d_cmd <= 2; d_depth <= 1; d_clip <= 0;
                d_col <= (rk == 0) ? 8'h3C : (rk == 1) ? 8'h4C : 8'h5C;
                d_x0 <= rsx[0]; d_y0 <= rsy[0]; d_x1 <= rsx[1]; d_y1 <= rsy[1];
                d_d0 <= rd[0] - 32; d_d1 <= rd[1] - 32;
                rk <= rk + 1;
                draw(R_AX);
            end

            // intersection lines: 65 samples along each, joined while inside the box
            R_L0: begin
                if (pi_r >= npairs || !show_int || fprev) begin
                    rk <= 0;
                    rs <= R_PT;
                end
                else if (pst[pi_r] != P_LINE) pi_r <= pi_r + 1;
                else begin
                    na <= {4'd0, 8'd210 + {pi_r, 1'b0}};
                    lk <= -32;
                    prev_in <= 0;
                    rk <= 0;
                    rs <= R_LR;
                end
            end
            R_LR: begin                       // nmem: point on the line, then direction
                rk <= rk + 1;
                if (rk == 0) na <= {4'd0, 8'd211 + {pi_r, 1'b0}};
                if (rk == 1) begin wp0x <= nq[47:32]; wp0y <= nq[31:16]; wp0z <= nq[15:0]; end
                if (rk == 2) begin
                    wux <= nq[47:32]; wuy <= nq[31:16]; wuz <= nq[15:0];
                    rs <= R_L1;
                end
            end
            R_L1: begin
                mA[0] <= lt; mB[0] <= wux;
                mA[1] <= lt; mB[1] <= wuy;
                mA[2] <= lt; mB[2] <= wuz;
                mul(3, R_L4);
            end
            R_L4: begin
                lpx <= wp0x + (mR[0] >>> 14);
                lpy <= wp0y + (mR[1] >>> 14);
                lpz <= wp0z + (mR[2] >>> 14);
                rs <= R_L2;
            end
            R_L2: begin
                pmode <= PM_LINE;
                inb <= in_box;
                proj(1, R_L3);
            end
            R_L3: begin
                if (inb && prev_in) begin
                    d_cmd <= 2; d_col <= BLACK; d_depth <= 1; d_clip <= 0;
                    d_x0 <= prev_sx; d_y0 <= prev_sy; d_x1 <= rsx[0]; d_y1 <= rsy[0];
                    d_d0 <= prev_d - 96; d_d1 <= rd[0] - 96;
                    d_go <= 1;
                    rret2 <= R_L1;
                    rs <= R_DRAWW;
                end
                else rs <= R_L1;
                prev_in <= inb;
                prev_sx <= rsx[0]; prev_sy <= rsy[0]; prev_d <= rd[0];
                if (lk == 32) begin
                    pi_r <= pi_r + 1;
                    if (inb && prev_in) rret2 <= R_L0;
                    else rs <= R_L0;
                end
                lk <= lk + 1;
            end

            // the point where three planes meet
            R_PT: begin
                if (rk >= ntriples || !show_int || fprev) begin
                    rk <= 0;
                    rs <= R_LET;
                end
                else if (tst[rk] != P_POINT) rk <= rk + 1;
                else begin
                    na <= {4'd0, 8'd230 + rk};
                    rs <= R_PTR;
                    ptw <= 0;
                end
            end
            R_PTR: begin                      // nmem: the point
                ptw <= ptw + 1;
                if (ptw == 1) begin
                    wpx <= nq[47:32]; wpy <= nq[31:16]; wpz <= nq[15:0];
                    pmode <= PM_POINT;
                    proj(1, R_PT2);
                end
            end
            R_PT2: begin
                d_cmd <= 4; d_col <= POINT_COL;
                d_x0 <= rsx[0] - 1; d_y0 <= rsy[0] - 1; d_x1 <= rsx[0] + 1; d_y1 <= rsy[0] + 1;
                rk <= rk + 1;
                draw(R_PT);
            end

            // axis letters
            R_LET: begin
                if (rk == 3) begin
                    rk <= (show_rng && !fprev) ? 0 : 3;
                    rs <= R_RG0;
                end
                else if (!axv[rk]) rk <= rk + 1;
                else begin
                    pmode <= PM_LETTER;
                    proj(2, R_LP0);
                end
            end
            R_LP0: begin
                if (lon(rsx[0], rsy[0])) begin
                    lx <= rsx[0]; ly <= rsy[0];
                    rs <= R_LBG;
                end
                else if (lon(rsx[1], rsy[1])) begin
                    lix <= rsx[1]; liy <= rsy[1]; lox <= rsx[0]; loy <= rsy[0];
                    lit <= 0;
                    rs <= R_LP1;
                end
                else begin                    // origin off screen too: just keep it inside
                    lx <= (rsx[0] < 2) ? 12'sd2 : (rsx[0] > 93) ? 12'sd93 : rsx[0];
                    ly <= (rsy[0] < 3) ? 12'sd3 : (rsy[0] > 51) ? 12'sd51 : rsy[0];
                    rs <= R_LBG;
                end
            end
            R_LP1: begin
                if (lit == 7) begin
                    lx <= lix; ly <= liy;
                    rs <= R_LBG;
                end
                else begin
                    if (lon(lmx, lmy)) begin lix <= lmx; liy <= lmy; end
                    else begin lox <= lmx; loy <= lmy; end
                    lit <= lit + 1;
                end
            end
            R_LBG: begin                      // white box behind the letter
                d_cmd <= 4; d_col <= BG;
                d_x0 <= lx - 3; d_y0 <= ly - 4; d_x1 <= lx + 3; d_y1 <= ly + 4;
                draw(R_LET2);
            end
            R_LET2: begin
                d_cmd <= 5;
                d_col <= (rk == 0) ? 8'h3C : (rk == 1) ? 8'h4C : 8'h5C;
                d_ch <= (rk == 0) ? "x" : (rk == 1) ? "y" : "z";
                d_x0 <= lx - 2; d_y0 <= ly - 3;
                rk <= rk + 1;
                draw(R_LET);
            end
            // the range in view, top right: one row per axis, "lo<=x<=hi"
            R_RG0: begin
                if (rk == 3) begin
                    tchar_i <= 0;
                    if (msg_len != 0) begin
                        d_cmd <= 4; d_col <= BG;
                        d_x0 <= 0; d_y0 <= 55; d_x1 <= 95; d_y1 <= 63;
                        draw(R_TXT);
                    end
                    else rs <= R_FLIP;
                end
                else begin
                    cx <= 89;                 // 1 pixel in from the right and top, 1 between rows
                    cy <= 2 + (rk << 3) + (rk << 1);
                    fmt((rk == 2) ? 16'sd1024 : 16'sd1280, rk[1:0], R_RG1);
                end
            end
            R_RG1: begin cj <= 4; rs <= R_RG2; end
            R_RG2: begin                      // the top value, last character first
                if (cj == 0) begin
                    ck <= 0;
                    rs <= R_RG3;
                end
                else begin
                    cj <= cj - 1;
                    if (keep) putc(ncj, R_RG2);
                end
            end
            R_RG3: begin                      // <= letter <=
                if (ck == 3) fmt((rk == 2) ? -16'sd1024 : -16'sd1280, rk[1:0], R_RG4);
                else begin
                    ck <= ck + 1;
                    putc((ck != 1) ? 7'd127 : (rk == 0) ? "x" : (rk == 1) ? "y" : "z", R_RG3);
                end
            end
            R_RG4: begin cj <= 4; rs <= R_RG5; end
            R_RG5: begin                      // the bottom value, last character first
                if (cj == 0) begin
                    rk <= rk + 1;
                    rs <= R_RG0;
                end
                else begin
                    cj <= cj - 1;
                    if (keep) putc(ncj, R_RG5);
                end
            end
            R_PC1: begin
                d_cmd <= 5;
                d_col <= (rk == 0) ? 8'h3C : (rk == 1) ? 8'h4C : 8'h5C;
                d_ch <= pch;
                d_x0 <= cx; d_y0 <= cy;
                cx <= cx - 6;
                draw(pret);
            end

            // bottom text
            R_TXT: begin
                if (tchar_i >= msg_len) rs <= R_FLIP;
                else if (msg[tchar_i[3:0]] == " ") tchar_i <= tchar_i + 1;
                else begin
                    d_cmd <= 5; d_col <= BLACK;
                    d_ch <= msg[tchar_i[3:0]];
                    d_x0 <= 1 + (tchar_i << 2) + (tchar_i << 1); d_y0 <= 56;
                    tchar_i <= tchar_i + 1;
                    draw(R_TXT);
                end
            end

            R_FLIP: begin
                d_cmd <= 6;
                draw(R_TR0);
            end

            // trace: what is under the mouse, turned back into x, y, z
            R_TR0: begin
                z_raddr <= {m_y, 6'd0} + {1'b0, m_y, 5'd0} + m_x;
                rs <= R_TR1;
            end
            R_TR1: rs <= R_TR5;              // depth arrives in three clocks
            R_TR5: rs <= R_TR2;
            R_TR2: begin
                zd <= z_rdata;
                mA[0] <= $signed({1'b0, m_x}) - 32'sd48; mB[0] <= rqv;
                mA[1] <= 32'sd34 - $signed({1'b0, m_y}); mB[1] <= rqv;
                mul(2, R_TR6);
            end
            R_TR6: begin
                ux1 <= mR[0] >>> 16;
                uz2 <= mR[1] >>> 16;
                mA[0] <= zd;                   mB[0] <= s_cp;
                mA[1] <= mR[1] >>> 16;         mB[1] <= s_sp;
                mA[2] <= mR[1] >>> 16;         mB[2] <= s_cp;
                mA[3] <= zd;                   mB[3] <= s_sp;
                mul(4, R_TR3);
            end
            R_TR3: begin
                uy1 <= (mR[0] + mR[1]) >>> 14;
                trz <= (mR[2] - mR[3]) >>> 14;
                mA[0] <= ux1;                         mB[0] <= s_cy;
                mA[1] <= (mR[0] + mR[1]) >>> 14;      mB[1] <= s_sy;
                mA[2] <= (mR[0] + mR[1]) >>> 14;      mB[2] <= s_cy;
                mA[3] <= ux1;                         mB[3] <= s_sy;
                mul(4, R_TR4);
            end
            R_TR4: begin
                trx <= (mR[0] + mR[1]) >>> 14;
                try_ <= (mR[2] - mR[3]) >>> 14;
                tr_on <= m_in && !fprev && (zd < 16'sd32767);
                drawing <= 0;
                rdraw <= 0;
                rs <= R_IDLE;
            end

            default: rs <= R_IDLE;
        endcase
    end

    // grid helpers for the renderer
    function signed [15:0] gg(input [2:0] i);       // floor grid lines, Q8.8 (-9 to 9, past the surfaces)
        case (i)
            0: gg = -2304; 1: gg = -1536; 2: gg = -768; 3: gg = 0;
            4: gg = 768; 5: gg = 1536; default: gg = 2304;
        endcase
    endfunction
    function signed [15:0] gg13(input [3:0] i);     // surface grid x / y, Q8.8
        gg13 = gq(i) >>> 8;
    endfunction
    function signed [15:0] gz13(input [3:0] i);     // surface grid z, Q8.8
        gz13 = gz(i) >>> 8;
    endfunction


endmodule
