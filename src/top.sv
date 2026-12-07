module top (
    input  wire clk12,
    output wire pll_locked,

    output wire hsync,
    output wire vsync,
    output wire valid_test,
    output logic [5:0] rgb,

    input  wire data,
    output wire latch,
    output wire nes_clock
);

    // ---------------- pixel clock ----------------
    wire pixel_clk;
    wire locked_clk;

    mypll pll_inst (
        .clock_in(clk12),
        .clock_out(pixel_clk),
        .locked(locked_clk)
    );

    assign pll_locked = locked_clk;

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

    // ---------------- TEMPORARY test inputs ----------------
    // Until the collision / enemy logic exists:
    //   B      = fake player_hit (one pulse per press)
    //   Select = fake formation_empty (hold it)
    // Replace these with the real signals, then delete this block.
    logic b_prev = 1'b0;
    always_ff @(posedge pixel_clk)
        b_prev <= buttons[6];

    wire player_hit      = buttons[6] & ~b_prev;
    wire formation_empty = buttons[5];

    // ---------------- game state machine ----------------
    wire [2:0] game_state;
    wire [1:0] lives;
    wire [3:0] wave;
    wire ship_visible, can_move, can_fire, enemies_active;
    wire new_game, round_reset, hit_reset, respawn;

    game_fsm fsm_inst (
        .clk(pixel_clk),
        .rst(1'b0),
        .frame_tick(frame_tick),
        .start_btn(buttons[4]),     // Start level; game_fsm does its own edge detect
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
    wire [1:0][8:0] pb_x;
    wire [1:0][7:0] pb_y;
    wire [1:0] pb_on;
    wire start_press; // not used: game_fsm reads the Start button directly

    player player_inst (
        .clk(pixel_clk),
        .reset(new_game | respawn),             // ship back to center
        .frame_tick(frame_tick),
        .play(1'b1),                        // TODO: player.sv should also take can_fire
        .buttons(buttons),
        .pb_clear({2{round_reset | hit_reset}}),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .start_press(start_press)
    );

    // ---------------- graphics ----------------
    // All coordinate conversion and color selection live in pattern_gen.
    wire [5:0] game_rgb;

    pattern_gen graphics_inst (
        .clk(pixel_clk),
        .frame_tick(frame_tick),
        .row(row),
        .col(col),
        .valid(valid),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .rgb(game_rgb)
    );

    // ---------------- TEMPORARY FSM debug overlay ----------------
    // Top-left corner of the screen:
    //   square 1 (x 8..39):  color = game state
    //   square 2 (x 48..79): white while ship_visible (blinks when invincible)
    //   squares 3-5:         one green square per life
    // Delete this block once the real HUD shows the state.
    logic [5:0] state_color;
    always_comb begin
        case (game_state)
            3'd0:    state_color = 6'b000011;  // TITLE: blue
            3'd1:    state_color = 6'b111100;  // ROUND_START: yellow
            3'd2:    state_color = 6'b001100;  // PLAY: green
            3'd3:    state_color = 6'b110000;  // HIT: red
            3'd4:    state_color = 6'b110011;  // GAME_OVER: magenta
            default: state_color = 6'b111111;
        endcase
    end

    wire in_row = (row >= 10'd8) && (row < 10'd40);
    wire sq1    = in_row && (col >= 10'd8)   && (col < 10'd40);
    wire sq2    = in_row && (col >= 10'd48)  && (col < 10'd80);
    wire life1  = in_row && (col >= 10'd88)  && (col < 10'd104) && (lives >= 2'd1);
    wire life2  = in_row && (col >= 10'd112) && (col < 10'd128) && (lives >= 2'd2);
    wire life3  = in_row && (col >= 10'd136) && (col < 10'd152) && (lives >= 2'd3);

    // TEMPORARY: 8 squares in the middle of the screen, one per button.
    // Left to right: A, B, Select, Start, Up, Down, Left, Right. Green = pressed.
    wire in_btns = (row >= 10'd240) && (row < 10'd256) &&
                   (col >= 10'd256) && (col < 10'd384);
    wire [2:0] btn_idx = col[6:4];
    wire btn_on = buttons[3'd7 - btn_idx];

    always_comb begin
        if (!valid)
            rgb = 6'b000000;
        else if (in_btns)
            rgb = btn_on ? 6'b001100 : 6'b010101;
        else if (sq1)
            rgb = state_color;
        else if (sq2)
            rgb = ship_visible ? 6'b111111 : 6'b000000;
        else if (life1 || life2 || life3)
            rgb = 6'b001100;
        else
            rgb = game_rgb;
    end

endmodule