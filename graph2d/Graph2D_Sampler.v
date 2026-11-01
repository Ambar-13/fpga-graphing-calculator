`timescale 1ns / 1ps

// Gets f1, f2, f3 at all 96 columns and stores them
// Also works out the slope of the traced function.

module Graph2D_Sampler (
    input clk,
    input start,
    input signed [31:0] cx,          // view (from XY_View)
    input [4:0] pw_shift,
    input [2:0] slot_used,           // which of f1, f2, f3 have a formula
    input [1:0] trace_slot,          // the function whose slope is needed
    // evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // sample memory: samples
    output [6:0] waddr,
    output [2:0] we,
    output [32:0] wdata,
    // sample memory: slopes
    output [6:0] dwaddr,
    output dwe,
    output [32:0] dwdata,
    output done
);

    // states
    localparam IDLE   = 3'd0;
    localparam ASK    = 3'd1;   // ask the evaluator for f(x)
    localparam WAIT   = 3'd2;   // wait for its answer
    localparam STORE  = 3'd3;   // save the answer (and a slope)
    localparam LAST   = 3'd4;   // save the slope at the last column
    localparam FINISH = 3'd5;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg [1:0] slot = 0;               // 0 = f1, 1 = f2, 2 = f3
    reg [6:0] col = 0;                // 0 to 95
    reg got_valid = 0;                // the evaluator's answer
    reg signed [31:0] got_value = 0;
    reg [32:0] prev1 = 0;             // traced function one column back
    reg [32:0] prev2 = 0;             // and two columns back

    // x of this column: cx + (col - 48) * pixel
    wire signed [31:0] col32 = {25'd0, col};
    assign eval_x = cx + ((col32 - 48) <<< pw_shift);
    assign eval_slot = slot;
    assign eval_start = (state == ASK) && slot_used[slot];
    assign done = (state == FINISH);

    // one sample = {valid, value}
    wire [32:0] sample = {got_valid, got_value};

    // write the sample in STORE
    assign waddr = col;
    assign wdata = sample;
    assign we = (state == STORE) ? (3'b001 << slot) : 3'b000;

    // slope = change in f / change in x
    wire is_traced = (slot == trace_slot);
    wire [32:0] newer = (state == LAST) ? prev1 : sample;
    wire [32:0] older = (state == LAST) ? prev2 : (col == 1) ? prev1 : prev2;
    wire two_pixels = (state == STORE) && (col != 1);

    wire signed [31:0] newer_v = newer[31:0];
    wire signed [31:0] older_v = older[31:0];
    wire signed [44:0] diff = newer_v - older_v;

    // dividing by the distance: shift left by (15 or 16) - pw_shift
    wire [4:0] e = two_pixels ? 15 : 16;
    wire signed [44:0] slope = (pw_shift <= e) ? (diff <<< (e - pw_shift)) : (diff >>> (pw_shift - e));
    // it fits in 32 bits if the top bits are all 0s or all 1s
    wire fits = (slope[44:31] == 0) || (slope[44:31] == 14'h3FFF);
    wire slope_ok = newer[32] && older[32] && fits;

    assign dwdata = {slope_ok, slope[31:0]};
    assign dwaddr = (state == LAST) ? 95 : (col == 1) ? 0 : col - 1;
    assign dwe = (state == LAST) || ((state == STORE) && is_traced && (col >= 1));

    // next state logic
    always @ (*) begin
        case (state)
            IDLE:    next_state = start ? ASK : IDLE;
            ASK:     next_state = slot_used[slot] ? WAIT : STORE;      // empty slot: skip the evaluator
            WAIT:    next_state = eval_done ? STORE : WAIT;
            STORE: begin
                if (col != 95)
                    next_state = ASK;
                else if (is_traced)
                    next_state = LAST;
                else
                    next_state = (slot == 2) ? FINISH : ASK;
            end
            LAST:    next_state = (slot == 2) ? FINISH : ASK;
            FINISH:  next_state = start ? ASK : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // state register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                slot <= 0;
                col <= 0;
            end

            ASK: begin
                if (!slot_used[slot]) begin       // empty slot: store "not valid"
                    got_valid <= 0;
                    got_value <= 0;
                end
            end

            WAIT: begin
                if (eval_done) begin
                    got_value <= eval_value;
                    got_valid <= eval_valid;
                end
            end

            STORE: begin
                if (is_traced) begin              // remember the last two for the slope
                    prev2 <= prev1;
                    prev1 <= sample;
                end
                if (col == 95) begin
                    col <= 0;
                    if (!is_traced && slot != 2)
                        slot <= slot + 1;
                end
                else
                    col <= col + 1;
            end

            LAST: begin
                if (slot != 2)
                    slot <= slot + 1;
            end
        endcase
    end

endmodule
