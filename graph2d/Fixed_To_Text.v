`timescale 1ns / 1ps

// Q16.16 number to text
// len = number of characters

module Fixed_To_Text (
    input clk,
    input ce,
    input start,
    input [31:0] value,
    input [1:0] decimals,        // decimal places (0 to 3)
    input [3:0] char_index,
    output [7:0] char_out,
    output done,
    output reg [3:0] len = 0,
    output [79:0] text
);

    localparam IDLE = 0, DABBLE = 1, FRAC = 2, SIGN = 3, DIGITS = 4, POINT = 5, DECIMALS = 6,
               FINISH = 7;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg neg = 0;                 // 1 if the number was negative
    reg [1:0] dec = 0;
    reg [19:0] bcd = 0;          // 5 decimal digits, 4 bits each
    reg [16:0] bin = 0;
    reg [15:0] frac = 0;
    reg [11:0] fdig = 0;         // the 3 decimal digits
    reg [4:0] count = 0;
    reg [2:0] k = 0;
    reg started = 0;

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

    // make it positive, 33 bits for -32768
    wire [32:0] mag = value[31] ? (~{1'b1, value} + 1) : {1'b0, value};

    // add half a digit to round
    wire [15:0] half = (decimals == 0) ? 16'd32768 :
                       (decimals == 1) ? 16'd3277 :
                       (decimals == 2) ? 16'd328 : 16'd33;
    wire [33:0] rounded = mag + half;

    // double dabble add 3 if 5+
    wire [19:0] bcd_adj;
    assign bcd_adj[3:0]   = (bcd[3:0]   >= 5) ? bcd[3:0]   + 3 : bcd[3:0];
    assign bcd_adj[7:4]   = (bcd[7:4]   >= 5) ? bcd[7:4]   + 3 : bcd[7:4];
    assign bcd_adj[11:8]  = (bcd[11:8]  >= 5) ? bcd[11:8]  + 3 : bcd[11:8];
    assign bcd_adj[15:12] = (bcd[15:12] >= 5) ? bcd[15:12] + 3 : bcd[15:12];
    assign bcd_adj[19:16] = (bcd[19:16] >= 5) ? bcd[19:16] + 3 : bcd[19:16];

    // fraction x 10, top bits next digit
    wire [19:0] frac10 = {frac, 3'b000} + {frac, 1'b0};

    // decimals left after dropping end zeros
    wire [1:0] ndec = (fdig[3:0] != 0) ? 3 : (fdig[7:4] != 0) ? 2 : (fdig[11:8] != 0) ? 1 : 0;
    wire is_zero = (bcd == 0) && (ndec == 0);     // so -0.0001 prints "0"

    wire [3:0] int_digit = (k == 4) ? bcd[19:16] : (k == 3) ? bcd[15:12] :
                           (k == 2) ? bcd[11:8]  : (k == 1) ? bcd[7:4] : bcd[3:0];
    wire [3:0] dec_digit = (k == 0) ? fdig[11:8] : (k == 1) ? fdig[7:4] : fdig[3:0];

    always @ (*) begin
        case (state)
            IDLE:     next_state = start ? DABBLE : IDLE;
            DABBLE:   next_state = (count == 16) ? FRAC : DABBLE;
            FRAC:     next_state = (count == 2) ? SIGN : FRAC;
            SIGN:     next_state = DIGITS;
            DIGITS:   next_state = (k == 0) ? POINT : DIGITS;
            POINT:    next_state = (ndec == 0) ? FINISH : DECIMALS;
            DECIMALS: next_state = (k + 1 == ndec) ? FINISH : DECIMALS;
            FINISH:   next_state = start ? DABBLE : IDLE;
            default:  next_state = IDLE;
        endcase
    end

    always @ (posedge clk) if (ce) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    neg <= value[31];
                    dec <= decimals;
                    bcd <= 0;
                    bin <= rounded[32:16];
                    frac <= rounded[15:0];
                    fdig <= 0;
                    count <= 0;
                end
            end

            DABBLE: begin
                {bcd, bin} <= {bcd_adj, bin} << 1;     // shift one bit into the digits
                count <= (count == 16) ? 0 : count + 1;
            end

            FRAC: begin
                // keep only the digits asked for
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
                // skip leading zeros, keep the last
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
