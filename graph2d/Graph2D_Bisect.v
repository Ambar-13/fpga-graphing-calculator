`timescale 1ns / 1ps

// Finds a root (f = 0) or a crossing (fa = fb) between lo and hi
// by halving the gap each round. found = 0 if it was a jump, not a root (e.g. 1/x).

module Graph2D_Bisect (
    input clk,
    input start,
    input crossing,                  // 0: root of f_a      1: where f_a = f_b
    input [1:0] slot_a,
    input [1:0] slot_b,
    input signed [31:0] lo_in,       // the answer is between lo_in ...
    input signed [31:0] hi_in,       // ... and hi_in
    input lo_negative,               // 1 if the function is negative at lo_in
    input signed [32:0] tolerance,   // the answer must be this close to 0
    // evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // result
    output done,
    output reg found = 0,
    output reg signed [31:0] x = 0,
    output reg signed [31:0] y = 0
);

    // states
    localparam IDLE   = 3'd0;
    localparam CHECK  = 3'd1;   // work out the middle
    localparam ASK_A  = 3'd2;   // f_a(middle)
    localparam WAIT_A = 3'd3;
    localparam ASK_B  = 3'd4;   // f_b(middle), crossings only
    localparam WAIT_B = 3'd5;
    localparam DECIDE = 3'd6;   // keep the half with the sign change
    localparam FINISH = 3'd7;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg signed [31:0] lo = 0, hi = 0, mid = 0;
    reg lo_neg = 0;
    reg [4:0] rounds = 0;
    reg last = 0;                    // 1 in the final round
    reg signed [31:0] fa = 0, fb = 0;

    assign eval_x = mid;
    assign eval_slot = (state == ASK_B || state == WAIT_B) ? slot_b : slot_a;
    assign eval_start = (state == ASK_A) || (state == ASK_B);
    assign done = (state == FINISH);

    // the function we want to be 0 at the middle
    wire signed [32:0] g = crossing ? (fa - fb) : fa;
    // sizes (always positive) for the "close to 0" check
    wire signed [32:0] ev33 = eval_value;
    wire signed [32:0] ev_size = (ev33 < 0) ? -ev33 : ev33;
    wire signed [32:0] diff_b = fa - eval_value;
    wire signed [32:0] diff_b_size = (diff_b < 0) ? -diff_b : diff_b;

    // next state logic
    always @ (*) begin
        case (state)
            IDLE:   next_state = start ? CHECK : IDLE;
            CHECK:  next_state = ASK_A;
            ASK_A:  next_state = WAIT_A;
            WAIT_A: begin
                if (!eval_done)
                    next_state = WAIT_A;
                else if (!eval_valid)
                    next_state = FINISH;                  // undefined here: give up
                else if (crossing)
                    next_state = ASK_B;
                else
                    next_state = last ? FINISH : DECIDE;
            end
            ASK_B:  next_state = WAIT_B;
            WAIT_B: begin
                if (!eval_done)
                    next_state = WAIT_B;
                else
                    next_state = (!eval_valid || last) ? FINISH : DECIDE;
            end
            DECIDE: next_state = CHECK;
            FINISH: next_state = start ? CHECK : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // state register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    lo <= lo_in;
                    hi <= hi_in;
                    lo_neg <= lo_negative;
                    rounds <= 0;
                    found <= 0;
                end
            end

            CHECK: begin
                mid <= lo + ((hi - lo) >>> 1);
                last <= ((hi - lo) <= 1) || (rounds == 30);
            end

            WAIT_A: begin
                if (eval_done) begin
                    fa <= eval_value;
                    if (!eval_valid)
                        found <= 0;
                    else if (!crossing && last) begin
                        found <= (ev_size <= tolerance);    // really a root?
                        x <= mid;
                        y <= eval_value;
                    end
                end
            end

            WAIT_B: begin
                if (eval_done) begin
                    fb <= eval_value;
                    if (last) begin
                        found <= eval_valid && (diff_b_size <= tolerance);   // really a crossing?
                        x <= mid;
                        y <= fa;
                    end
                end
            end

            DECIDE: begin
                if (g == 0) begin                 // exactly on it
                    lo <= mid;
                    hi <= mid;
                end
                else if ((g < 0) == lo_neg)       // same sign as at lo: keep the top half
                    lo <= mid;
                else                              // otherwise in the bottom half
                    hi <= mid;
                rounds <= rounds + 1;
            end
        endcase
    end

endmodule
