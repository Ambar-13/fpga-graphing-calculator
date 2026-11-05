`timescale 1ns/1ps
module tb_editor;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,ev=0;reg [7:0] code=0;
 wire ready,changed;wire [2:0] slot;wire [6:0] len,cur;wire [3:0] status;
 wire submit,accepted,done,bad;wire [5:0] outlen;wire [4:0] idx;wire [7:0] data;
 Equation_Editor dut(.clk(clk),.reset(reset),.event_valid(ev),.event_code(code),
 .display_busy(1'b0),.parse_done(done),.parse_bad(bad),.ready(ready),.changed(changed),
 .slot(slot),.length(len),.cursor(cur),.status(status),.read_index(6'd0),.read_token(),
 .submit(submit),.export_length(outlen),.export_index(idx),.export_token(data),.accepted(accepted));
 Parser parser(.clk(clk),.start(submit),.slot({1'b0,slot}),.busy(),.t_slot(),.t_idx(idx),
 .t_tok(data),.t_len(outlen),.pw_we(),.pw_addr(),.pw_data(),.done(done),.done_slot(),.bad(bad),.blank(),.bad_pos());
 task key(input [7:0] c);
 begin wait(ready);@(negedge clk);code=c;ev=1;@(negedge clk);ev=0;repeat(3)@(negedge clk);wait(ready);end endtask
 task expect_valid;
 begin key(13);if(!accepted || status!=1)$fatal(1,"Expected valid, status %d",status);end endtask
 initial begin
   repeat(4)@(negedge clk);reset=0;wait(ready);
   // Stacked fraction with functions in numerator and denominator.
   key(8'h80);key("x");key(")");key("/");key("x");key("+");key("1");expect_valid;
   if(outlen!=11)$fatal(1,"Fraction export length %d",outlen);
   if(dut.exported[0]!="(" || dut.exported[1]!=8'h80 || dut.exported[5]!="/" || dut.exported[10]!=")")
      $fatal(1,"Fraction serialization failed");
   key(3);if(cur!=1)$fatal(1,"Up must enter numerator");
   key(4);if(cur!=5)$fatal(1,"Down must enter denominator");
   // Slot persistence.
   key(8'hB1);if(len!=0)$fatal(1,"New slot not empty");
   key("x");key("^");key("2");key(5);expect_valid;
   key(8'hB0);if(len!=9)$fatal(1,"Original fraction lost len=%d",len);
   expect_valid;
   // Empty template fails parser, can be removed without unmatched markers.
   key(12);key("/");key(13);if(accepted)$fatal(1,"Empty fraction accepted");
   key(8);if(len!=0)$fatal(1,"Empty fraction not deleted");
   // Nested fractions.
   key("1");key("/");key("2");key("/");key("3");expect_valid;
   // More than 32 exported tokens must report length, never truncate silently.
   key(12);repeat(17)begin key("x");key("+");end
   key("1");key(13);if(status!=3)$fatal(1,"Missing export limit");
   // Delete an entire nonempty function template from before its opener.
   key(12);key(8'h81);key("x");key(")");key(6);key(9);
   if(len!=0)$fatal(1,"Delete template failed");
   $display("PASS editor: serialization, parser, navigation, slots, nested fractions, limits, deletion");$finish;
 end
 initial begin #20000000;$fatal(1,"Timeout");end
endmodule
