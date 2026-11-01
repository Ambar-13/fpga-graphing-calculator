`timescale 1ns / 1ps

// Goes through the columns and finds roots, max, min and crossings
// Big jumps are ignored (no false roots for 1/x).

module Graph2D_Scanner (
    input clk,
    input start,
    input signed [31:0] cx,
    input [4:0] pw_shift,
    input [2:0] slot_used,
    input roots_on,
    input intersect_on,
    input [1:0] pair_a,              // the two curves for intersect
    input [1:0] pair_b,
    // sample memory (read)
    output [6:0] raddr,
    input [131:0] rdata,
    // evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // marker list
    output add,
    output [67:0] add_data,
    input markers_full,
    output done
);

    // states
    localparam IDLE       = 4'd0;
    localparam NEXT_JOB   = 4'd1;   // next function or the crossings
    localparam READ       = 4'd2;   // read one column
    localparam MEM_WAIT   = 4'd3;   // memory needs one clock
    localparam GOT        = 4'd4;   // keep the last 3 columns
    localparam ROOT_CHECK = 4'd5;   // sign change here?
    localparam ROOT_START = 4'd6;
    localparam ROOT_WAIT  = 4'd7;   // graph2D_Bisect is working
    localparam PEAK_CHECK = 4'd8;   // maximum or minimum at the last column?
    localparam PEAK_START = 4'd9;
    localparam PEAK_WAIT  = 4'd10;  // graph2D_Peak is working
    localparam COL_NEXT   = 4'd11;
    localparam FINISH     = 4'd12;

    // marker types
    localparam ROOT = 2'd0, MAX = 2'd1, MIN = 2'd2, CROSS = 2'd3;

    reg [3:0] state = IDLE;
    reg [3:0] next_state;

    reg [1:0] job = 0;               // 0 roots, 1 crossings, 2 finished
    reg [2:0] slot = 0;              // function being scanned
    reg [6:0] c = 0;                 // column
    reg [32:0] w0 = 0, w1 = 0, w2 = 0;   // scanned function at c, c-1, c-2
    reg [32:0] a0 = 0, a1 = 0;           // f_a at c, c-1
    reg [32:0] b0 = 0, b1 = 0;           // f_b at c, c-1

    assign raddr = c;
    assign done = (state == FINISH);

    // pick one function out of the memory row
    wire [32:0] mem_slot = (slot == 0) ? rdata[32:0] : (slot == 1) ? rdata[65:33] : rdata[98:66];
    wire [32:0] mem_a    = (pair_a == 0) ? rdata[32:0] : (pair_a == 1) ? rdata[65:33] : rdata[98:66];
    wire [32:0] mem_b    = (pair_b == 0) ? rdata[32:0] : (pair_b == 1) ? rdata[65:33] : rdata[98:66];

    // x of this column and the two before it
    wire signed [31:0] c32 = {25'd0, c};
    // the view does not change during a scan, so these are kept in registers
    reg signed [31:0] pixel = 0;
    reg signed [32:0] screen_h = 0, close = 0;
    always @ (posedge clk) begin
        pixel <= 32'd1 << pw_shift;
        screen_h <= 64 <<< pw_shift;    // jumps bigger than one screen height are not joined
        close <= 2 <<< pw_shift;        // "close to 0" = within 2 pixels
    end
    wire signed [31:0] x_c = cx + ((c32 - 48) <<< pw_shift);
    wire signed [31:0] x_c1 = x_c - pixel;
    wire signed [31:0] x_c2 = x_c - (pixel <<< 1);

    // values as signed numbers
    wire signed [31:0] v0 = w0[31:0], v1 = w1[31:0], v2 = w2[31:0];
    wire signed [31:0] va0 = a0[31:0], va1 = a1[31:0], vb0 = b0[31:0], vb1 = b1[31:0];

    // changes between columns
    wire signed [32:0] d_now  = v0 - v1;        // c-1 -> c
    wire signed [32:0] d_prev = v1 - v2;        // c-2 -> c-1
    wire signed [32:0] da = va0 - va1;
    wire signed [32:0] db = vb0 - vb1;
    wire small_now  = (d_now  < screen_h) && (d_now  > -screen_h);
    wire small_prev = (d_prev < screen_h) && (d_prev > -screen_h);
    wire small_a    = (da < screen_h) && (da > -screen_h);
    wire small_b    = (db < screen_h) && (db > -screen_h);

    // differences f_a - f_b for crossings
    wire signed [32:0] g0 = va0 - vb0;
    wire signed [32:0] g1 = va1 - vb1;

    // roots (job 0)
    wire root_ok    = (c >= 1) && w0[32] && w1[32] && small_now;
    wire root_exact = root_ok && (v0 == 0);                         // exactly 0 at this column
    wire root_sign  = root_ok && (v1 != 0) && (v0[31] != v1[31]);   // sign changed
    // crossings (job 1)
    wire cross_ok    = (c >= 1) && a0[32] && a1[32] && b0[32] && b1[32] && small_a && small_b;
    wire cross_exact = cross_ok && (g0 == 0);
    wire cross_sign  = cross_ok && (g1 != 0) && (g0[32] != g1[32]);
    // maximum / minimum at c-1 (job 0)
    wire peak_ok  = (c >= 2) && w0[32] && w1[32] && w2[32] && small_now && small_prev;
    wire is_max   = (d_prev > 0) && (d_now <= 0);        // going up, then not
    wire is_min   = (d_prev < 0) && (d_now >= 0);        // going down, then not
    wire peak_found = peak_ok && (is_max || is_min);

    wire exact = (job == 0) ? root_exact : cross_exact;
    wire sign_change = (job == 0) ? root_sign : cross_sign;

    // the two helpers
    wire bis_eval_start, bis_done, bis_found;
    wire [1:0] bis_eval_slot;
    wire signed [31:0] bis_eval_x, bis_x, bis_y;
    Graph2D_Bisect bisect (
        .clk(clk), .start(state == ROOT_START),
        .crossing(job == 1),
        .slot_a((job == 1) ? pair_a : slot[1:0]), .slot_b(pair_b),
        .lo_in(x_c1), .hi_in(x_c),
        .lo_negative((job == 1) ? g1[32] : v1[31]),
        .tolerance(close),
        .eval_start(bis_eval_start), .eval_slot(bis_eval_slot), .eval_x(bis_eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .done(bis_done), .found(bis_found), .x(bis_x), .y(bis_y)
        );

    wire peak_eval_start, peak_done, peak_ok_out;
    wire [1:0] peak_eval_slot;
    wire signed [31:0] peak_eval_x, peak_x, peak_y;
    reg peak_max = 0;
    Graph2D_Peak peak (
        .clk(clk), .start(state == PEAK_START),
        .slot(slot[1:0]), .lo_in(x_c2), .hi_in(x_c), .is_max(peak_max),
        .eval_start(peak_eval_start), .eval_slot(peak_eval_slot), .eval_x(peak_eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .done(peak_done), .found(peak_ok_out), .x(peak_x), .y(peak_y)
        );

    // the evaluator goes to whichever helper is working
    wire peak_turn = (state == PEAK_START) || (state == PEAK_WAIT);
    assign eval_start = peak_turn ? peak_eval_start : bis_eval_start;
    assign eval_slot  = peak_turn ? peak_eval_slot : bis_eval_slot;
    assign eval_x     = peak_turn ? peak_eval_x : bis_eval_x;

    // adding markers {type, slot, x, y}
    wire [1:0] marker_slot = (job == 1) ? pair_a : slot[1:0];
    assign add = ((state == ROOT_CHECK) && exact) ||
                 ((state == ROOT_WAIT) && bis_done && bis_found) ||
                 ((state == PEAK_WAIT) && peak_done && peak_ok_out);
    assign add_data = (state == ROOT_CHECK) ? {(job == 1) ? CROSS : ROOT, marker_slot, x_c, (job == 1) ? va0 : 32'd0} :
                      (state == ROOT_WAIT)  ? {(job == 1) ? CROSS : ROOT, marker_slot, bis_x, bis_y} :
                                              {peak_max ? MAX : MIN, marker_slot, peak_x, peak_y};

    // can we do crossings?
    wire pair_ok = intersect_on && (pair_a != pair_b) && slot_used[pair_a] && slot_used[pair_b];

    // next state logic
    always @ (*) begin
        case (state)
            IDLE: next_state = start ? NEXT_JOB : IDLE;

            NEXT_JOB: begin
                if (markers_full)
                    next_state = FINISH;
                else if (job == 0)
                    // roots: go through the functions in use, then move to crossings
                    next_state = (roots_on && slot < 3 && slot_used[slot]) ? READ : NEXT_JOB;
                else if (job == 1)
                    next_state = pair_ok ? READ : FINISH;
                else
                    next_state = FINISH;
            end

            READ:       next_state = MEM_WAIT;
            MEM_WAIT:   next_state = GOT;
            GOT:        next_state = ROOT_CHECK;
            ROOT_CHECK: next_state = (sign_change && !exact) ? ROOT_START : PEAK_CHECK;
            ROOT_START: next_state = ROOT_WAIT;
            ROOT_WAIT:  next_state = bis_done ? PEAK_CHECK : ROOT_WAIT;
            PEAK_CHECK: next_state = ((job == 0) && peak_found) ? PEAK_START : COL_NEXT;
            PEAK_START: next_state = PEAK_WAIT;
            PEAK_WAIT:  next_state = peak_done ? COL_NEXT : PEAK_WAIT;
            COL_NEXT:   next_state = (c == 95) ? NEXT_JOB : READ;
            FINISH:     next_state = start ? NEXT_JOB : IDLE;
            default:    next_state = IDLE;
        endcase
    end

    // state register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    job <= 0;
                    slot <= 0;
                end
            end

            NEXT_JOB: begin
                c <= 0;
                if (job == 0) begin
                    if (!roots_on || slot >= 3)
                        job <= 1;                          // done with roots
                    else if (!slot_used[slot])
                        slot <= slot + 1;                  // skip an empty slot
                end
            end

            GOT: begin                                     // shift the window of columns
                w2 <= w1;
                w1 <= w0;
                w0 <= mem_slot;
                a1 <= a0;
                a0 <= mem_a;
                b1 <= b0;
                b0 <= mem_b;
            end

            PEAK_CHECK: peak_max <= is_max;

            COL_NEXT: begin
                if (c == 95) begin
                    if (job == 0)
                        slot <= slot + 1;                  // next function
                    else
                        job <= 2;                          // crossings finished
                end
                else
                    c <= c + 1;
            end
        endcase
    end

endmodule
