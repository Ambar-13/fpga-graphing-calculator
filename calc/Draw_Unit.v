`timescale 1ns / 1ps

// The one drawing unit for the right screen. Every mode sends it commands:
//   0 clear (colour, and the depth buffer if use_depth)   1 pixel      2 line (optional depth)
//   3 filled triangle (optional depth test, optional clip)  4 filled rectangle
//   5 character (5x7, from the font table)                  6 flip (show what was drawn)
// Depth: larger d = further away; a pixel is drawn only if nearer than what is there.
// Clip: k is interpolated across the triangle and pixels with |k| > klim are dropped
// (3D uses it to cut surfaces at the box walls). d and k are Q8.8.

module Draw_Unit (
    input clk,
    input go,
    input [2:0] cmd,
    output busy,
    input signed [11:0] x0, y0, x1, y1, x2, y2,
    input signed [15:0] d0, d1, d2,
    input signed [15:0] k0, k1, k2,
    input signed [15:0] klim,
    input [7:0] col,
    input [6:0] ch,
    input use_depth,
    input use_clip,

    output reg we = 0,
    output reg [12:0] wa = 0,
    output reg [7:0] wd = 0,
    output reg flip = 0,

    output reg [9:0] font_addr = 0,
    input [7:0] font_data,

    output reg div_go = 0,
    output reg signed [31:0] div_a = 0,
    output reg signed [31:0] div_b = 0,
    input div_done,
    input signed [31:0] div_q,
    input div_ok,

    input [12:0] zr_addr,           // depth read-back while idle (what is under the mouse)
    output signed [15:0] zr_data
);

    localparam IDLE = 0, CLR = 1, DRAIN = 2, CH0 = 3, CH1 = 4, CH2 = 5,
               L0 = 6, LDIV = 7, LSTEP = 8, R0 = 9,
               T0 = 10, T1 = 11, T2 = 12, T3 = 13, TDIV = 14, G1 = 15, G2 = 16, G3 = 17,
               BMUL = 18, FILL = 19, L1 = 20;

    reg [4:0] state = IDLE;
    assign busy = (state != IDLE) || go;

    // copies of the command
    reg [2:0] c = 0;
    reg signed [11:0] ax = 0, ay = 0, bx = 0, by = 0, cx = 0, cy = 0;
    reg signed [15:0] da = 0, db = 0, dc = 0, ka = 0, kb = 0, kc = 0, kl = 0;
    reg [7:0] cl = 0;
    reg [6:0] chr_ = 0;
    reg dep = 0, clp = 0;

    // depth buffer
    reg [15:0] zb [0:6143];
    integer n;
    initial for (n = 0; n < 6144; n = n + 1) zb[n] = 16'h7FFF;
    reg [12:0] zra = 0;
    reg signed [15:0] zq = 0;
    assign zr_data = zq;
    reg zwe = 0;
    reg [12:0] zwa = 0;
    reg [15:0] zwd = 0;
    always @ (posedge clk) begin
        zq <= zb[zra];
        if (zwe) zb[zwa] <= zwd;
    end

    // pixel pipeline: p1 (depth being read) -> p2 (compare and write)
    reg p1 = 0, p2 = 0;
    reg [12:0] a1 = 0, a2 = 0;
    reg signed [23:0] dp1 = 0, dp2 = 0;      // depth and k are kept to 24 bits (saturated): the
    reg signed [23:0] kp1 = 0;               // tests against the 16-bit buffer and klim come out the same
    reg ok1 = 1, ok2 = 1;
    reg pv = 0;                                 // candidate from the loops this clock
    reg [12:0] pa = 0;
    reg signed [23:0] pd = 0, pk = 0;

    // ---------------- triangle setup ----------------
    reg signed [11:0] xmin = 0, xmax = 0, ymin = 0, ymax = 0, fx = 0, fy = 0;
    reg signed [11:0] lo01 = 0, lo2 = 0, hi01 = 0, hi2 = 0, ylo01 = 0, ylo2 = 0, yhi01 = 0, yhi2 = 0;
    reg signed [24:0] area = 0;
    reg signed [12:0] ea0 = 0, ea1 = 0, ea2 = 0, eb0 = 0, eb1 = 0, eb2 = 0;
    reg signed [26:0] e0 = 0, e1 = 0, e2 = 0, r0 = 0, r1 = 0, r2 = 0;
    reg signed [31:0] inv = 0;
    reg signed [55:0] ddx = 0, ddy = 0, dkx = 0, dky = 0, dz = 0, kz = 0, dzr = 0, kzr = 0;
    // products for the setup, a batch at a time: opa x opb -> DR, operands picked by phase and number
    reg signed [63:0] DR [0:7];
    reg [3:0] bn = 0, bc = 0;
    reg [4:0] bret = 0;
    reg [1:0] bph = 0;
    reg signed [39:0] opa;
    reg signed [31:0] opb;
    wire [2:0] bi = bc[2:0];
    wire signed [63:0] drd = DR[{bi[1:0], 1'b0}] - DR[{bi[1:0], 1'b1}];
    always @ (*) begin
        case (bph)
            0: case (bi)      // twice the area, then each edge at (xmin, ymin)
                0: begin opa = bx - ax;   opb = cy - ay; end
                1: begin opa = cx - ax;   opb = by - ay; end
                2: begin opa = xmin - ax; opb = by - ay; end
                3: begin opa = ymin - ay; opb = ax - bx; end
                4: begin opa = xmin - bx; opb = cy - by; end
                5: begin opa = ymin - by; opb = bx - cx; end
                6: begin opa = xmin - cx; opb = ay - cy; end
                default: begin opa = ymin - cy; opb = cx - ax; end
            endcase
            1: begin          // gradient numerators for depth (0-3) and clip (4-7)
                opa = bi[2] ? ((bi[1:0] == 0 || bi[1:0] == 3) ? kb - ka : kc - ka)
                            : ((bi[1:0] == 0 || bi[1:0] == 3) ? db - da : dc - da);
                case (bi[1:0])
                    0: opb = cy - ay;
                    1: opb = by - ay;
                    2: opb = bx - ax;
                    default: opb = cx - ax;
                endcase
            end
            2: begin          // numerator x (2^30 / area)
                opa = drd[39:0];
                opb = inv;
            end
            default: begin    // step x distance from the first corner
                opa = DR[bi[1:0]] >>> 22;
                opb = bi[0] ? ymin - ay : xmin - ax;
            end
        endcase
    end


    // one 40 x 32 multiplier for the setup, result 3 clocks later
    reg signed [39:0] ma = 0;
    reg signed [31:0] mb = 0;
    reg signed [71:0] mp = 0, mq = 0;
    always @ (posedge clk) begin
        mp <= ma * mb;
        mq <= mp;
    end

    task bmul(input [3:0] cnt, input [4:0] back);
        begin
            bn <= cnt;
            bc <= 0;
            bret <= back;
            state <= BMUL;
        end
    endtask

    function signed [23:0] sat24(input signed [55:0] v);
        sat24 = (v > 56'sd8388607) ? 24'sd8388607 : (v < -56'sd8388608) ? -24'sd8388608 : v[23:0];
    endfunction
    function signed [11:0] min2(input signed [11:0] p, input signed [11:0] q);
        min2 = (p < q) ? p : q;
    endfunction
    function signed [11:0] max2(input signed [11:0] p, input signed [11:0] q);
        max2 = (p > q) ? p : q;
    endfunction

    wire in_tri = (e0 >= 0 && e1 >= 0 && e2 >= 0) || (e0 <= 0 && e1 <= 0 && e2 <= 0);
    wire [12:0] faddr = {fy[5:0], 6'd0} + {1'b0, fy[5:0], 5'd0} + fx[6:0];      // fy * 96 + fx

    // ---------------- line ----------------
    reg signed [11:0] lx = 0, ly = 0;
    reg signed [12:0] ldx = 0, ldy = 0, err = 0;
    reg signed [1:0] lsx = 0, lsy = 0;
    reg signed [55:0] dl = 0, ddl = 0;
    wire signed [13:0] e2x = {err, 1'b0};
    wire l_on = (lx >= 0) && (lx < 96) && (ly >= 0) && (ly < 64);
    wire [12:0] laddr = {ly[5:0], 6'd0} + {1'b0, ly[5:0], 5'd0} + lx[6:0];

    // ---------------- char / clear ----------------
    reg [2:0] gc = 0, gr = 0;
    reg [12:0] ca = 0;

    always @ (posedge clk) begin
        we <= 0;
        zwe <= 0;
        flip <= 0;
        div_go <= 0;
        pv <= 0;

        // pixel pipeline
        p1 <= pv;
        a1 <= pa;
        dp1 <= pd;
        kp1 <= pk;
        zra <= (state == IDLE && !go && !pv && !p1 && !p2) ? zr_addr : pa;
        p2 <= p1 && (!clp || (kp1 >= -kl && kp1 <= kl));
        a2 <= a1;
        dp2 <= dp1;
        if (p2 && (!dep || dp2 < zq)) begin
            we <= 1;
            wa <= a2;
            wd <= cl;
            if (dep) begin
                zwe <= 1;
                zwa <= a2;
                zwd <= (dp2 < -24'sd32768) ? 16'h8000 : dp2[15:0];
            end
        end

        case (state)
            IDLE: if (go) begin
                c <= cmd;
                ax <= x0; ay <= y0; bx <= x1; by <= y1; cx <= x2; cy <= y2;
                da <= d0; db <= d1; dc <= d2;
                ka <= k0; kb <= k1; kc <= k2; kl <= klim;
                cl <= col;
                chr_ <= ch;
                dep <= use_depth && (cmd == 2 || cmd == 3);
                clp <= use_clip && (cmd == 3);
                case (cmd)
                    0: begin ca <= 0; dep <= use_depth; state <= CLR; end
                    1: state <= R0;          // a pixel is a 1 x 1 rectangle
                    2: state <= L0;
                    3: state <= T0;
                    4: state <= R0;
                    5: begin gc <= 0; state <= CH0; end
                    default: begin flip <= 1; state <= IDLE; end
                endcase
            end

            // ---- clear ----
            CLR: begin
                we <= 1; wa <= ca; wd <= cl;
                if (dep) begin zwe <= 1; zwa <= ca; zwd <= 16'h7FFF; end
                ca <= ca + 1;
                if (ca == 6143) state <= IDLE;
            end

            // ---- rectangle (and single pixel): clip, then scan ----
            R0: begin
                if (c == 1) begin
                    bx <= ax;
                    by <= ay;
                end
                state <= T1;     // reuse the triangle's clipping/scan states with "in_tri" forced on
            end

            // ---- character: 5 columns x 7 rows from the font ----
            CH0: begin
                font_addr <= {chr_, 2'd0} + chr_ + gc;
                gr <= 0;
                state <= CH1;
            end
            CH1: state <= CH2;   // font data next clock
            CH2: begin
                if (font_data[gr] && (ax + gc >= 0) && (ax + gc < 96) && (ay + gr >= 0) && (ay + gr < 64)) begin
                    pv <= 1;
                    pa <= {ay[5:0] + gr, 6'd0} + {1'b0, ay[5:0] + gr, 5'd0} + ax[6:0] + gc;
                end
                if (gr == 6) begin
                    if (gc == 4) state <= DRAIN;
                    else begin
                        gc <= gc + 1;
                        state <= CH0;
                    end
                end
                gr <= gr + 1;
            end

            // ---- line (Bresenham), depth stepped along it ----
            L0: begin
                lx <= ax; ly <= ay;
                ldx <= (bx > ax) ? bx - ax : ax - bx;
                ldy <= (by > ay) ? ay - by : by - ay;
                lsx <= (ax < bx) ? 2'sd1 : -2'sd1;
                lsy <= (ay < by) ? 2'sd1 : -2'sd1;
                dl <= {{40{da[15]}}, da} <<< 8;
                ddl <= 0;
                state <= L1;
            end
            L1: begin
                err <= ldx + ldy;
                if (dep && (ldx != 0 || ldy != 0)) begin
                    div_a <= db - da;
                    div_b <= ((ldx > -ldy) ? ldx : -ldy) <<< 8;      // steps = max(dx, dy)
                    div_go <= 1;
                    state <= LDIV;
                end
                else state <= LSTEP;
            end
            LDIV: if (div_done) begin
                ddl <= div_ok ? div_q : 0;
                state <= LSTEP;
            end
            LSTEP: begin
                if (l_on) begin
                    pv <= 1;
                    pa <= laddr;
                    pd <= sat24(dl >>> 8);
                end
                if (lx == bx && ly == by) state <= DRAIN;
                else begin
                    if (e2x >= ldy && e2x <= ldx) begin
                        err <= err + ldy + ldx; lx <= lx + lsx; ly <= ly + lsy;
                    end
                    else if (e2x >= ldy) begin
                        err <= err + ldy; lx <= lx + lsx;
                    end
                    else if (e2x <= ldx) begin
                        err <= err + ldx; ly <= ly + lsy;
                    end
                    dl <= dl + ddl;
                end
            end

            // ---- triangle ----
            T0: begin
                lo01 <= min2(ax, bx); hi01 <= max2(ax, bx);
                ylo01 <= min2(ay, by); yhi01 <= max2(ay, by);
                lo2 <= cx; hi2 <= cx; ylo2 <= cy; yhi2 <= cy;
                state <= T1;
            end
            T1: begin
                if (c == 3) begin
                    xmin <= max2(min2(lo01, lo2), 12'sd0);
                    xmax <= min2(max2(hi01, hi2), 12'sd95);
                    ymin <= max2(min2(ylo01, ylo2), 12'sd0);
                    ymax <= min2(max2(yhi01, yhi2), 12'sd63);
                end
                else begin
                    // rectangle / pixel: corners (ax, ay) - (bx, by)
                    xmin <= max2(ax, 12'sd0);
                    xmax <= min2(bx, 12'sd95);
                    ymin <= max2(ay, 12'sd0);
                    ymax <= min2(by, 12'sd63);
                end
                state <= T2;
            end
            T2: begin
                if (xmin > xmax || ymin > ymax) state <= IDLE;
                else if (c != 3) begin
                    e0 <= 0; e1 <= 0; e2 <= 0; r0 <= 0; r1 <= 0; r2 <= 0;
                    ea0 <= 0; ea1 <= 0; ea2 <= 0; eb0 <= 0; eb1 <= 0; eb2 <= 0;
                    fx <= xmin;
                    fy <= ymin;
                    dz <= 0; kz <= 0; dzr <= 0; kzr <= 0;
                    ddx <= 0; ddy <= 0; dkx <= 0; dky <= 0;
                    state <= FILL;
                end
                else begin
                    // twice the area, and each edge's value at (xmin, ymin):
                    // e = (x - xi)(yj - yi) - (y - yi)(xj - xi)
                    ea0 <= by - ay; eb0 <= ax - bx;
                    ea1 <= cy - by; eb1 <= bx - cx;
                    ea2 <= ay - cy; eb2 <= cx - ax;
                    bph <= 0;
                    bmul(8, T3);
                end
            end
            T3: begin
                area <= DR[0] - DR[1];
                r0 <= DR[2] + DR[3]; e0 <= DR[2] + DR[3];
                r1 <= DR[4] + DR[5]; e1 <= DR[4] + DR[5];
                r2 <= DR[6] + DR[7]; e2 <= DR[6] + DR[7];
                fx <= xmin;
                fy <= ymin;
                dz <= {{40{da[15]}}, da} <<< 8;
                kz <= {{40{ka[15]}}, ka} <<< 8;
                dzr <= {{40{da[15]}}, da} <<< 8;
                kzr <= {{40{ka[15]}}, ka} <<< 8;
                ddx <= 0; ddy <= 0; dkx <= 0; dky <= 0;
                if (DR[0] == DR[1]) state <= IDLE;               // no area
                else if (dep || clp) begin
                    div_a <= 32'sd16384;                          // 2^14 / area -> 2^30 / area
                    div_b <= DR[0] - DR[1];
                    div_go <= 1;
                    state <= TDIV;
                end
                else state <= FILL;
            end
            TDIV: if (div_done) begin
                inv <= div_q;
                // gradient numerators for depth (d) and clip (k)
                bph <= 1;
                bmul(8, G1);
            end
            G1: begin
                // per-pixel steps = numerator / area (times 2^30 / area, then >> 22)
                bph <= 2;
                bmul(4, G2);
            end
            G2: begin
                ddx <= DR[0] >>> 22;
                ddy <= DR[1] >>> 22;
                dkx <= DR[2] >>> 22;
                dky <= DR[3] >>> 22;
                // values at (xmin, ymin)
                bph <= 3;
                bmul(4, G3);
            end
            G3: begin
                dz <= ({{40{da[15]}}, da} <<< 8) + DR[0] + DR[1];
                kz <= ({{40{ka[15]}}, ka} <<< 8) + DR[2] + DR[3];
                dzr <= ({{40{da[15]}}, da} <<< 8) + DR[0] + DR[1];
                kzr <= ({{40{ka[15]}}, ka} <<< 8) + DR[2] + DR[3];
                state <= FILL;
            end

            // ---- batch of products through the one multiplier ----
            BMUL: begin
                if (bc < bn) begin
                    ma <= opa;
                    mb <= opb;
                end
                if (bc >= 3 && bc - 3 < bn) DR[bc - 3] <= mq[63:0];
                if (bc == bn + 2) state <= bret;
                bc <= bc + 1;
            end

            FILL: begin
                if (in_tri) begin
                    pv <= 1;
                    pa <= faddr;
                    pd <= sat24(dz >>> 8);
                    pk <= sat24(kz >>> 8);
                end
                if (fx == xmax) begin
                    if (fy == ymax) state <= DRAIN;
                    else begin
                        fx <= xmin;
                        fy <= fy + 1;
                        r0 <= r0 + eb0; r1 <= r1 + eb1; r2 <= r2 + eb2;
                        e0 <= r0 + eb0; e1 <= r1 + eb1; e2 <= r2 + eb2;
                        dzr <= dzr + ddy;
                        kzr <= kzr + dky;
                        dz <= dzr + ddy;
                        kz <= kzr + dky;
                    end
                end
                else begin
                    fx <= fx + 1;
                    e0 <= e0 + ea0; e1 <= e1 + ea1; e2 <= e2 + ea2;
                    dz <= dz + ddx;
                    kz <= kz + dkx;
                end
            end

            DRAIN: if (!pv && !p1 && !p2) state <= IDLE;

            default: state <= IDLE;
        endcase
    end

endmodule
