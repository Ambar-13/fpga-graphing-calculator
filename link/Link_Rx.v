`timescale 1ns / 1ps

// Receives the packets of Link_Tx. A packet with a wrong check byte is dropped, and the quiet
// gap after each packet starts the byte count again, so one bad bit cannot spoil the next packet.

module Link_Rx #(parameter BIT = 50) (
    input clk,
    input rx,
    output reg got = 0,             // one clock: packet holds a good packet
    output reg [63:0] packet = 0
);

    reg [2:0] s = 3'b111;
    reg on = 0;                     // inside a byte
    reg [3:0] nbit = 0;
    reg [6:0] t = 0;
    reg [7:0] b = 0;
    reg [3:0] nb = 0;               // bytes of this packet so far
    reg [7:0] chk = 8'h5A;
    reg [63:0] p = 0;
    reg [7:0] gap = 0;

    always @ (posedge clk) begin
        s <= {s[1:0], rx};
        got <= 0;
        if (!on) begin
            if (gap == 8'd150) begin nb <= 0; chk <= 8'h5A; end
            else gap <= gap + 1;
            if (!s[2]) begin                        // start bit
                on <= 1;
                nbit <= 0;
                t <= BIT / 2;
                gap <= 0;
            end
        end
        else if (t == BIT - 1) begin
            t <= 0;
            nbit <= nbit + 1;
            if (nbit == 0) begin
                if (s[2]) on <= 0;                  // only a glitch
            end
            else if (nbit <= 8) b <= {s[2], b[7:1]};
            else begin                              // stop bit
                on <= 0;
                if (s[2]) begin
                    if (nb == 8) begin
                        got <= (chk == b);
                        packet <= p;
                        nb <= 0;
                        chk <= 8'h5A;
                    end
                    else begin
                        p <= {p[55:0], b};
                        chk <= chk ^ b;
                        nb <= nb + 1;
                    end
                end
                else begin nb <= 0; chk <= 8'h5A; end
            end
        end
        else t <= t + 1;
    end

endmodule
