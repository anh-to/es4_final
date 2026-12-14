// game_fsm.sv
// Top-level game state machine for the FPGA Galaga clone (ES 4 final project).
//
// States:
//   TITLE       title screen, waiting for Start
//   ROUND_START "Round N" screen for 5 s; ship can move, no firing, no enemies
//   PLAY        normal gameplay
//   HIT         ship was hit: everything frozen for 2 s while the explosion plays
//   GAME_OVER   waiting for Start to go back to TITLE
//   WIN         the last round (MAX_WAVE, the boss round) was cleared;
//               waiting for Start to go back to TITLE
//
// All state changes happen on frame_tick (once per frame, at the start of
// vertical blank). player_hit is a 1-clock pulse that can arrive at any time
// during the frame, so it is latched in hit_pending until the next frame_tick.

`timescale 1ns/1ps

module game_fsm #(
    parameter int ROUND_FRAMES  = 300,  // 5 s "Round N" screen
    parameter int HIT_FRAMES    = 120,  // 2 s freeze after the ship is hit
    parameter int INVULN_FRAMES = 180,  // 3 s invincibility after respawn (max 255)
    parameter int MAX_WAVE      = 5     // last round (the boss round); clearing it wins
) (
    input  logic       clk,
    input  logic       rst,              // synchronous, active high (tie to 0 in top)
    input  logic       frame_tick,       // 1-clock pulse at start of vblank
    input  logic       start_btn,        // Start button level, 1 = pressed
    input  logic       player_hit,       // 1-clock pulse from collision logic
    input  logic       formation_empty,  // level: this round is cleared (top.sv: all enemies
                                         // shot, or the boss defeated in the boss round)

    output logic [2:0] state,            // see S_* codes below
    output logic [1:0] lives,
    output logic [3:0] wave,             // 1 on a new game, +1 each round, up to MAX_WAVE
    output logic       ship_visible,     // blinks during invincibility
    output logic       can_move,         // ship may move
    output logic       can_fire,         // ship may fire
    output logic       enemies_active,   // formation sways, divers launch
    output logic       vulnerable,       // PLAY and not invincible: the ship can be hit

    // 1-clock pulses, issued on the frame_tick where the transition happens
    output logic       new_game,         // reset score to 0
    output logic       round_reset,      // set all alive bits, reset formation, clear bullets
    output logic       hit_reset,        // clear bullets, send divers back to the formation
    output logic       respawn           // ship back to bottom center
);

    // State codes (copy these into the HUD / text writer)
    localparam logic [2:0] S_TITLE     = 3'd0;
    localparam logic [2:0] S_ROUND     = 3'd1;
    localparam logic [2:0] S_PLAY      = 3'd2;
    localparam logic [2:0] S_HIT       = 3'd3;
    localparam logic [2:0] S_GAME_OVER = 3'd4;
    localparam logic [2:0] S_WIN       = 3'd5;

    logic [8:0] state_timer;   // frames since entering ROUND_START or HIT
    logic [7:0] invuln_timer;  // frames of invincibility left
    logic       hit_pending;   // a player_hit pulse arrived since the last frame_tick
    logic       start_prev;    // Start level at the previous frame_tick

    logic hit_now, start_pressed;
    assign hit_now       = hit_pending | player_hit;
    assign start_pressed = start_btn & ~start_prev;  // rising edge, frame by frame

    always_ff @(posedge clk) begin
        // pulses are low unless set below
        new_game    <= 1'b0;
        round_reset <= 1'b0;
        hit_reset   <= 1'b0;
        respawn     <= 1'b0;

        if (player_hit)
            hit_pending <= 1'b1;

        if (rst) begin
            state        <= S_TITLE;
            lives        <= 2'd0;
            wave         <= 4'd0;
            state_timer  <= 9'd0;
            invuln_timer <= 8'd0;
            hit_pending  <= 1'b0;
            start_prev   <= 1'b0;
        end else if (frame_tick) begin
            start_prev  <= start_btn;
            hit_pending <= 1'b0;  // consumed this frame (hit_now includes it)

            if (state_timer != 9'h1FF)
                state_timer <= state_timer + 9'd1;
            if (invuln_timer != 8'd0)
                invuln_timer <= invuln_timer - 8'd1;

            case (state)
                S_TITLE: begin
                    if (start_pressed) begin
                        state       <= S_ROUND;
                        lives       <= 2'd3;
                        wave        <= 4'd1;
                        state_timer <= 9'd0;
                        new_game    <= 1'b1;
                        round_reset <= 1'b1;
                    end
                end

                S_ROUND: begin
                    if (state_timer == 9'(ROUND_FRAMES - 1))
                        state <= S_PLAY;
                end

                S_PLAY: begin
                    // a hit wins a tie with formation_empty
                    if (hit_now && invuln_timer == 8'd0) begin
                        hit_reset <= 1'b1;
                        if (lives > 2'd1) begin
                            state       <= S_HIT;
                            lives       <= lives - 2'd1;
                            state_timer <= 9'd0;
                        end else begin
                            state <= S_GAME_OVER;
                            lives <= 2'd0;
                        end
                    end else if (formation_empty) begin
                        if (wave >= 4'(MAX_WAVE)) begin
                            state <= S_WIN;          // last round cleared
                        end else begin
                            state       <= S_ROUND;
                            state_timer <= 9'd0;
                            round_reset <= 1'b1;
                            wave        <= wave + 4'd1;
                        end
                    end
                end

                S_HIT: begin
                    if (state_timer == 9'(HIT_FRAMES - 1)) begin
                        state        <= S_PLAY;
                        respawn      <= 1'b1;
                        invuln_timer <= INVULN_FRAMES[7:0];
                    end
                end

                S_GAME_OVER, S_WIN: begin
                    if (start_pressed)
                        state <= S_TITLE;
                end

                default: state <= S_TITLE;
            endcase
        end
    end

    // Ship shows during ROUND_START, PLAY and WIN; while invincible it blinks,
    // switching every 8 frames (bit 3 of the countdown).
    assign ship_visible   = (state == S_ROUND) || (state == S_WIN) ||
                            (state == S_PLAY && (invuln_timer == 8'd0 || invuln_timer[3]));
    assign can_move       = (state == S_ROUND) || (state == S_PLAY) || (state == S_WIN);
    assign can_fire       = (state == S_PLAY);
    assign enemies_active = (state == S_PLAY);
    assign vulnerable     = (state == S_PLAY) && (invuln_timer == 8'd0);

endmodule