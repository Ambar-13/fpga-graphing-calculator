`timescale 1ns/1ps
`include "Editor_Defs.vh"

// Receives the PS/2 scan codes produced by the Basys 3 USB host.
// Num Lock starts OFF so shared keypad/arrow codes navigate by default.
module Keyboard_Input(
    input clk,
    input reset,
    input PS2Clk,
    input PS2Data,
    output reg key_valid = 0,
    output reg [7:0] key_code = 0,
    output reg [7:0] last_scan = 0,
    output reg [3:0] arrows = 0,        // held down: {up, down, left, right}
    output reg fault = 0
);

    (* ASYNC_REG = "TRUE" *) reg [2:0] cs = 3'b111;
    (* ASYNC_REG = "TRUE" *) reg [2:0] ds = 3'b111;

    reg [7:0] filter = 8'hFF;
    reg stable_clk = 1;
    reg old_clk = 1;

    reg [3:0] bit_count = 0;
    reg [10:0] frame = 0;
    reg [18:0] timeout = 0;

    reg [7:0] byte_data = 0;
    reg byte_valid = 0;

    reg extended = 0;
    reg released = 0;
    reg shift_l = 0;
    reg shift_r = 0;
    reg ctrl = 0;
    reg numlock = 0;

    wire shifted = shift_l | shift_r;
    reg [7:0] decoded;

    // function names can be typed: keep the last two letters, a whole name becomes its key.
    // an h straight after sin, cos or tan swaps it for sinh, cosh or tanh.
    reg [7:0] l1 = 0, l2 = 0;
    reg [7:0] last_fn = 0;
    reg [7:0] held = 0;
    reg [7:0] name;
    always @* begin
        case ({l2, l1, byte_data})
            {8'h1B, 8'h43, 8'h31}: name = 8'h80;    // sin
            {8'h21, 8'h44, 8'h1B}: name = 8'h81;    // cos
            {8'h2C, 8'h1C, 8'h31}: name = 8'h82;    // tan
            {8'h4B, 8'h44, 8'h34}: name = 8'h87;    // log
            {8'h1C, 8'h32, 8'h1B}: name = 8'h8A;    // abs
            {8'h15, 8'h2D, 8'h2C}: name = 8'h89;    // the qrt of sqrt
            default: name = (l1 == 8'h4B && byte_data == 8'h31) ? 8'h86 : 8'h00;    // ln
        endcase
    end

    // Translate scan codes into editor commands or characters.
    always @* begin
        decoded = 0;

        if (extended) begin
            case (byte_data)
                8'h6B: decoded = `LEFT;
                8'h74: decoded = `RIGHT;
                8'h75: decoded = `UP;
                8'h72: decoded = `DOWN;
                8'h6C: decoded = `HOME;
                8'h69: decoded = `ENDKEY;
                8'h71: decoded = `DELETE;
                8'h4A: decoded = "/";
                8'h5A: decoded = `ENTER;
                default: decoded = 0;
            endcase
        end else begin
            case (byte_data)
                // Top-row numbers.
                8'h16: decoded = "1";
                8'h1E: decoded = "2";
                8'h26: decoded = "3";
                8'h25: decoded = "4";
                8'h2E: decoded = "5";
                8'h36: decoded = shifted ? "^" : "6";
                8'h3D: decoded = "7";
                8'h3E: decoded = shifted ? "*" : "8";
                8'h46: decoded = shifted ? "(" : "9";
                8'h45: decoded = shifted ? ")" : "0";

                // Operators and variables.
                8'h4E: decoded = "-";
                8'h55: decoded = shifted ? "+" : "=";
                8'h49: decoded = ".";
                8'h4A: decoded = "/";
                8'h22: decoded = "x";
                8'h35: decoded = "y";
                8'h1A: decoded = "z";
                8'h24: decoded = 8'h8C;  // E: e constant.
                8'h4D: decoded = 8'h8B;  // P: pi constant.

                // Editing commands.
                8'h66: decoded = ctrl ? `CLEAR : `BACK;
                8'h5A: decoded = `ENTER;
                8'h0D: decoded = `TAB;
                8'h76: decoded = `ESC;

                // F1 to F7 select equation slots.
                8'h05: decoded = 8'hB0;
                8'h06: decoded = 8'hB1;
                8'h04: decoded = 8'hB2;
                8'h0C: decoded = 8'hB3;
                8'h03: decoded = 8'hB4;
                8'h0B: decoded = 8'hB5;
                8'h83: decoded = 8'hB6;

                // F8 selects the next toolbar page.
                8'h0A: decoded = 8'hC0;

                // Numeric keypad operators.
                8'h79: decoded = "+";
                8'h7B: decoded = "-";
                8'h7C: decoded = "*";

                // Shared keypad/navigation codes.
                8'h70: decoded = numlock ? "0" : `HOME;
                8'h69: decoded = numlock ? "1" : `ENDKEY;
                8'h72: decoded = numlock ? "2" : `DOWN;
                8'h7A: decoded = numlock ? "3" : 8'h00;
                8'h6B: decoded = numlock ? "4" : `LEFT;
                8'h73: decoded = numlock ? "5" : 8'h00;
                8'h74: decoded = numlock ? "6" : `RIGHT;
                8'h6C: decoded = numlock ? "7" : `HOME;
                8'h75: decoded = numlock ? "8" : `UP;
                8'h7D: decoded = numlock ? "9" : 8'h00;
                8'h71: decoded = numlock ? "." : `DELETE;

                default: decoded = 0;
            endcase
        end
    end

    always @(posedge clk) begin
        // Synchronize the asynchronous keyboard inputs.
        cs <= {cs[1:0], PS2Clk};
        ds <= {ds[1:0], PS2Data};

        // Filter short glitches on the keyboard clock.
        filter <= {filter[6:0], cs[2]};

        if (&filter)
            stable_clk <= 1;
        else if (~|filter)
            stable_clk <= 0;

        old_clk <= stable_clk;

        // These outputs are one-cycle pulses.
        byte_valid <= 0;
        key_valid <= 0;

        if (held != 0) begin
            key_code <= held;
            key_valid <= 1;
            held <= 0;
        end

        if (reset) begin
            bit_count <= 0;
            timeout <= 0;
            extended <= 0;
            released <= 0;
            shift_l <= 0;
            shift_r <= 0;
            ctrl <= 0;
            numlock <= 0;
            fault <= 0;
            arrows <= 0;                // an arrow held while the keyboard is pulled out must not stick
        end else begin
            // Timeout applies only to an incomplete received byte.
            if (bit_count != 0)
                timeout <= timeout + 1'b1;

            if (timeout == 19'd100000) begin
                bit_count <= 0;
                timeout <= 0;
                fault <= 1;
                extended <= 0;
                released <= 0;
            end

            // Sample one bit on each keyboard-clock falling edge.
            if (old_clk && !stable_clk) begin
                timeout <= 0;

                if (bit_count == 0) begin
                    // Start bit must be LOW.
                    if (!ds[2]) begin
                        frame[0] <= 0;
                        bit_count <= 1;
                    end
                end else if (bit_count == 10) begin
                    bit_count <= 0;

                    // Check stop bit and odd parity.
                    if (ds[2] && (^frame[9:1])) begin
                        byte_data <= frame[8:1];
                        last_scan <= frame[8:1];
                        byte_valid <= 1;
                    end else begin
                        fault <= 1;
                    end
                end else begin
                    frame[bit_count] <= ds[2];
                    bit_count <= bit_count + 1'b1;
                end
            end

            // Process each complete byte.
            if (byte_valid) begin
                if (byte_data == 8'hE0) begin
                    extended <= 1;
                end else if (byte_data == 8'hF0) begin
                    released <= 1;
                end else begin
                    if (!extended && byte_data == 8'h12)
                        shift_l <= !released;
                    else if (!extended && byte_data == 8'h59)
                        shift_r <= !released;
                    else if (byte_data == 8'h14)
                        ctrl <= !released;
                    else if (!extended &&
                             byte_data == 8'h77 && !released)
                        numlock <= !numlock;
                    else if (!released && decoded != 0) begin
                        key_code <= decoded;
                        key_valid <= 1;
                        l1 <= 0;
                        l2 <= 0;
                        last_fn <= 0;
                    end
                    else if (!released && !extended) begin
                        l1 <= (name != 0) ? 8'h00 : byte_data;
                        l2 <= (name != 0) ? 8'h00 : l1;
                        last_fn <= name;
                        if (name != 0) begin
                            key_code <= name;
                            key_valid <= 1;
                        end
                        else if (byte_data == 8'h33 && last_fn >= 8'h80 && last_fn <= 8'h82) begin
                            key_code <= `BACK;              // takes the empty sin( back out
                            key_valid <= 1;
                            held <= last_fn + 8'd3;
                        end
                    end

                    if (byte_data == 8'h75) arrows[3] <= !released;
                    if (byte_data == 8'h72) arrows[2] <= !released;
                    if (byte_data == 8'h6B) arrows[1] <= !released;
                    if (byte_data == 8'h74) arrows[0] <= !released;

                    if (byte_data == 8'hAA) begin
                        shift_l <= 0;
                        shift_r <= 0;
                        ctrl <= 0;
                    end

                    extended <= 0;
                    released <= 0;
                end
            end
        end
    end

endmodule