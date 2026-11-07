`timescale 1ns / 1ps

// gets f1, f2, f3 at every column
// also the slope of the traced curve

module Graph2D_Sampler (
    input clk,
    input start,
    input signed [31:0] cx,
    input [4:0] pw_shift,
    input [2:0] slot_used,           // which curves have formulas
    input [1:0] trace_slot,
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    output [6:0] waddr,
    output [2:0] we,
    output [32:0] wdata,
    output [6:0] dwaddr,
    output dwe,
    output [32:0] dwdata,
    output done
);

    localparam IDLE = 0, ASK = 1, WAIT = 2, STORE = 3, LAST = 4, FINISH = 5;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg [1:0] slot = 0;               // 0 f1, 1 f2, 2 f3
    reg [6:0] col = 0;
    reg got_valid = 0;
    reg signed [31:0] got_value = 0;
    reg [32:0] prev1 = 0;             // traced function one column back
    reg [32:0] prev2 = 0;

    // x of this column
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

    // slope = df / dx
    wire is_traced = (slot == trace_slot);
    wire [32:0] newer = (state == LAST) ? prev1 : sample;
    wire [32:0] older = (state == LAST) ? prev2 : (col == 1) ? prev1 : prev2;
    wire two_pixels = (state == STORE) && (col != 1);

    wire signed [31:0] newer_v = newer[31:0];
    wire signed [31:0] older_v = older[31:0];
    (* use_dsp = "yes" *) wire signed [44:0] diff = newer_v - older_v;

    // divide by the distance with a shift
    wire [4:0] e = two_pixels ? 15 : 16;
    wire signed [44:0] slope = (pw_shift <= e) ? (diff <<< (e - pw_shift)) : (diff >>> (pw_shift - e));
    // fits if top bits all match
    wire fits = (slope[44:31] == 0) || (slope[44:31] == 14'h3FFF);
    wire slope_ok = newer[32] && older[32] && fits;

    assign dwdata = {slope_ok, slope[31:0]};
    assign dwaddr = (state == LAST) ? 95 : (col == 1) ? 0 : col - 1;
    assign dwe = (state == LAST) || ((state == STORE) && is_traced && (col >= 1));

    always @ (*) begin
        case (state)
            IDLE:    next_state = start ? ASK : IDLE;
            ASK:     next_state = slot_used[slot] ? WAIT : STORE;      // empty slot skip the evaluator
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

    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                slot <= 0;
                col <= 0;
            end

            ASK: begin
                if (!slot_used[slot]) begin       // empty slot store "not valid"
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
                if (is_traced) begin              // remember the last two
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
