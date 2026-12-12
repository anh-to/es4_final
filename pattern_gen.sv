module pattern_gen #(
    parameter int         NUM_BULLETS = 8,     // must match player.sv
    parameter logic [8:0] FORM_Y      = 9'd40  // must match formation.sv FORM_Y
) (
    input  logic clk,
    input  logic frame_tick,
    input  logic [9:0] row,
    input  logic [9:0] col,
    input  logic valid,
    input  logic [8:0] player_x,
    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    // from formation.sv
    input  logic [8:0]  form_x,         // left edge of the enemy formation
    input  logic [31:0] form_alive,     // bit {row, col}; rows 0-1 Goei, rows 2-3 bees
    input  logic        flap,           // Goei wings: 0 = open, 1 = closed
    input  logic        enemies_visible,// show the formation (PLAY / HIT)

    // from game_fsm
    input  logic       ship_visible,  // 0 hides the ship (title, game over, blinking)
    input  logic [2:0] game_state,    // S_* codes from game_fsm
    input  logic [1:0] lives,
    // from text_layer (Part 7): text is drawn on top of everything
    input  logic       text_on,
    input  logic [5:0] text_rgb,

    output logic [5:0] rgb
);
    wire [8:0] gx = col[9:1];
    wire [8:0] gy = row[9:1];

    // The drawing is a 3-stage pipeline so it fits the 25 MHz pixel clock:
    //   stage 1: where is this pixel? (box checks against ship, bees, bullets, ...)
    //   stage 2: look up the sprite ROMs
    //   stage 3: palette + priority -> rgb
    // rgb therefore comes out 2 clocks after row/col; top.sv delays hsync/vsync
    // by the same amount.

    // ================= stage 1: geometry =================

    // ---- player ship ----
    localparam logic [8:0] SHIP_Y = 9'd220;
    wire in_ship_box =
        (gx >= player_x) && (gx < player_x + 9'd16) &&
        (gy >= SHIP_Y) && (gy < SHIP_Y + 9'd16);
    wire in_player = ship_visible && in_ship_box;
    wire [8:0] dx = gx - player_x;
    wire [8:0] dy = gy - SHIP_Y;

    // ---- death animation: plays on the GAME_OVER screen (lives reached 0),
    // drawn where the ship was. death_anim only counts frames; the pictures are
    // death1.mem .. death4.mem, looked up in stage 2.
    localparam logic [2:0] S_GAME_OVER = 3'd4;
    wire [1:0] death_frame;
    wire       death_done;

    death_anim DEATH (
        .clk(clk),
        .frame_tick(frame_tick),
        .active(game_state == S_GAME_OVER),
        .frame(death_frame),
        .done(death_done)
    );

    wire in_death = (game_state == S_GAME_OVER) && !death_done && in_ship_box;

    // ---- enemy formation: 4 rows x 8 columns of 16x16 cells ----
    // pixel - formation offset -> grid cell -> alive bit (-> sprite ROM in stage 2)
    // rows 0-1 are Goei, rows 2-3 are bees
    wire [8:0] form_rx = gx - form_x;
    wire [8:0] form_ry = gy - FORM_Y;
    wire in_form_grid = enemies_visible &&
        (gx >= form_x) && (form_rx < 9'd128) &&
        (gy >= FORM_Y) && (form_ry < 9'd64);
    wire [4:0] form_cell = {form_ry[5:4], form_rx[6:4]};

    // ---- enemy death animation: a cell explodes when its alive bit goes 1 -> 0 ----
    wire       ex_on;
    wire [2:0] ex_frame;
    enemy_death ENEMY_DEATH (
        .clk(clk),
        .frame_tick(frame_tick),
        .enable(enemies_visible),
        .alive(form_alive),
        .cell_idx(form_cell),
        .on(ex_on),
        .frame(ex_frame)
    );

    // ---- bullets: in_bullet is 1 if this pixel is inside any active bullet ----
    logic in_bullet;
    always_comb begin
        in_bullet = 1'b0;
        for (int i = 0; i < NUM_BULLETS; i++)
            if (pb_on[i] &&
                (gx >= pb_x[i]) && (gx < pb_x[i] + 9'd2) &&
                (gy >= {1'b0, pb_y[i]}) && (gy < {1'b0, pb_y[i]} + 9'd4))
                in_bullet = 1'b1;
    end

    // ---- background: scrolling starfield (background.sv), inside the playfield ----
    // The side margins stay black for the score / lives text.
    logic       star_on;
    logic [3:0] star_pixel;

    background STARS (
        .clk(clk),
        .row(row),
        .col(col),
        .star_on(star_on),
        .star_pixel(star_pixel)
    );

    wire in_playfield = (gx >= 9'd48) && (gx < 9'd272);
    wire on_border    = (gx == 9'd47) || (gx == 9'd272);

    // stage 1 -> 2 registers
    logic       a_valid, a_text_on, a_bullet, a_player, a_death, a_enemy, a_ex, a_goei, a_flap, a_border, a_star;
    logic [5:0] a_text_rgb;
    logic [3:0] a_dx, a_dy, a_form_rx, a_form_ry, a_star_pixel;
    logic [1:0] a_death_frame;
    logic [2:0] a_ex_frame;

    always_ff @(posedge clk) begin
        a_valid       <= valid;
        a_text_on     <= text_on;
        a_text_rgb    <= text_rgb;
        a_bullet      <= in_bullet;
        a_player      <= in_player;
        a_death       <= in_death;
        a_death_frame <= death_frame;
        a_dx          <= dx[3:0];
        a_dy          <= dy[3:0];
        a_enemy       <= in_form_grid && form_alive[form_cell];
        a_ex          <= in_form_grid && ex_on;
        a_ex_frame    <= ex_frame;
        a_goei        <= ~form_ry[5];          // rows 0-1
        a_flap        <= flap;
        a_form_rx     <= form_rx[3:0];
        a_form_ry     <= form_ry[3:0];
        a_border      <= on_border;
        a_star        <= star_on && in_playfield;
        a_star_pixel  <= star_pixel;
    end

    // ================= stage 2: sprite ROMs =================
    wire [3:0] bee1_pixel, bee2_pixel, goei_a_pixel, goei_b_pixel;
    wire [3:0] px_ship, px_d1, px_d2, px_d3, px_d4;

    // player ship and the 4 death frames share the ship's position (a_dx, a_dy)
    sprite_rom #(.FILE("player.mem")) ROM_SHIP (.addr({4'd0, a_dy, a_dx}), .pixel(px_ship));
    sprite_rom #(.FILE("playerdeath1.mem")) ROM_D1   (.addr({4'd0, a_dy, a_dx}), .pixel(px_d1));
    sprite_rom #(.FILE("playerdeath2.mem")) ROM_D2   (.addr({4'd0, a_dy, a_dx}), .pixel(px_d2));
    sprite_rom #(.FILE("playerdeath3.mem")) ROM_D3   (.addr({4'd0, a_dy, a_dx}), .pixel(px_d3));
    sprite_rom #(.FILE("playerdeath4.mem")) ROM_D4   (.addr({4'd0, a_dy, a_dx}), .pixel(px_d4));

    logic [3:0] sprite_pixel;
    always_comb begin
        if (a_death) begin
            case (a_death_frame)
                2'd0:    sprite_pixel = px_d1;
                2'd1:    sprite_pixel = px_d2;
                2'd2:    sprite_pixel = px_d3;
                default: sprite_pixel = px_d4;
            endcase
        end else
            sprite_pixel = px_ship;
    end

    sprite_rom #(.FILE("bee1.mem")) SPRITE_BEE1 (   // wings open
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(bee1_pixel)
    );

    sprite_rom #(.FILE("bee2.mem")) SPRITE_BEE2 (   // wings closed
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(bee2_pixel)
    );

    sprite_rom #(.FILE("goei_a.mem")) SPRITE_GOEI_A (   // wings open
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(goei_a_pixel)
    );

    sprite_rom #(.FILE("goei_b.mem")) SPRITE_GOEI_B (   // wings closed
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(goei_b_pixel)
    );

    wire [3:0] alive_pixel = !a_goei ? (a_flap ? bee2_pixel : bee1_pixel) :
                             (a_flap ? goei_b_pixel : goei_a_pixel);

    // enemy explosion (same 16x16 cell position as the enemy it replaces)
    wire [3:0] ex1_pixel, ex2_pixel, ex3_pixel, ex4_pixel, ex5_pixel;
    sprite_rom #(.FILE("enemydeath1.mem")) ROM_EX1 (.addr({4'd0, a_form_ry, a_form_rx}), .pixel(ex1_pixel));
    sprite_rom #(.FILE("enemydeath2.mem")) ROM_EX2 (.addr({4'd0, a_form_ry, a_form_rx}), .pixel(ex2_pixel));
    sprite_rom #(.FILE("enemydeath3.mem")) ROM_EX3 (.addr({4'd0, a_form_ry, a_form_rx}), .pixel(ex3_pixel));
    sprite_rom #(.FILE("enemydeath4.mem")) ROM_EX4 (.addr({4'd0, a_form_ry, a_form_rx}), .pixel(ex4_pixel));
    sprite_rom #(.FILE("enemydeath5.mem")) ROM_EX5 (.addr({4'd0, a_form_ry, a_form_rx}), .pixel(ex5_pixel));

    logic [3:0] ex_pixel;
    always_comb begin
        case (a_ex_frame)
            3'd0:    ex_pixel = ex1_pixel;
            3'd1:    ex_pixel = ex2_pixel;
            3'd2:    ex_pixel = ex3_pixel;
            3'd3:    ex_pixel = ex4_pixel;
            default: ex_pixel = ex5_pixel;
        endcase
    end

    // a living enemy wins over an explosion if both ever land on the same cell
    wire [3:0] enemy_pixel = a_enemy ? alive_pixel : ex_pixel;

    // stage 2 -> 3 registers
    logic       b_valid, b_text_on, b_bullet, b_player, b_enemy, b_border, b_star;
    logic [5:0] b_text_rgb;
    logic [3:0] b_sprite_pixel, b_enemy_pixel, b_star_pixel;

    always_ff @(posedge clk) begin
        b_valid        <= a_valid;
        b_text_on      <= a_text_on;
        b_text_rgb     <= a_text_rgb;
        b_bullet       <= a_bullet;
        // ship or death sprite; 0 = transparent
        b_player       <= (a_player || a_death) && (sprite_pixel != 4'h0);
        b_sprite_pixel <= sprite_pixel;
        b_enemy        <= (a_enemy || a_ex) && (enemy_pixel != 4'h0);
        b_enemy_pixel  <= enemy_pixel;
        b_border       <= a_border;
        b_star         <= a_star;
        b_star_pixel   <= a_star_pixel;
    end

    // ================= stage 3: palette + priority =================
    wire [5:0] sprite_rgb, enemy_rgb, star_rgb;
    palette PAL      (.index(b_sprite_pixel), .rgb(sprite_rgb));
    palette PAL_ENEMY(.index(b_enemy_pixel),  .rgb(enemy_rgb));
    palette PAL_STAR (.index(b_star_pixel),   .rgb(star_rgb));

    // Priority: text, bullets, player / death animation, enemies, border, starfield.
    always_comb begin
        rgb = 6'b000000;
        if (b_valid) begin
            if (b_text_on)
                rgb = b_text_rgb;
            else if (b_bullet)
                rgb = 6'b111111;
            else if (b_player)
                rgb = sprite_rgb;
            else if (b_enemy)
                rgb = enemy_rgb;
            else if (b_border)
                rgb = 6'b000011;
            else if (b_star)
                rgb = star_rgb;
        end
    end
endmodule