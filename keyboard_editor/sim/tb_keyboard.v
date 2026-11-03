`timescale 1ns/1ps
module tb_keyboard;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,psclk=1,psdata=1;
 wire valid,fault;wire [7:0] code,last;
 reg [7:0] got[0:31];integer count=0;
 Keyboard_Input dut(clk,reset,psclk,psdata,valid,code,last,fault);
 always @(posedge clk)if(valid)begin got[count]=code;count=count+1;end
 task bit_send(input b);
 begin psdata=b;#15000;psclk=0;#15000;psclk=1;end endtask
 task send(input [7:0] b);
 integer i;begin
 bit_send(0);for(i=0;i<8;i=i+1)bit_send(b[i]);bit_send(~^b);bit_send(1);#20000;
 end endtask
 initial begin
 #100;reset=0;#1000;
 send(8'h22);send(8'hF0);send(8'h22); // x press/release -> only one event
 send(8'h12);send(8'h46);send(8'hF0);send(8'h46);send(8'hF0);send(8'h12); // Shift 9 -> (
 send(8'hE0);send(8'h75); // up
 send(8'hE0);send(8'hF0);send(8'h75); // up release
 send(8'h69); // keypad 1
 send(8'hE0);send(8'h4A); // keypad divide
 send(8'h14);send(8'h66);send(8'hF0);send(8'h14); // Ctrl Backspace clear
 if(count!=6 || got[0]!="x" || got[1]!="(" || got[2]!=3 || got[3]!="1" || got[4]!="/" || got[5]!=12)
 $fatal(1,"Keyboard decoding failed count=%d",count);
 if(fault)$fatal(1,"Unexpected framing fault");
 // Deliberately invalid parity: no key event, fault latched.
 bit_send(0);repeat(8)bit_send(0);bit_send(0);bit_send(1);#1000;
 if(!fault || count!=6)$fatal(1,"Parity handling failed");
 $display("PASS keyboard: make/break, Shift, arrows, keypad, Ctrl, parity");$finish;
 end
 initial begin #20000000;$fatal(1,"Timeout");end
endmodule
