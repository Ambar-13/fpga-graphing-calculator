`timescale 1ns / 1ps

// Holds what has been typed in each of the 16 slots (up to 32 tokens each) with a cursor.
// Keys come from the keyboard as 8-bit codes (see model/keys.py); a function key is one token.
// ENTER (or a PRESET) queues the slot for the parser, which reads the tokens through p_*.

module Expression_Buffer (
    input clk,
    input key_valid,
    input [7:0] key_code,
    input [3:0] act_slot,
    input preset_go,
    input [2:0] preset_id,

    // to the parser
    output reg enter_valid = 0,
    output reg [3:0] enter_slot = 0,
    input parse_busy,
    input [3:0] p_slot,
    input [4:0] p_idx,
    output reg [7:0] p_tok = 0,
    output [5:0] p_len,
    input err_set,                  // parser result for err_slot: err_on = 1 means bad at token err_pos
    input [3:0] err_slot,
    input err_on,
    input [4:0] err_pos,

    // to the screen
    input [3:0] d_slot,
    input [4:0] d_idx,
    output reg [7:0] d_tok = 0,
    output [5:0] d_len,
    output [5:0] d_cur,
    output d_err,
    output [4:0] d_errpos,
    output reg [7:0] version = 0
);

    localparam K_LEFT = 8'h01, K_RIGHT = 8'h02, K_DEL = 8'h08, K_CLEAR = 8'h0C, K_ENTER = 8'h0D;
    localparam IDLE = 0, SHR = 1, SHL = 2, PRE0 = 3, PRE1 = 4, PRE2 = 5, PRE3 = 6;

    reg [7:0] tm [0:511];           // {slot, idx}
    reg [5:0] len [0:15];
    reg [5:0] cur [0:15];
    reg [15:0] err = 0;
    reg [4:0] errp [0:15];
    integer n;
    initial for (n = 0; n < 16; n = n + 1) begin
        len[n] = 0;
        cur[n] = 0;
        errp[n] = 0;
    end

    // preset strings: words 0-7 = start of each preset; then {1, slot} starts a slot,
    // {0, token} adds a token, 9'h1FF ends
    reg [8:0] prom [0:255];
    initial $readmemh("presets.mem", prom);

    reg [2:0] state = IDLE;
    reg [3:0] s = 0;                // slot being changed
    reg [5:0] i = 0;
    reg [7:0] tk = 0;
    reg [7:0] pa = 0;
    reg [8:0] pw = 0;
    reg [15:0] pending = 0;
    reg [1:0] hold = 0;

    assign p_len = len[p_slot];
    assign d_len = len[d_slot];
    assign d_cur = cur[d_slot];
    assign d_err = err[d_slot];
    assign d_errpos = errp[d_slot];

    always @ (posedge clk) begin
        p_tok <= tm[{p_slot, p_idx}];
        d_tok <= tm[{d_slot, d_idx}];
    end

    wire is_tok = (key_code >= 8'h28 && key_code <= 8'h7A) || (key_code >= 8'h80 && key_code <= 8'h8D);

    // lowest pending slot
    reg [3:0] low = 0;
    integer m;
    always @ (*) begin
        low = 0;
        for (m = 15; m >= 0; m = m - 1)
            if (pending[m]) low = m;
    end

    always @ (posedge clk) begin
        enter_valid <= 0;
        if (hold != 0) hold <= hold - 1;
        else if (!parse_busy && pending != 0 && !enter_valid) begin
            enter_valid <= 1;
            enter_slot <= low;
            pending[low] <= 0;
            hold <= 3;
        end

        if (err_set) begin
            err[err_slot] <= err_on;
            errp[err_slot] <= err_pos;
            version <= version + 1;
        end

        case (state)
            IDLE: begin
                if (preset_go) begin
                    pa <= {5'd0, preset_id};
                    state <= PRE0;
                end
                else if (key_valid) begin
                    s <= act_slot;
                    if (is_tok) begin
                        if (len[act_slot] < 32) begin
                            tk <= key_code;
                            i <= len[act_slot];
                            state <= SHR;
                        end
                    end
                    else case (key_code)
                        K_LEFT: if (cur[act_slot] != 0) begin
                            cur[act_slot] <= cur[act_slot] - 1;
                            version <= version + 1;
                        end
                        K_RIGHT: if (cur[act_slot] != len[act_slot]) begin
                            cur[act_slot] <= cur[act_slot] + 1;
                            version <= version + 1;
                        end
                        K_DEL: if (cur[act_slot] != 0) begin
                            i <= cur[act_slot] - 1;
                            state <= SHL;
                        end
                        K_CLEAR: begin
                            len[act_slot] <= 0;
                            cur[act_slot] <= 0;
                            err[act_slot] <= 0;
                            version <= version + 1;
                        end
                        K_ENTER: pending[act_slot] <= 1;
                        default: ;
                    endcase
                end
            end

            // insert: move tokens cur..len-1 up by one, from the top down, then write the new one
            SHR: begin
                if (i == cur[s]) begin
                    tm[{s, i[4:0]}] <= tk;
                    len[s] <= len[s] + 1;
                    cur[s] <= cur[s] + 1;
                    err[s] <= 0;
                    version <= version + 1;
                    state <= IDLE;
                end
                else begin
                    tm[{s, i[4:0]}] <= tm[{s, i[4:0] - 5'd1}];
                    i <= i - 1;
                end
            end

            // delete the token before the cursor: move the rest down by one
            SHL: begin
                if (i + 1 >= len[s]) begin
                    len[s] <= len[s] - 1;
                    cur[s] <= cur[s] - 1;
                    err[s] <= 0;
                    version <= version + 1;
                    state <= IDLE;
                end
                else begin
                    tm[{s, i[4:0]}] <= tm[{s, i[4:0] + 5'd1}];
                    i <= i + 1;
                end
            end

            // preset: read the start address, then copy words until the end mark
            PRE0: begin
                pw <= prom[pa];
                state <= PRE1;
            end
            PRE1: begin
                pa <= pw[7:0];
                state <= PRE2;
            end
            PRE2: begin
                pw <= prom[pa];
                state <= PRE3;
            end
            PRE3: begin
                if (pw == 9'h1FF) begin
                    version <= version + 1;
                    state <= IDLE;
                end
                else begin
                    if (pw[8]) begin
                        s <= pw[3:0];
                        len[pw[3:0]] <= 0;
                        cur[pw[3:0]] <= 0;
                        err[pw[3:0]] <= 0;
                        pending[pw[3:0]] <= 1;
                    end
                    else if (len[s] < 32) begin
                        tm[{s, len[s][4:0]}] <= pw[7:0];
                        len[s] <= len[s] + 1;
                        cur[s] <= cur[s] + 1;
                    end
                    pa <= pa + 1;
                    state <= PRE2;
                end
            end

            default: state <= IDLE;
        endcase
    end

endmodule
