`timescale 1ns / 1ps

// Sends a packet to the other board on one wire: 8 bytes and a check byte, first byte first,
// each byte as 1 start bit, 8 data bits (lowest first) and 1 stop bit, BIT clocks a bit.
// A short quiet gap follows each packet, which is how the receiver finds the next one.

module Link_Tx #(parameter BIT = 50) (
    input clk,
    input go,                       // one clock, while busy is low
    input [63:0] packet,
    output busy,
    output reg tx = 1
);

    reg [63:0] p = 0;
    reg [7:0] chk = 0;
    reg [3:0] nb = 0;               // bytes left, 0 = idle
    reg [3:0] nbit = 0;
    reg [9:0] frame = 10'h3FF;
    reg [7:0] t = 0;
    reg sending = 0;

    assign busy = sending;

    always @ (posedge clk) begin
        if (!sending) begin
            tx <= 1;
            if (go) begin
                p <= packet;
                chk <= 8'h5A;
                nb <= 9;
                nbit <= 0;
                sending <= 1;
            end
        end
        else if (nbit == 0) begin                   // load the next byte, or finish
            if (nb == 0) begin
                tx <= 1;
                t <= t + 1;
                if (t == 200) sending <= 0;
            end
            else begin
                frame <= {1'b1, (nb == 1) ? chk : p[63:56], 1'b0};
                if (nb != 1) begin
                    chk <= chk ^ p[63:56];
                    p <= p << 8;
                end
                nb <= nb - 1;
                nbit <= 10;
                t <= 0;
            end
        end
        else begin
            tx <= frame[0];
            if (t == BIT - 1) begin
                t <= 0;
                frame <= frame >> 1;
                nbit <= nbit - 1;
            end
            else t <= t + 1;
        end
    end

endmodule
