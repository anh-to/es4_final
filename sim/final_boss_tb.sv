// final_boss_tb.sv
// Testbench for final_boss.sv. Frames are only 40 clocks long here (frame_tick
// every 40 clocks), which is plenty for the 7-step collision check.
// Run with: iverilog -g2012 -o boss_tb ../sim/final_boss_tb.sv final_boss.sv && vvp boss_tb

`timescale 1ns/1ps

module final_boss_tb;

    localparam int NUM_BULLETS = 4;
    localparam int NUM_BB      = 2;

    logic clk = 1'b0, reset = 1'b1, enable = 1'b1, frame_tick = 1'b0;
    logic active = 1'b1, hit_reset = 1'b0, vulnerable = 1'b0;
    logic [8:0] player_x = 9'd152;
    logic [NUM_BULLETS-1:0][8:0] pb_x = '0;
    logic [NUM_BULLETS-1:0][7:0] pb_y = '0;
    logic [NUM_BULLETS-1:0]      pb_on = '0;

    logic [8:0] boss_x, boss_y;
    logic boss_on, boss_flash, killed, defeated, player_hit;
    logic [NUM_BB-1:0] bb_on;
    logic [NUM_BB-1:0][8:0] bb_x, bb_y;
    logic [NUM_BULLETS-1:0] pb_clear;

    final_boss #(.NUM_BULLETS(NUM_BULLETS), .NUM_BB(NUM_BB), .BOSS_HP(8'd10)) dut (.*);

    always #5 clk = ~clk;
    int cyc = 0;
    always @(posedge clk) begin
        cyc        <= cyc + 1;
        frame_tick <= (cyc % 40 == 39);
    end

    int n_clear = 0, n_killed = 0, n_phit = 0, n_body = 0;
    always @(negedge clk) if (dut.s1_hit && dut.s1_body) n_body++;
    always @(negedge clk) begin
        n_clear += $countones(pb_clear);
        if (killed)     n_killed++;
        if (player_hit) n_phit++;
    end

    // the "player" side: a cleared bullet disappears, like player.sv
    always @(posedge clk)
        for (int i = 0; i < NUM_BULLETS; i++)
            if (pb_clear[i]) pb_on[i] <= 1'b0;

    task automatic frames(input int n);
        repeat (n) begin
            @(posedge frame_tick);
            @(negedge clk);
        end
        repeat (20) @(negedge clk);   // let the collision checks finish
    endtask

    int errors = 0;
    task automatic expect_true(input logic cond, input string msg);
        if (cond !== 1'b1) begin $display("FAIL  %s", msg); errors++; end
        else                     $display("pass  %s", msg);
    endtask

    int ymax, ymin, xmin, xmax, shots;

    initial begin
        repeat (3) @(negedge clk);
        reset = 1'b0;

        // ---- entrance ----
        frames(1);
        expect_true(boss_on && boss_y >= 9'd448, "starts above the screen");
        frames(100);
        expect_true(dut.state == dut.S_SWAY && boss_y == 9'd32, "entered: swaying at y = 32");

        // ---- sway, swoop, firing ----
        ymax = 0; ymin = 511; xmin = 511; xmax = 0; shots = 0;
        repeat (600) begin
            frames(1);
            if (boss_y > ymax) ymax = boss_y;
            if (boss_y < ymin) ymin = boss_y;
            if (boss_x > xmax) xmax = boss_x;
            if (boss_x < xmin) xmin = boss_x;
            if (bb_on != 0) shots++;
            for (int j = 0; j < NUM_BB; j++)
                if (bb_on[j] && (bb_y[j] >= 9'd240)) begin
                    $display("FAIL  bullet %0d below the screen (y %0d)", j, bb_y[j]); errors++;
                end
        end
        expect_true(ymax == 172 && ymin == 32, $sformatf("swoops between y 32 and 172 (saw %0d..%0d)", ymin, ymax));
        expect_true(xmin >= 52 && xmax <= 204, $sformatf("stays in the playfield (x %0d..%0d)", xmin, xmax));
        expect_true(shots > 100, "boss bullets are on screen");
        expect_true(n_phit == 0, "no ship hits while not vulnerable");

        // ---- the boss body hits the ship at the bottom of a swoop ----
        vulnerable = 1'b1;
        repeat (400) begin frames(1); player_x = boss_x + 9'd24; end
        expect_true(n_body > 0, $sformatf("boss body hits the ship on a swoop (%0d contacts)", n_body));
        vulnerable = 1'b0;
        n_phit = 0;

        // ---- boss bullets hit the ship ----
        vulnerable = 1'b1;
        player_x   = boss_x + 9'd24;   // stand under the boss
        frames(120);
        expect_true(n_phit > 0, $sformatf("boss bullets hit the ship (%0d hits)", n_phit));
        vulnerable = 1'b0;

        // ---- ship hit: bullets vanish ----
        @(negedge clk); hit_reset = 1'b1; @(negedge clk); hit_reset = 1'b0;
        expect_true(bb_on == 0, "hit_reset clears the boss bullets");

        // ---- freeze while not active ----
        begin
            logic [8:0] fx, fy;
            active = 1'b0;
            fx = boss_x; fy = boss_y;
            frames(30);
            expect_true(boss_x == fx && boss_y == fy && bb_on == 0, "frozen while not active");
            active = 1'b1;
        end

        // ---- shoot it: 10 hits ----
        n_clear = 0;
        while (!defeated && n_clear < 40 && n_killed == 0) begin
            // one bullet in the middle of the boss each frame
            @(negedge clk);
            pb_on[0] = 1'b1;
            pb_x[0]  = boss_x + 9'd31;
            pb_y[0]  = boss_y[7:0] + 8'd30;
            frames(1);
        end
        expect_true(n_clear == 10 && n_killed == 1, $sformatf("dies after 10 hits (%0d hits, %0d kill pulses)", n_clear, n_killed));
        expect_true(dut.state == dut.S_DYING && boss_flash, "blinks white while dying");
        // bullets fired at the dying boss go through
        pb_on[0] = 1'b1;
        frames(5);
        expect_true(n_clear == 10, "no more hits once it is dying");
        pb_on[0] = 1'b0;
        expect_true(!defeated, "not defeated until the blink ends");
        frames(70);
        expect_true(defeated && !boss_on, "gone and defeated after the blink");

        // ---- a normal round: no boss ----
        enable = 1'b0;
        @(negedge clk); reset = 1'b1; @(negedge clk); reset = 1'b0;
        frames(300);
        expect_true(!boss_on && !defeated && bb_on == 0, "not the boss round: nothing");

        // ---- new boss round: full HP again ----
        enable = 1'b1;
        @(negedge clk); reset = 1'b1; @(negedge clk); reset = 1'b0;
        frames(1);
        expect_true(boss_on && !defeated && dut.hp == 10, "new boss round: boss back with 10 HP");

        $display("----");
        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("%0d TEST(S) FAILED", errors);
        $finish;
    end

endmodule
