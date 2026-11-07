`timescale 1ns/1ps
`include "Editor_Defs.vh"
// Keyboard, equation editor and its screen. A formula that passes the parser goes straight into the
// engine's step memory. While the keys are on the graph the arrows, + - Enter and Backspace belong to it,
// and the status line says so.
module Keyboard_Board(input clk,input graph_view,input mouse_on,
 input btnC,btnU,btnD,btnL,btnR,input PS2Clk,PS2Data,
 input frame_begin,input [12:0] pixel_index,output [15:0] colour,
 output key_valid,output [7:0] key_code,output key_eaten,output [3:0] arrows,
 output pw_we,output [9:0] pw_addr,output [39:0] pw_data,
 output parse_done,output [3:0] done_slot,output parse_bad,output parse_blank,
 output [15:0] led);
 // Power-up reset lasts about 1.3 ms.
 reg [15:0] startup=0;
 always @(posedge clk) if(startup!=16'hFFFF)startup<=startup+1;
 wire reset=startup!=16'hFFFF;
 reg [2:0] fs=0;
 always @(posedge clk) fs<={fs[1:0],frame_begin};
 wire frame_tick=fs[1] && !fs[2];
 wire keyboard_fault;
 wire [7:0] last_scan;
 // Mouse data shares these wires, so the keyboard side stops listening. The saved formulas are not touched.
 Keyboard_Input keyboard(clk,reset || mouse_on,PS2Clk,PS2Data,key_valid,key_code,last_scan,arrows,keyboard_fault);
 // Synchronize buttons, then require 20 consecutive 1 ms samples before changing state.
 (* ASYNC_REG="TRUE" *) reg [4:0] b1=0,b2=0;
 reg [4:0] stable=0,press=0;
 reg [4:0] debounce[0:4];
 reg [15:0] ms_count=0;
 integer k;
 always @(posedge clk) begin
   b1<={btnC,btnU,btnD,btnL,btnR};b2<=b1;press<=0;
   if(reset) begin
     ms_count<=0;stable<=0;for(k=0;k<5;k=k+1)debounce[k]<=0;
   end else if(ms_count==49999) begin
     ms_count<=0;
     for(k=0;k<5;k=k+1) begin
       if(b2[k]==stable[k])debounce[k]<=0;
       else if(debounce[k]==19)begin stable[k]<=b2[k];press[k]<=b2[k];debounce[k]<=0;end
       else debounce[k]<=debounce[k]+1;
     end
   end else ms_count<=ms_count+1;
 end
 reg [1:0] page=0,choice=0;
 reg toolbar_changed=0;
 function [7:0] tool(input [1:0] p,c);
   case({p,c})
     0:tool=8'h80;1:tool=8'h81;2:tool=8'h82;
     4:tool=8'h89;5:tool="^";6:tool=8'h8A;
     8:tool=8'h86;9:tool=8'h87;10:tool=8'h88;
     12:tool=8'h83;13:tool=8'h84;14:tool=8'h85;
     default:tool=8'h80;
   endcase
 endfunction
 always @(posedge clk) begin
   toolbar_changed<=0;
   if(reset)begin page<=0;choice<=0;end
   else begin
     if(press[0])begin choice<=choice==2?0:choice+1;toolbar_changed<=1;end
     if(press[1])begin choice<=choice==0?2:choice-1;toolbar_changed<=1;end
     if(press[2] || (key_valid && key_code==8'hC0))begin page<=page+1;toolbar_changed<=1;end
     if(press[3])begin page<=page-1;toolbar_changed<=1;end
   end
 end
 // Small FIFO absorbs keyboard events while a complete OLED frame is painted/flipped.
 reg [7:0] fifo[0:15];
 reg [3:0] wp=0,rp=0;
 reg [4:0] count=0;
 reg overflow=0;
 wire editor_ready,display_busy,changed;
 wire graph_key=key_code==`LEFT || key_code==`RIGHT || key_code==`UP || key_code==`DOWN || key_code=="+" ||
   key_code=="=" || key_code=="-" || key_code==`ENTER || key_code==`BACK || key_code==`DELETE;
 assign key_eaten=key_code==`ESC || (graph_view && graph_key);
 wire push=(key_valid && key_code!=8'hC0 && !key_eaten) || press[4];
 wire pop=count!=0 && editor_ready && !changed && !toolbar_changed;
 wire take_push=push && (count<16 || pop);
 always @(posedge clk) begin
   if(reset)begin wp<=0;rp<=0;count<=0;overflow<=0;end
   else begin
     if(take_push)begin fifo[wp]<=key_valid?key_code:tool(page,choice);wp<=wp+1;end
     else if(push)overflow<=1;
     if(pop)rp<=rp+1;
     case({take_push,pop})2'b10:count<=count+1;2'b01:count<=count-1;default:;endcase
   end
 end
 wire [2:0] slot;
 wire [6:0] length,cursor;
 wire [3:0] status;
 wire [5:0] read_index,export_length;
 wire [7:0] read_token,export_token;
 wire [4:0] export_index;
 wire submit,accepted;
 Equation_Editor editor(.clk(clk),.reset(reset),.event_valid(pop),.event_code(fifo[rp]),
  .display_busy(display_busy),.parse_done(parse_done),.parse_bad(parse_bad),.ready(editor_ready),
  .changed(changed),.slot(slot),.length(length),.cursor(cursor),.status(status),
  .read_index(read_index),.read_token(read_token),.submit(submit),.export_length(export_length),
  .export_index(export_index),.export_token(export_token),.accepted(accepted));
 // The exported snapshot stays unchanged while the parser reads it.
 Parser parser(.clk(clk),.start(submit),.slot({1'b0,slot}),.hold(1'b0),.busy(),
  .t_slot(),.t_idx(export_index),.t_tok(export_token),.t_len(export_length),
  .pw_we(pw_we),.pw_addr(pw_addr),.pw_data(pw_data),.done(parse_done),.done_slot(done_slot),
  .bad(parse_bad),.blank(parse_blank),.bad_pos());
 reg view_d=0,mouse_d=0;
 always @(posedge clk) begin view_d<=graph_view;mouse_d<=mouse_on;end
 Equation_Display screen(.clk(clk),.reset(reset),.refresh(changed || toolbar_changed || graph_view!=view_d || mouse_on!=mouse_d),.frame_tick(frame_tick),
  .length(length),.cursor(cursor),.slot(slot),.status(mouse_on ? 4'd8 : graph_view && status<2 ? 4'd7 : status),.page(page),.choice(choice),
  .read_index(read_index),.read_token(read_token),.pixel_index(pixel_index),.pixel_colour(colour),.busy(display_busy));
 assign led={overflow,keyboard_fault,display_busy,accepted,1'b0,slot,last_scan};
endmodule
