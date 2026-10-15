`timescale 1ns / 1ps

// Draws the 3D scene into a 96x64 frame buffer (8-bit colour index), solid and shaded.
// Per frame: clear, floor grid lines, project every quad, then fill the quads
// far to near (painter's algorithm) with a flat shade from a fixed light.
// Two buffers: we draw into one while the screen reads the other.

module Renderer3D (
    input clk,
    input start,                  // one pulse per frame
    input [7:0] yaw, pitch,
    input zoom,
    input [12:0] rd_addr,         // pixel the OLED wants
    output reg [7:0] rd_data,
    output busy
);

    `include "scene_size.vh"

    localparam signed [15:0] LX = -16'sd10240, LY = -16'sd8533, LZ = 16'sd10240;
    localparam BG = 8'hFF;                  // white
    localparam signed [15:0] TIP = 16'sd1741;   // 6.8 in Q8.8, where the axis letters go

    // scene ROMs
    reg [247:0] quads [0:NQUADS-1];   // 4 corners (x y z), normal (x y z), hue, flags (bit0 top, bit1 axis line)
    reg [103:0] lines [0:NLINES-1];   // 2 ends (x y z), colour
    initial begin
        $readmemh("quads.mem", quads);
        $readmemh("lines.mem", lines);
    end

    // frame buffers
    reg [7:0] fb [0:16383];           // {buffer, pixel}
    reg front = 0;
    reg we = 0;
    reg [12:0] wa = 0;
    reg [7:0] wd = 0;
    integer i;
    initial for (i = 0; i < 16384; i = i + 1) fb[i] = 0;

    always @ (posedge clk) begin
        if (we) fb[{~front, wa}] <= wd;
        rd_data <= fb[{front, rd_addr}];
    end

    // projection unit
    reg signed [15:0] px = 0, py = 0, pz = 0;
    wire signed [9:0] sx, sy;
    wire signed [15:0] rx, ry, rz;
    Project3D proj (.clk(clk), .yaw(yaw), .pitch(pitch), .zoom(zoom),
                    .x(px), .y(py), .z(pz), .sx(sx), .sy(sy), .x1o(rx), .y2o(ry), .z2o(rz));

    // per-quad results
    reg signed [9:0] qx [0:4*NQUADS-1];   // projected corners
    reg signed [9:0] qy [0:4*NQUADS-1];
    reg signed [17:0] qdepth [0:NQUADS-1];
    reg [7:0] qcol [0:NQUADS-1];
    reg [7:0] qrim [0:NQUADS-1];
    reg qtop [0:NQUADS-1];
    reg qline [0:NQUADS-1];
    reg [NQUADS-1:0] drawn = 0;

    // state
    localparam IDLE = 0, CLEAR = 1,
               GRID_GET = 2, GRID_A = 3, GRID_B = 4,
               QUAD_GET = 5, CORNER = 6, NORMAL = 7, SHADE = 8,
               NEXT = 9, PICK = 10, LOAD = 11,
               SETUP = 12, BOX = 13, EDGES = 14, EDGE_MUL = 15, EDGE_ADD = 16, FILL = 17, RIM = 18,
               LINE = 19, LSTEP = 20, LABEL = 21, GLYPH = 22;
    reg [4:0] state = IDLE;
    reg [4:0] after_line = IDLE;
    assign busy = (state != IDLE) || we;

    reg [3:0] wait_cnt = 0;
    reg below = 0;               // looking from under the floor: grid goes on top
    reg [5:0] li = 0;            // grid line
    reg [6:0] qi = 0;            // quad (up to 127)
    reg [2:0] k = 0;             // corner 0-3, 4 = normal
    reg [103:0] line_q;
    reg [247:0] quad_q;
    always @ (posedge clk) begin
        line_q <= lines[li];
        quad_q <= quads[qi];
    end

    // line drawing (Bresenham)
    reg signed [9:0] ax, ay, bx, by, lx, ly;
    reg signed [10:0] dx, dy, err;
    reg signed [1:0] stx, sty;
    reg [7:0] lcol;
    wire signed [11:0] err2 = {err, 1'b0};
    wire l_on = (lx >= 0) && (lx < 96) && (ly >= 0) && (ly < 64);

    // shading
    reg signed [17:0] depth_sum;
    reg signed [15:0] nx, ny, nz;
    reg signed [31:0] d1, d2, d3;
    wire signed [33:0] dot = d1 + d2 + d3;
    wire signed [19:0] dot14 = dot >>> 14;
    wire [19:0] dabs = dot14[19] ? -dot14 : dot14;
    wire [23:0] dscaled = dabs * 12;
    wire [5:0] shade_raw = 6'd4 + (dscaled >> 14);
    wire [3:0] shade = (shade_raw > 15) ? 4'd15 : shade_raw[3:0];
    wire [4:0] rim_raw = shade + 3;
    wire [3:0] rim = (rim_raw > 15) ? 4'd15 : rim_raw[3:0];

    // axis letters (5x5)
    reg [1:0] ai = 0;
    reg [4:0] gi = 0;                 // bit of the letter (0-24)
    reg [2:0] gc = 0, gr = 0;         // its column and row
    reg signed [9:0] gx, gy;
    reg [24:0] glyph;
    always @ (*) begin
        case (ai)
            0: glyph = 25'b10001_01010_00100_01010_10001;   // x
            1: glyph = 25'b10001_01010_00100_00100_00100;   // y
            default: glyph = 25'b11111_00010_00100_01000_11111;   // z
        endcase
    end
    wire glyph_on = glyph[24 - gi];
    wire signed [9:0] g_x = gx + gc, g_y = gy + gr;
    wire g_on = (g_x >= 0) && (g_x < 96) && (g_y >= 0) && (g_y < 64);

    // picking the farthest quad left
    reg [6:0] pj = 0, best = 0;
    reg found = 0;
    reg signed [17:0] best_depth = 0;

    // filling one quad
    reg signed [9:0] cx0, cy0, cx1, cy1, cx2, cy2, cx3, cy3;
    reg signed [9:0] xmin, xmax, ymin, ymax, fx, fy;
    reg signed [9:0] xlo01, xlo23, xhi01, xhi23, ylo01, ylo23, yhi01, yhi23;
    reg signed [10:0] ea0, ea1, ea2, ea3, eb0, eb1, eb2, eb3;   // per x / per y steps
    reg signed [20:0] e0, e1, e2, e3, r0, r1, r2, r3;          // current / row start
    reg [1:0] ek = 0;
    reg [7:0] fcol;

    function signed [9:0] min2(input signed [9:0] a, input signed [9:0] b);
        min2 = (a < b) ? a : b;
    endfunction
    function signed [9:0] max2(input signed [9:0] a, input signed [9:0] b);
        max2 = (a > b) ? a : b;
    endfunction

    wire inside = (e0 >= 0 && e1 >= 0 && e2 >= 0 && e3 >= 0) ||
                  (e0 <= 0 && e1 <= 0 && e2 <= 0 && e3 <= 0);

    // edge i start value at (xmin, ymin): (xmin - xi)*(yj - yi) - (ymin - yi)*(xj - xi)
    reg signed [9:0] exi, eyi, exj, eyj;
    always @ (*) begin
        case (ek)
            0: begin exi = cx0; eyi = cy0; exj = cx1; eyj = cy1; end
            1: begin exi = cx1; eyi = cy1; exj = cx2; eyj = cy2; end
            2: begin exi = cx2; eyi = cy2; exj = cx3; eyj = cy3; end
            default: begin exi = cx3; eyi = cy3; exj = cx0; eyj = cy0; end
        endcase
    end
    // edge setup is split over 3 cycles (select, multiply, add) to meet 100 MHz
    reg signed [10:0] step_x, step_y, ofs_x, ofs_y;
    reg signed [20:0] mx, my;
    wire signed [20:0] e_start = mx + my;

    always @ (posedge clk) begin
        we <= 0;

        case (state)
            IDLE: if (start) begin
                front <= ~front;
                below <= pitch[7];
                wa <= 0;
                state <= CLEAR;
            end

            CLEAR: begin
                we <= 1;
                wd <= BG;
                wa <= we ? wa + 1 : 0;
                if (we && wa == 6142) begin
                    li <= 0;
                    qi <= 0;
                    state <= below ? QUAD_GET : GRID_GET;
                end
            end

            // floor grid
            GRID_GET: begin
                wait_cnt <= 0;
                state <= GRID_A;
            end

            GRID_A: begin
                // line_q is valid now; send end A then end B through the projector
                if (wait_cnt == 0) {px, py, pz} <= line_q[103:56];
                if (wait_cnt == 1) {px, py, pz} <= line_q[55:8];
                if (wait_cnt == 6) begin ax <= sx; ay <= sy; end
                if (wait_cnt == 7) begin
                    bx <= sx; by <= sy;
                    lcol <= line_q[7:0];
                    after_line <= GRID_B;
                    state <= LINE;
                end
                wait_cnt <= wait_cnt + 1;
            end

            GRID_B: begin
                if (li == NLINES - 1) begin
                    ai <= 0;
                    wait_cnt <= 0;
                    state <= below ? LABEL : QUAD_GET;
                end
                else begin
                    li <= li + 1;
                    state <= GRID_GET;
                end
            end

            // project every quad
            QUAD_GET: begin
                wait_cnt <= 0;
                k <= 0;
                depth_sum <= 0;
                state <= CORNER;
            end

            CORNER: begin
                // feed 4 corners and the normal, one per cycle
                case (wait_cnt)
                    0: {px, py, pz} <= quad_q[247:200];
                    1: {px, py, pz} <= quad_q[199:152];
                    2: {px, py, pz} <= quad_q[151:104];
                    3: {px, py, pz} <= quad_q[103:56];
                    4: {px, py, pz} <= quad_q[55:8];
                    default: ;
                endcase
                if (wait_cnt >= 6 && wait_cnt <= 9) begin
                    qx[{qi, k[1:0]}] <= sx;
                    qy[{qi, k[1:0]}] <= sy;
                    depth_sum <= depth_sum + ry;
                    k <= k + 1;
                end
                if (wait_cnt == 10) begin
                    nx <= rx; ny <= ry; nz <= rz;
                    state <= NORMAL;
                end
                wait_cnt <= wait_cnt + 1;
            end

            NORMAL: begin
                d1 <= nx * LX;
                d2 <= ny * LY;
                d3 <= nz * LZ;
                state <= SHADE;
            end

            SHADE: begin
                qdepth[qi] <= depth_sum;
                qcol[qi] <= {quad_q[7:4], quad_q[1] ? 4'd12 : shade};    // axes are not shaded
                qrim[qi] <= {quad_q[7:4], rim};
                qtop[qi] <= quad_q[0];
                qline[qi] <= quad_q[1];
                if (qi == NQUADS - 1) begin
                    drawn <= 0;
                    state <= NEXT;
                end
                else begin
                    qi <= qi + 1;
                    state <= QUAD_GET;
                end
            end

            // far to near
            NEXT: begin
                pj <= 0;
                found <= 0;
                state <= PICK;
            end

            PICK: begin
                if (!drawn[pj] && (!found || qdepth[pj] > best_depth)) begin
                    best <= pj;
                    best_depth <= qdepth[pj];
                    found <= 1;
                end
                if (pj == NQUADS - 1) state <= LOAD;
                pj <= pj + 1;
            end

            LOAD: begin
                if (!found) begin                   // everything drawn
                    ai <= 0;
                    wait_cnt <= 0;
                    state <= below ? GRID_GET : LABEL;
                end
                else begin
                    cx0 <= qx[{best, 2'd0}]; cy0 <= qy[{best, 2'd0}];
                    cx1 <= qx[{best, 2'd1}]; cy1 <= qy[{best, 2'd1}];
                    cx2 <= qx[{best, 2'd2}]; cy2 <= qy[{best, 2'd2}];
                    cx3 <= qx[{best, 2'd3}]; cy3 <= qy[{best, 2'd3}];
                    fcol <= qcol[best];
                    drawn[best] <= 1;
                    state <= SETUP;
                    if (qline[best]) begin          // axis piece: just a line
                        ax <= qx[{best, 2'd0}]; ay <= qy[{best, 2'd0}];
                        bx <= qx[{best, 2'd1}]; by <= qy[{best, 2'd1}];
                        lcol <= qcol[best];
                        after_line <= NEXT;
                        state <= LINE;
                    end
                end
            end

            // x, y, z letters at the axis tips
            LABEL: begin
                if (wait_cnt == 0) begin
                    px <= (ai == 0) ? TIP : 16'sd0;
                    py <= (ai == 1) ? TIP : 16'sd0;
                    pz <= (ai == 2) ? TIP : 16'sd0;
                end
                if (wait_cnt == 6) begin
                    gx <= sx - 2;
                    gy <= sy - 2;
                    gi <= 0; gc <= 0; gr <= 0;
                    state <= GLYPH;
                end
                wait_cnt <= wait_cnt + 1;
            end

            GLYPH: begin
                if (glyph_on && g_on) begin
                    we <= 1;
                    wa <= g_y * 96 + g_x;
                    wd <= {4'd3 + ai, 4'd12};
                end
                gi <= gi + 1;
                if (gc == 4) begin gc <= 0; gr <= gr + 1; end
                else gc <= gc + 1;
                if (gi == 24) begin
                    wait_cnt <= 0;
                    if (ai == 2) state <= IDLE;
                    else begin
                        ai <= ai + 1;
                        state <= LABEL;
                    end
                end
            end

            SETUP: begin
                xlo01 <= min2(cx0, cx1); xlo23 <= min2(cx2, cx3);
                xhi01 <= max2(cx0, cx1); xhi23 <= max2(cx2, cx3);
                ylo01 <= min2(cy0, cy1); ylo23 <= min2(cy2, cy3);
                yhi01 <= max2(cy0, cy1); yhi23 <= max2(cy2, cy3);
                state <= BOX;
            end

            BOX: begin
                // bounding box, clipped to the screen
                xmin <= max2(min2(xlo01, xlo23), 10'sd0);
                xmax <= min2(max2(xhi01, xhi23), 10'sd95);
                ymin <= max2(min2(ylo01, ylo23), 10'sd0);
                ymax <= min2(max2(yhi01, yhi23), 10'sd63);
                ek <= 0;
                state <= EDGES;
            end

            EDGES: begin
                step_x <= eyj - eyi;
                step_y <= exi - exj;
                ofs_x <= xmin - exi;
                ofs_y <= ymin - eyi;
                state <= EDGE_MUL;
            end

            EDGE_MUL: begin
                mx <= ofs_x * step_x;
                my <= ofs_y * step_y;
                state <= EDGE_ADD;
            end

            EDGE_ADD: begin
                case (ek)
                    0: begin ea0 <= step_x; eb0 <= step_y; r0 <= e_start; e0 <= e_start; end
                    1: begin ea1 <= step_x; eb1 <= step_y; r1 <= e_start; e1 <= e_start; end
                    2: begin ea2 <= step_x; eb2 <= step_y; r2 <= e_start; e2 <= e_start; end
                    3: begin ea3 <= step_x; eb3 <= step_y; r3 <= e_start; e3 <= e_start; end
                endcase
                ek <= ek + 1;
                state <= EDGES;
                if (ek == 3) begin
                    fx <= xmin;
                    fy <= ymin;
                    if (xmin > xmax || ymin > ymax) state <= RIM;   // off screen
                    else state <= FILL;
                end
            end

            FILL: begin
                if (inside) begin
                    we <= 1;
                    wa <= fy * 96 + fx;
                    wd <= fcol;
                end
                if (fx == xmax) begin
                    if (fy == ymax) state <= RIM;
                    else begin
                        fx <= xmin;
                        fy <= fy + 1;
                        r0 <= r0 + eb0; r1 <= r1 + eb1; r2 <= r2 + eb2; r3 <= r3 + eb3;
                        e0 <= r0 + eb0; e1 <= r1 + eb1; e2 <= r2 + eb2; e3 <= r3 + eb3;
                    end
                end
                else begin
                    fx <= fx + 1;
                    e0 <= e0 + ea0; e1 <= e1 + ea1; e2 <= e2 + ea2; e3 <= e3 + ea3;
                end
            end

            RIM: begin
                if (qtop[best]) begin
                    ax <= cx3; ay <= cy3;
                    bx <= cx2; by <= cy2;
                    lcol <= qrim[best];
                    after_line <= NEXT;
                    state <= LINE;
                end
                else state <= NEXT;
            end

            // Bresenham, shared by the grid and the rims
            LINE: begin
                lx <= ax; ly <= ay;
                dx <= (bx > ax) ? bx - ax : ax - bx;
                dy <= (by > ay) ? ay - by : by - ay;
                err <= ((bx > ax) ? bx - ax : ax - bx) + ((by > ay) ? ay - by : by - ay);
                stx <= (ax < bx) ? 2'sd1 : -2'sd1;
                sty <= (ay < by) ? 2'sd1 : -2'sd1;
                state <= LSTEP;
            end

            LSTEP: begin
                if (l_on) begin
                    we <= 1;
                    wa <= ly * 96 + lx;
                    wd <= lcol;
                end
                if (lx == bx && ly == by)
                    state <= after_line;
                else begin
                    if (err2 >= dy && err2 <= dx) begin
                        err <= err + dy + dx; lx <= lx + stx; ly <= ly + sty;
                    end
                    else if (err2 >= dy) begin
                        err <= err + dy; lx <= lx + stx;
                    end
                    else if (err2 <= dx) begin
                        err <= err + dx; ly <= ly + sty;
                    end
                end
            end

            default: state <= IDLE;
        endcase
    end

endmodule
