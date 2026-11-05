`timescale 1ns/1ps
module flexible_clock(input clk,input [31:0] m,output reg cus_clk=0);
 reg [31:0] counter=0;
 always @(posedge clk) begin
   if(counter==m) begin counter<=0; cus_clk<=~cus_clk; end
   else counter<=counter+1'b1;
 end
endmodule
