module top (
    input  wire clk12,
    output wire pll_locked,

    output logic hsync,
    output logic vsync,
    output wire valid_test,
    output logic [5:0] rgb,

    input  wire data,
    output wire latch,
    output wire nes_clock
);

    // TEST KEYS: B = "ship got hit", Select = "wave cleared".
    // They work on top of the real hits (diving bees and their bullets).
    // Set to 0 for the final game.
    localparam logic DEBUG_KEYS = 1'b1;

    // Max player bullets on screen. Each new press of A fires one bullet
    // (holding A fires only once). Change here only; player and pattern_gen follow.
    localparam int NUM_BULLETS = 4;

    // Top of the enemy formation (game pixels): Goei rows at y 40 and 56,
    // bee rows at y 72 and 88.
    localparam logic [7:0] FORM_Y = 8'd40;

    // Diving enemies (bees and Goei) in the air at once, and enemy bullets on screen at once.
    localparam int NUM_DIVERS = 3;
    localparam int NUM_EB     = 4;
    localparam int NUM_EXPL   = 2;   // enemy explosions at once (4 doesn't fit)

    // Rounds: 1-4 are normal (Goei from round 2), round MAX_WAVE is the boss
    // round (final_boss.sv, no formation). Clearing it wins the game.
    localparam int MAX_WAVE = 5;
    localparam int NUM_BB    = 2;    // boss bullets on screen at once (3 doesn't fit)
    localparam int BOSS_SIZE = 64;   // boss sprite is 64x64 (boss.mem must match)

    // ---------------- pixel clock ----------------
    wire pixel_clk;
    wire locked_clk;

    mypll pll_inst (
        .clock_in(clk12),
        .clock_out(pixel_clk),
        .locked(locked_clk)
    );

    assign pll_locked = locked_clk;

    // ---------------- power-on reset ----------------
    // Holds rst high for the first 15 clocks after the FPGA starts,
    // so the game FSM always begins on the title screen.
    logic [3:0] por_count = 4'd0;
    always_ff @(posedge pixel_clk)
        if (por_count != 4'hF) por_count <= por_count + 4'd1;
    wire rst = (por_count != 4'hF);

    // ---------------- VGA timing ----------------
    wire [9:0] row;
    wire [9:0] col;
    wire valid;
    wire hsync_next, vsync_next; 

    vga vga_inst (
        .clk(pixel_clk),
        .row(row),
        .col(col),
        .hsync(hsync_next),        // registered below, with rgb
        .vsync(vsync_next),
        .valid(valid)
    );

    assign valid_test = valid;

    // One cycle at the start of vertical blanking.
    wire frame_tick;
    assign frame_tick = (row == 10'd480) && (col == 10'd0);

    // ---------------- NES controller ----------------
    // {A, B, Select, Start, Up, Down, Left, Right}; 1 = pressed.
    wire [7:0] buttons;

    nes nes_inst (
        .clk(pixel_clk),
        .data(data),
        .latch(latch),
        .nes_clock(nes_clock),
        .buttons(buttons)
    );

    // ---------------- game events ----------------
    // Real sources come later from the collision / formation logic.
    wire real_player_hit;               // a diving bee or an enemy bullet hit the ship
    wire real_formation_empty;          // all enemies shot (divers keep their alive bit)

    // final boss outputs (final_boss.sv, further down)
    wire                    boss_round;       // this is round MAX_WAVE
    wire [8:0]              boss_x, boss_y;
    wire                    boss_on, boss_flash;
    wire [NUM_BB-1:0]       bb_on;
    wire [NUM_BB-1:0][8:0]  bb_x, bb_y;
    wire [NUM_BULLETS-1:0]  boss_pb_clear;
    wire                    boss_killed;      // 1-clock pulse when the boss dies (for the score)
    wire                    boss_defeated;    // boss gone: round cleared
    wire                    boss_player_hit;  // a boss bullet hit the ship

    // Debug stand-ins: B gives one hit per press, Select holds "wave cleared".
    logic b_prev = 1'b0;
    always_ff @(posedge pixel_clk)
        if (frame_tick) b_prev <= buttons[6];
    wire debug_hit = frame_tick && buttons[6] && !b_prev;

    wire player_hit      = real_player_hit || boss_player_hit;
    // Round cleared: all enemies shot, or in the boss round, the boss defeated.
    // Select still forces "wave cleared" while DEBUG_KEYS is on.
    wire round_cleared   = boss_round ? boss_defeated : real_formation_empty;
    wire formation_empty = round_cleared || (DEBUG_KEYS && buttons[5]);

    // ---------------- game state machine ----------------
    wire [2:0] game_state;
    wire [1:0] lives;
    wire [3:0] wave;              // for the "ROUND N" text later
    wire       ship_visible;
    wire       can_move;
    wire       can_fire;
    wire       enemies_active;    // formation sways, divers launch
    wire       vulnerable;        // ship can be hit (not blinking)
    wire       new_game;          // for the score later
    wire       round_reset;
    wire       hit_reset;
    wire       respawn;
    assign boss_round = (wave == 4'(MAX_WAVE));

    game_fsm #(.MAX_WAVE(MAX_WAVE)) fsm_inst (
        .clk(pixel_clk),
        .rst(rst),
        .frame_tick(frame_tick),
        .start_btn(buttons[4]),
        .player_hit(player_hit),
        .formation_empty(formation_empty),
        .state(game_state),
        .lives(lives),
        .wave(wave),
        .ship_visible(ship_visible),
        .can_move(can_move),
        .can_fire(can_fire),
        .enemies_active(enemies_active),
        .vulnerable(vulnerable),
        .new_game(new_game),
        .round_reset(round_reset),
        .hit_reset(hit_reset),
        .respawn(respawn)
    );

    wire [NUM_BULLETS-1:0] form_pb_clear;
    wire [NUM_BULLETS-1:0] dv_pb_clear;
    wire [31:0]            diving;
    wire [31:0]            dv_kill_mask;

    // ---------------- player state ----------------
    wire [8:0] player_x;
    wire [NUM_BULLETS-1:0][8:0] pb_x;
    wire [NUM_BULLETS-1:0][7:0] pb_y;
    wire [NUM_BULLETS-1:0]      pb_on;
    wire start_press;   // unused: game_fsm does its own Start edge detection

    player #(.NUM_BULLETS(NUM_BULLETS)) player_inst (
        .clk(pixel_clk),
        .reset(rst || round_reset || respawn),   // ship to center, bullets cleared
        .frame_tick(frame_tick),
        .play(can_move),
        .fire_enable(can_fire),
        .buttons(buttons),
        .pb_clear({NUM_BULLETS{hit_reset}} | form_pb_clear | dv_pb_clear | boss_pb_clear), // ship hit: all; enemy hit: that one
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .start_press(start_press)
    );

    // ---------------- enemy formation ----------------
    // rows 0-1 Goei (round 2 on), rows 2-3 bees
    wire [8:0]             form_x;
    wire [31:0]            form_alive;
    wire                   flap;
    wire [8:0]             form_kill_x, form_kill_y;
    wire [8:0]             dv_kill_x, dv_kill_y;
    wire                   form_killed;    // 1-clock pulse per enemy shot in the formation
    wire                   form_killed_goei; // with form_killed: 1 = Goei, 0 = bee
    wire                   enemy_killed;   // any enemy shot (for the score)
    wire                   killed_goei;    // with enemy_killed: 1 = Goei, 0 = bee
    wire                   enemies_visible = (game_state == 3'd2) || (game_state == 3'd3);  // PLAY, HIT

    formation #(.NUM_BULLETS(NUM_BULLETS), .FORM_Y(FORM_Y)) formation_inst (
        .clk(pixel_clk),
        .reset(rst || round_reset),          // full formation every new round
        .frame_tick(frame_tick),
        .active(enemies_active),
        .goei_enable(wave >= 4'd2),          // Goei from round 2 on
        .no_enemies(boss_round),             // the boss fights alone
        .diving(diving),
        .kill_mask(dv_kill_mask),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .form_x(form_x),
        .alive(form_alive),
        .flap(flap),
        .empty(real_formation_empty),
        .pb_clear(form_pb_clear),
        .killed(form_killed),
        .killed_goei(form_killed_goei),
        .kill_x(form_kill_x),
        .kill_y(form_kill_y)
    );

    // ---------------- diving enemies (bees + Goei) + enemy bullets ----------------
    wire [NUM_DIVERS-1:0]       dv_on;
    wire [NUM_DIVERS-1:0][8:0]  dv_x;
    wire [NUM_DIVERS-1:0][8:0]  dv_y;
    wire [NUM_DIVERS-1:0][3:0]  dv_frame;
    wire [NUM_DIVERS-1:0]       dv_hflip, dv_vflip;
    wire [NUM_EB-1:0]           eb_on;
    wire [NUM_EB-1:0][8:0]      eb_x, eb_y;
    wire                        dv_killed;
    wire                        dv_killed_goei;

    divers #(.NUM_DIVERS(NUM_DIVERS), .NUM_BULLETS(NUM_BULLETS), .NUM_EB(NUM_EB),
             .FORM_Y(FORM_Y)) divers_inst (
        .clk(pixel_clk),
        .reset(rst || round_reset),
        .frame_tick(frame_tick),
        .active(enemies_active),
        .hit_reset(hit_reset),
        .vulnerable(vulnerable),
        .flap(flap),
        .form_x(form_x),
        .alive(form_alive),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .dv_on(dv_on),
        .dv_x(dv_x),
        .dv_y(dv_y),
        .dv_frame(dv_frame),
        .dv_hflip(dv_hflip),
        .dv_vflip(dv_vflip),
        .eb_on(eb_on),
        .eb_x(eb_x),
        .eb_y(eb_y),
        .diving(diving),
        .kill_mask(dv_kill_mask),
        .pb_clear(dv_pb_clear),
        .killed(dv_killed),
        .killed_goei(dv_killed_goei),
        .player_hit(real_player_hit),
        .kill_x(dv_kill_x),
        .kill_y(dv_kill_y)
    );

    // ---------------- enemy death explosions ----------------
    wire [NUM_EXPL-1:0]      ex_on;
    wire [NUM_EXPL-1:0][8:0] ex_x, ex_y;
    wire [NUM_EXPL-1:0][2:0] ex_frame;

    explosions #(.NUM_EXPL(NUM_EXPL)) explosions_inst (
        .clk(pixel_clk),
        .reset(rst || new_game),   // not round_reset: the last kill must finish
        .frame_tick(frame_tick),
        .a_kill(form_killed), .a_x(form_kill_x), .a_y(form_kill_y),
        .b_kill(dv_killed),   .b_x(dv_kill_x),   .b_y(dv_kill_y),
        .ex_on(ex_on),
        .ex_x(ex_x),
        .ex_y(ex_y),
        .ex_frame(ex_frame)
    );

    // ---------------- final boss (round MAX_WAVE) ----------------
    final_boss #(.SIZE(BOSS_SIZE), .NUM_BULLETS(NUM_BULLETS), .NUM_BB(NUM_BB)) boss_inst (
        .clk(pixel_clk),
        .reset(rst || round_reset),
        .enable(boss_round),
        .frame_tick(frame_tick),
        .active(enemies_active),
        .hit_reset(hit_reset),
        .vulnerable(vulnerable),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .boss_x(boss_x),
        .boss_y(boss_y),
        .boss_on(boss_on),
        .boss_flash(boss_flash),
        .bb_on(bb_on),
        .bb_x(bb_x),
        .bb_y(bb_y),
        .pb_clear(boss_pb_clear),
        .killed(boss_killed),
        .defeated(boss_defeated),
        .player_hit(boss_player_hit)
    );

    assign enemy_killed = form_killed || dv_killed;
    assign killed_goei  = (form_killed && form_killed_goei) || (dv_killed && dv_killed_goei);

    // ---------------- text / HUD (Part 7) ----------------
    // text_writer rewrites the score, lives, round and screen messages into the
    // tile map once per frame; text_layer draws them over the game picture.
    wire [19:0] score_bcd;
    score score_inst (
        .clk(pixel_clk),
        .reset(new_game),
        .add(enemy_killed),
        .is_goei(killed_goei),
        .boss(boss_killed), 
        .score_bcd(score_bcd)
    );
    wire        tm_we;
    wire [10:0] tm_addr;
    wire [7:0]  tm_data;
    wire        text_on;
    wire [5:0]  text_rgb;

    text_writer #(.BOSS_WAVE(4'(MAX_WAVE))) text_writer_inst (
        .clk(pixel_clk),
        .frame_tick(frame_tick),
        .game_state(game_state),
        .lives(lives),
        .wave(wave),
        .score_bcd(score_bcd),
        .we(tm_we),
        .waddr(tm_addr),
        .wdata(tm_data)
    );

    text_layer text_layer_inst (
        .clk(pixel_clk),
        .row(row),
        .col(col),
        .we(tm_we),
        .waddr(tm_addr),
        .wdata(tm_data),
        .text_on(text_on),
        .text_rgb(text_rgb)
    );

    // ---------------- graphics ----------------
    wire [5:0] rgb_next;
    // All coordinate conversion and color selection live in pattern_gen.
    pattern_gen #(.NUM_BULLETS(NUM_BULLETS), .FORM_Y({1'b0, FORM_Y}),
                  .NUM_DIVERS(NUM_DIVERS), .NUM_EB(NUM_EB + NUM_BB),
                  .BOSS_SIZE(BOSS_SIZE), .NUM_EXPL(NUM_EXPL)) graphics_inst (
        .clk(pixel_clk),
        .frame_tick(frame_tick),
        .row(row),
        .col(col),
        .valid(valid),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .form_x(form_x),
        .form_alive(form_alive),
        .flap(flap),
        .enemies_visible(enemies_visible),
        .diving(diving),
        .dv_on(dv_on),
        .dv_x(dv_x),
        .dv_y(dv_y),
        .dv_frame(dv_frame),
        .dv_hflip(dv_hflip),
        .dv_vflip(dv_vflip),
        .eb_on({bb_on, eb_on}),             // boss bullets drawn like enemy bullets
        .eb_x({bb_x, eb_x}),
        .eb_y({bb_y, eb_y}),
        .boss_x(boss_x),
        .boss_y(boss_y),
        .boss_on(boss_on),
        .boss_flash(boss_flash),
        .ex_on(ex_on),
        .ex_x(ex_x),
        .ex_y(ex_y),
        .ex_frame(ex_frame),
        .ship_visible(ship_visible),
        .game_state(game_state),
        .lives(lives),
        .text_on(text_on),
        .text_rgb(text_rgb),
        .rgb(rgb_next)
    );
    // Register the VGA outputs so the pins only change on the clock edge.
    // Without this, glitches at tile boundaries show up as thin vertical lines.
    // pattern_gen is a 3-stage pipeline (rgb comes out 2 clocks after row/col),
    // so hsync/vsync go through 2 extra registers to stay lined up with rgb.
    logic [1:0] hsync_d, vsync_d;
    always_ff @(posedge pixel_clk) begin
        rgb     <= rgb_next;
        hsync_d <= {hsync_d[0], hsync_next};
        vsync_d <= {vsync_d[0], vsync_next};
        hsync   <= hsync_d[1];
        vsync   <= vsync_d[1];
    end

endmodule