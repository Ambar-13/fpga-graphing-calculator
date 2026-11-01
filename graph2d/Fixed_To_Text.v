`timescale 1ns / 1ps

// Turns a Q16.16 number into text, e.g. -12.375 -> "-12.375"
// len = number of characters, read them with char_index.

module Fixed_To_Text (
    input clk,
    input ce,                          // work only on clocks where ce is high
    input start,
    input [31:0] value,          // the number (Q16.16)
    input [1:0] decimals,        // decimal places (0 to 3)
    input [3:0] char_index,      // which character to read
    output [7:0] char_out,       // that character
    output done,                 // high for one clock when ready
    output reg [3:0] len = 0,    // number of characters
    output [79:0] text           // all 10 characters
);

    // states
    localparam IDLE     = 3'd0;
    localparam DABBLE   = 3'd1;   // integer part -> decimal digits
    localparam FRAC     = 3'd2;   // fraction part -> decimal digits
    localparam SIGN     = 3'd3;   // write "-"
    localparam DIGITS   = 3'd4;   // write the integer digits
    localparam POINT    = 3'd5;   // write "."
    localparam DECIMALS = 3'd6;   // write the decimal digits
    localparam FINISH   = 3'd7;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg neg = 0;                 // 1 if the number was negative
    reg [1:0] dec = 0;           // saved copy of decimals
    reg [19:0] bcd = 0;          // 5 decimal digits, 4 bits each
    reg [16:0] bin = 0;          // integer part
    reg [15:0] frac = 0;         // fraction part
    reg [11:0] fdig = 0;         // the 3 decimal digits
    reg [4:0] count = 0;         // loop counter
    reg [2:0] k = 0;             // which digit is being written
    reg started = 0;             // 1 after the first non-zero digit

    // the characters (only the first len are used)
    reg [7:0] chars [0:9];
    integer i;
    initial begin
        for (i = 0; i < 10; i = i + 1)
            chars[i] = 8'h20;
    end

    assign char_out = chars[char_index];
    assign text = {chars[9], chars[8], chars[7], chars[6], chars[5],
                   chars[4], chars[3], chars[2], chars[1], chars[0]};
    assign done = (state == FINISH);

    // make the number positive (two's complement), using 33 bits so -32768 fits
    wire [32:0] mag = value[31] ? (~{1'b1, value} + 1) : {1'b0, value};

    // add half of the last digit so the number is rounded
    wire [15:0] half = (decimals == 0) ? 16'd32768 :
                       (decimals == 1) ? 16'd3277 :
                       (decimals == 2) ? 16'd328 : 16'd33;
    wire [33:0] rounded = mag + half;

    // double dabble: add 3 to every digit that is 5 or more
    wire [19:0] bcd_adj;
    assign bcd_adj[3:0]   = (bcd[3:0]   >= 5) ? bcd[3:0]   + 3 : bcd[3:0];
    assign bcd_adj[7:4]   = (bcd[7:4]   >= 5) ? bcd[7:4]   + 3 : bcd[7:4];
    assign bcd_adj[11:8]  = (bcd[11:8]  >= 5) ? bcd[11:8]  + 3 : bcd[11:8];
    assign bcd_adj[15:12] = (bcd[15:12] >= 5) ? bcd[15:12] + 3 : bcd[15:12];
    assign bcd_adj[19:16] = (bcd[19:16] >= 5) ? bcd[19:16] + 3 : bcd[19:16];

    // fraction x 10 = (fraction x 8) + (fraction x 2); the top 4 bits are the next digit
    wire [19:0] frac10 = {frac, 3'b000} + {frac, 1'b0};

    // how many decimals are left after dropping zeros at the end (2.500 -> 2.5)
    wire [1:0] ndec = (fdig[3:0] != 0) ? 3 : (fdig[7:4] != 0) ? 2 : (fdig[11:8] != 0) ? 1 : 0;
    wire is_zero = (bcd == 0) && (ndec == 0);     // so -0.0001 prints "0", not "-0"

    // the digit being written now
    wire [3:0] int_digit = (k == 4) ? bcd[19:16] : (k == 3) ? bcd[15:12] :
                           (k == 2) ? bcd[11:8]  : (k == 1) ? bcd[7:4] : bcd[3:0];
    wire [3:0] dec_digit = (k == 0) ? fdig[11:8] : (k == 1) ? fdig[7:4] : fdig[3:0];

    // next state logic
    always @ (*) begin
        case (state)
            IDLE:     next_state = start ? DABBLE : IDLE;
            DABBLE:   next_state = (count == 16) ? FRAC : DABBLE;        // 17 rounds
            FRAC:     next_state = (count == 2) ? SIGN : FRAC;           // 3 rounds
            SIGN:     next_state = DIGITS;
            DIGITS:   next_state = (k == 0) ? POINT : DIGITS;
            POINT:    next_state = (ndec == 0) ? FINISH : DECIMALS;
            DECIMALS: next_state = (k + 1 == ndec) ? FINISH : DECIMALS;
            FINISH:   next_state = start ? DABBLE : IDLE;   // can start again straight away
            default:  next_state = IDLE;
        endcase
    end

    // state register and the work done in each state
    always @ (posedge clk) if (ce) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    neg <= value[31];
                    dec <= decimals;
                    bcd <= 0;
                    bin <= rounded[32:16];    // integer part
                    frac <= rounded[15:0];    // fraction part
                    fdig <= 0;
                    count <= 0;
                end
            end

            DABBLE: begin
                {bcd, bin} <= {bcd_adj, bin} << 1;     // shift one bit into the digits
                count <= (count == 16) ? 0 : count + 1;
            end

            FRAC: begin
                // keep only the digits that were asked for
                fdig <= {fdig[7:0], (count < dec) ? frac10[19:16] : 4'd0};
                frac <= frac10[15:0];
                count <= count + 1;
            end

            SIGN: begin
                started <= 0;
                k <= 4;
                if (neg && !is_zero) begin
                    chars[0] <= "-";
                    len <= 1;
                end
                else
                    len <= 0;
            end

            DIGITS: begin
                // skip zeros at the front, but always write the last digit
                if (int_digit != 0 || started || k == 0) begin
                    chars[len] <= 8'h30 + int_digit;     // 8'h30 is "0" in ASCII
                    len <= len + 1;
                    started <= 1;
                end
                k <= k - 1;
            end

            POINT: begin
                k <= 0;
                if (ndec != 0) begin
                    chars[len] <= ".";
                    len <= len + 1;
                end
            end

            DECIMALS: begin
                chars[len] <= 8'h30 + dec_digit;
                len <= len + 1;
                k <= k + 1;
            end
        endcase
    end

endmodule
