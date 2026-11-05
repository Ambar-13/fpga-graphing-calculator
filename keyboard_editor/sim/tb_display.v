`timescale 1ns/1ps
module tb_display;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,refresh=0;
 reg [7:0] tokens[0:63];
 wire [5:0] ri;wire [15:0] colour;wire busy;
 integer i,f;
 Equation_Display dut(.clk(clk),.reset(reset),.refresh(refresh),.frame_tick(1'b1),
 .length(7'd7),.cursor(7'd6),.slot(3'd0),.status(4'd0),.page(2'd0),.choice(2'd0),
 .read_index(ri),.read_token(tokens[ri]),.pixel_index(13'd0),.pixel_colour(colour),.busy(busy));
 initial begin
 for(i=0;i<64;i=i+1)tokens[i]=0;
 // (x+1)/2, laid out as a fraction.
 tokens[0]=8'hF0;tokens[1]="x";tokens[2]="+";tokens[3]="1";
 tokens[4]=8'hF1;tokens[5]="2";tokens[6]=8'hF2;
 repeat(5)@(negedge clk);reset=0;
 wait(!busy);repeat(5)@(negedge clk);
 if(dut.width[0]!=22)$fatal(1,"Wrong fraction width %d",dut.width[0]);
 if(dut.ypos[1]>=dut.ypos[5])$fatal(1,"Numerator is not above denominator");
 f=$fopen("display_pixels.txt","w");
 for(i=0;i<6144;i=i+1)$fdisplay(f,"%d",dut.picture[{dut.front,13'b0}+i]);
 $fclose(f);$display("PASS display; framebuffer dumped to display_pixels.txt");$finish;
 end
 initial begin #3000000;$fatal(1,"Timeout");end
endmodule
