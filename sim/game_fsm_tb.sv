// game_fsm_tb.sv
// Testbench for game_fsm.sv. Uses short timers so the whole game runs in a few
// hundred clocks. Run with: apio sim game_fsm_tb.sv   (or iverilog -g2012)

`timescale 1ns/1ps

module game_fsm_tb;

    // short timers for simulation
    localparam int ROUND = 5;
    localparam int HIT   = 3;
    localparam int INV   = 4;

    localparam logic [2:0] S_TITLE = 3'd0, S_ROUND = 3'd1, S_PLAY = 3'd2,
                           S_HIT   = 3'd3, S_GAME_OVER = 3'd4, S_WIN = 3'd5;
    localparam int MAX_WAVE = 5;

    logic clk = 1'b0, rst = 1'b1, frame_tick = 1'b0;
    logic start_btn = 1'b0, player_hit = 1'b0, formation_empty = 1'b0;

    logic [2:0] state;
    logic [1:0] lives;
    logic [3:0] wave;
    logic ship_visible, can_move, can_fire, enemies_active;
    logic new_game, round_reset, hit_reset, respawn;

    game_fsm #(
        .ROUND_FRAMES(ROUND), .HIT_FRAMES(HIT), .INVULN_FRAMES(INV), .MAX_WAVE(MAX_WAVE)
    ) dut (
        .clk(clk), .rst(rst), .frame_tick(frame_tick),
        .start_btn(start_btn), .player_hit(player_hit), .formation_empty(formation_empty),
        .state(state), .lives(lives), .wave(wave),
        .ship_visible(ship_visible), .can_move(can_move), .can_fire(can_fire),
        .enemies_active(enemies_active),
        .new_game(new_game), .round_reset(round_reset), .hit_reset(hit_reset), .respawn(respawn)
    );

    always #5 clk = ~clk;

    // a "frame" is 10 clocks; frame_tick is high for 1 of them
    int cyc = 0;
    always @(posedge clk) begin
        cyc        <= cyc + 1;
        frame_tick <= (cyc % 10 == 9);
    end

    // count the pulse outputs so we can check them
    int n_new_game = 0, n_round_reset = 0, n_hit_reset = 0, n_respawn = 0;
    always @(negedge clk) begin
        if (new_game)    n_new_game++;
        if (round_reset) n_round_reset++;
        if (hit_reset)   n_hit_reset++;
        if (respawn)     n_respawn++;
    end

    // wait until the DUT has processed n frame_ticks
    task automatic wait_frames(input int n);
        repeat (n) begin
            @(negedge clk);
            while (!frame_tick) @(negedge clk);
            @(negedge clk);  // the DUT handled the tick on the posedge in between
            @(negedge clk);  // one more clock so the pulse counters have caught up
        end
    endtask

    task automatic press_start();
        start_btn = 1'b1;
        wait_frames(1);
        start_btn = 1'b0;
    endtask

    // a 1-clock hit pulse in the middle of a frame, then let the next tick handle it
    task automatic pulse_hit();
        @(negedge clk);
        while (frame_tick) @(negedge clk);
        player_hit = 1'b1;
        @(negedge clk);
        player_hit = 1'b0;
        wait_frames(1);
    endtask

    int errors = 0;

    task automatic check(input logic [2:0] exp_state, input int exp_lives,
                         input int exp_wave, input string msg);
        if (state !== exp_state || lives !== exp_lives || wave !== exp_wave) begin
            $display("FAIL  %s: state=%0d lives=%0d wave=%0d (expected %0d %0d %0d)",
                     msg, state, lives, wave, exp_state, exp_lives, exp_wave);
            errors++;
        end else begin
            $display("pass  %s", msg);
        end
    endtask

    task automatic expect_true(input logic cond, input string msg);
        if (cond !== 1'b1) begin
            $display("FAIL  %s", msg);
            errors++;
        end else begin
            $display("pass  %s", msg);
        end
    endtask

    initial begin
        $dumpfile("game_fsm_tb.vcd");
        $dumpvars(0, game_fsm_tb);

        repeat (3) @(negedge clk);
        rst = 1'b0;

        // ---- title screen ----
        wait_frames(2);
        check(S_TITLE, 0, 0, "idle in TITLE after reset");
        expect_true(!can_move && !ship_visible, "nothing moves or shows in TITLE");

        // ---- new game ----
        press_start();
        check(S_ROUND, 3, 1, "Start -> ROUND_START, lives 3, wave 1");
        expect_true(n_new_game == 1 && n_round_reset == 1, "new_game and round_reset pulsed once");
        expect_true(can_move && !can_fire && !enemies_active, "ROUND_START: move yes, fire no, enemies off");

        wait_frames(ROUND - 1);
        check(S_ROUND, 3, 1, "still ROUND_START one frame before the timer ends");
        wait_frames(1);
        check(S_PLAY, 3, 1, "ROUND_START -> PLAY after ROUND frames");
        expect_true(can_fire && enemies_active && ship_visible, "PLAY: fire, enemies on, ship shown");

        // ---- first hit ----
        pulse_hit();
        check(S_HIT, 2, 1, "hit -> HIT, lives 3 -> 2");
        expect_true(n_hit_reset == 1, "hit_reset pulsed");
        expect_true(!can_move && !ship_visible, "HIT: frozen, ship hidden");

        wait_frames(HIT);
        check(S_PLAY, 2, 1, "HIT -> PLAY after HIT frames");
        expect_true(n_respawn == 1, "respawn pulsed");

        // ---- invincibility ----
        pulse_hit();
        check(S_PLAY, 2, 1, "hit ignored while invincible");
        wait_frames(INV);  // let invincibility run out

        // ---- wave clear ----
        formation_empty = 1'b1;
        wait_frames(1);
        check(S_ROUND, 2, 2, "formation_empty -> ROUND_START, wave 2");
        expect_true(n_round_reset == 2, "round_reset pulsed for wave 2");
        formation_empty = 1'b0;  // round_reset refilled the formation
        wait_frames(ROUND);
        check(S_PLAY, 2, 2, "back to PLAY in wave 2");

        // ---- tie: hit and empty formation in the same frame ----
        formation_empty = 1'b1;
        pulse_hit();
        check(S_HIT, 1, 2, "hit wins a tie with formation_empty");
        wait_frames(HIT);
        check(S_PLAY, 1, 2, "respawn after the tie");
        wait_frames(1);
        check(S_ROUND, 1, 3, "empty formation after respawn -> next round");
        formation_empty = 1'b0;
        wait_frames(ROUND);
        check(S_PLAY, 1, 3, "PLAY in wave 3 (invincibility ran out during ROUND_START)");

        // ---- last life ----
        pulse_hit();
        check(S_GAME_OVER, 0, 3, "last life lost -> GAME_OVER");
        expect_true(!can_move && !ship_visible, "GAME_OVER: nothing moves");

        // ---- Start held through GAME_OVER does not start a new game ----
        start_btn = 1'b1;
        wait_frames(1);
        check(S_TITLE, 0, 3, "Start -> TITLE");
        wait_frames(3);
        check(S_TITLE, 0, 3, "holding Start does not skip TITLE");
        start_btn = 1'b0;
        wait_frames(1);
        press_start();
        check(S_ROUND, 3, 1, "fresh Start press -> new game resets lives and wave");

        // ---- clear all 5 rounds: the last one (boss round) wins ----
        for (int w = 1; w < MAX_WAVE; w++) begin
            wait_frames(ROUND);
            check(S_PLAY, 3, w, $sformatf("PLAY in wave %0d", w));
            formation_empty = 1'b1;
            wait_frames(1);
            formation_empty = 1'b0;
            check(S_ROUND, 3, w + 1, $sformatf("wave %0d cleared -> ROUND_START %0d", w, w + 1));
        end
        wait_frames(ROUND);
        check(S_PLAY, 3, MAX_WAVE, "PLAY in the boss round");
        formation_empty = 1'b1;
        wait_frames(1);
        check(S_WIN, 3, MAX_WAVE, "boss round cleared -> WIN (no round 6)");
        expect_true(n_round_reset == 8, "no round_reset after the last round");
        expect_true(ship_visible && !can_fire && !enemies_active, "WIN: ship shown, no firing, enemies off");
        wait_frames(3);
        check(S_WIN, 3, MAX_WAVE, "WIN waits for Start");
        formation_empty = 1'b0;
        press_start();
        check(S_TITLE, 3, MAX_WAVE, "Start in WIN -> TITLE");
        wait_frames(1);   // Start released for a frame
        press_start();
        check(S_ROUND, 3, 1, "new game after a win starts at wave 1");

        $display("----");
        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("%0d TEST(S) FAILED", errors);
        $finish;
    end

endmodule
