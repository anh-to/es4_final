`timescale 1ns/1ps
module nes_tb;
  logic clk = 0; logic [7:0] buttons;
  always #20 clk = ~clk;
  nes_check #(.PRESSED(8'b1001_0010)) u (.clk(clk), .buttons(buttons));
  initial begin
    repeat (3*(1<<18)) @(posedge clk);
    if (buttons == 8'b1001_0010) $display("PASS nes: buttons=%b", buttons);
    else $display("FAIL nes: buttons=%b", buttons);
    $finish;
  end
endmodule