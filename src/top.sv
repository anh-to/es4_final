module top (
    input  wire clk12,
    output wire pll_locked,

    output wire hsync,
    output wire vsync,
    output wire valid_test,
    output wire [5:0] rgb,

    input  wire data,
    output wire latch,
    output wire nes_clock
);

    // TEMPORARY: until the enemies and collisions exist (Teammate 3), the
    // B and Select buttons stand in for the game events, so every screen
    // can be tested:  B = "ship got hit",  Select = "wave cleared".
    // Set to 0 once player_hit and formation_empty come from real logic.
    localparam logic DEBUG_KEYS = 1'b1;

    // Max player bullets on screen. Each new press of A fires one bullet
    // (holding A fires only once). Change here only; player and pattern_gen follow.
    localparam int NUM_BULLETS = 4;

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

    vga vga_inst (
        .clk(pixel_clk),
        .row(row),
        .col(col),
        .hsync(hsync),
        .vsync(vsync),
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
    wire real_player_hit      = 1'b0;   // TODO: diver or enemy bullet hit the ship
    wire real_formation_empty = 1'b0;   // TODO: (alive == 0) && (dv_on == 0)

    // Debug stand-ins: B gives one hit per press, Select holds "wave cleared".
    logic b_prev = 1'b0;
    always_ff @(posedge pixel_clk)
        if (frame_tick) b_prev <= buttons[6];
    wire debug_hit = frame_tick && buttons[6] && !b_prev;

    wire player_hit      = DEBUG_KEYS ? debug_hit  : real_player_hit;
    wire formation_empty = DEBUG_KEYS ? buttons[5] : real_formation_empty;

    // ---------------- game state machine ----------------
    wire [2:0] game_state;
    wire [1:0] lives;
    wire [3:0] wave;              // for the "ROUND N" text later
    wire       ship_visible;
    wire       can_move;
    wire       can_fire;
    wire       enemies_active;    // for the formation / divers later
    wire       new_game;          // for the score later
    wire       round_reset;
    wire       hit_reset;
    wire       respawn;

    game_fsm fsm_inst (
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
        .new_game(new_game),
        .round_reset(round_reset),
        .hit_reset(hit_reset),
        .respawn(respawn)
    );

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
        .pb_clear({NUM_BULLETS{hit_reset}}),     // a hit clears every bullet
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .start_press(start_press)
    );

    // ---------------- graphics ----------------
    // All coordinate conversion and color selection live in pattern_gen.
    pattern_gen #(.NUM_BULLETS(NUM_BULLETS)) graphics_inst (
        .clk(pixel_clk),
        .frame_tick(frame_tick),
        .row(row),
        .col(col),
        .valid(valid),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .ship_visible(ship_visible),
        .game_state(game_state),
        .lives(lives),
        .rgb(rgb)
    );

endmodule