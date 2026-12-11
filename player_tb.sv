// Testbench for player.sv (build plan Part 4). Run with `apio sim`.
// A "frame" here is 20 clocks instead of 420,000 so the sim runs fast;
// the logic only cares about frame_tick, so the result is the same.
`timescale 1ns/1ps
module player_tb;
    logic            clk = 0, reset = 1, frame_tick = 0, play = 1;
    logic [7:0]      buttons = 8'h00;
    logic [1:0]      pb_clear = 2'b00;
    logic [8:0]      player_x;
    logic [1:0][8:0] pb_x;
    logic [1:0][7:0] pb_y;
    logic [1:0]      pb_on;
    logic            start_press;

    player dut (.*);

    always #20 clk = ~clk;   // ~25 MHz

    localparam A = 7, START = 4, LEFT = 1, RIGHT = 0;
    int errors = 0;
    int pulses = 0;

    task automatic frame;    // one frame_tick, then let things settle
        @(negedge clk) frame_tick = 1;
        @(negedge clk) frame_tick = 0;
        repeat (18) @(negedge clk);
    endtask

    task automatic check(input bit cond, input string msg);
        if (!cond) begin
            $display("FAIL: %s (player_x=%0d pb_on=%b)", msg, player_x, pb_on);
            errors++;
        end else
            $display("ok:   %s", msg);
    endtask

    initial begin
        $dumpvars(0, player_tb);
        repeat (3) @(negedge clk);
        reset = 0;
        check(player_x == 152, "ship starts centered at x=152");

        // Plan: hold A for 3 frames -> only one bullet
        buttons[A] = 1;
        repeat (3) frame;
        check(pb_on == 2'b01, "A held 3 frames spawns exactly one bullet");
        check(pb_x[0] == 159 && pb_y[0] == 208, "bullet starts at ship nose, moved up twice");

        // Release and press again -> second bullet
        buttons[A] = 0; frame;
        buttons[A] = 1; frame;
        check(pb_on == 2'b11, "second press fills slot 1");

        // Third press while both are flying -> still only 2
        buttons[A] = 0; frame;
        buttons[A] = 1; frame;
        check(pb_on == 2'b11, "no third bullet while both slots are busy");
        buttons[A] = 0;

        // Bullets leave the top and free their slots
        repeat (60) frame;
        check(pb_on == 2'b00, "bullets free their slots after leaving the top");

        // Movement and clamping
        buttons[RIGHT] = 1; frame;
        check(player_x == 154, "Right moves 2 px per frame");
        repeat (100) frame;
        check(player_x == 255, "clamped at right edge 255");
        buttons[RIGHT] = 0; buttons[LEFT] = 1;
        repeat (150) frame;
        check(player_x == 48, "clamped at left edge 48");
        buttons[LEFT] = 0;

        // Collision clear
        buttons[A] = 1; frame; buttons[A] = 0;
        @(negedge clk) pb_clear = 2'b01;
        @(negedge clk) pb_clear = 2'b00;
        check(pb_on == 2'b00, "pb_clear frees a bullet");

        // Start edge detect: one pulse per press
        begin
            buttons[START] = 1;
            repeat (3) begin
                @(negedge clk) frame_tick = 1;
                @(negedge clk) frame_tick = 0;
                if (start_press) pulses++;
                repeat (18) @(negedge clk);
            end
            check(pulses == 1, "Start held 3 frames gives one start_press pulse");
        end

        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("%0d TEST(S) FAILED", errors);
        $finish;
    end
endmodule
