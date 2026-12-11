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
    wire in_player = ship_visible &&
        (gx >= player_x) && (gx < player_x + 9'd16) &&
        (gy >= SHIP_Y) && (gy < SHIP_Y + 9'd16);
    wire [8:0] dx = gx - player_x;
    wire [8:0] dy = gy - SHIP_Y;

    // ---- enemy formation: 4 rows x 8 columns of 16x16 cells ----
    // pixel - formation offset -> grid cell -> alive bit (-> sprite ROM in stage 2)
    // rows 0-1 are Goei, rows 2-3 are bees
    wire [8:0] form_rx = gx - form_x;
    wire [8:0] form_ry = gy - FORM_Y;
    wire in_form_grid = enemies_visible &&
        (gx >= form_x) && (form_rx < 9'd128) &&
        (gy >= FORM_Y) && (form_ry < 9'd64);
    wire [4:0] form_cell = {form_ry[5:4], form_rx[6:4]};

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
    logic       a_valid, a_text_on, a_bullet, a_player, a_enemy, a_goei, a_flap, a_border, a_star;
    logic [5:0] a_text_rgb;
    logic [3:0] a_dx, a_dy, a_form_rx, a_form_ry, a_star_pixel;

    always_ff @(posedge clk) begin
        a_valid      <= valid;
        a_text_on    <= text_on;
        a_text_rgb   <= text_rgb;
        a_bullet     <= in_bullet;
        a_player     <= in_player;
        a_dx         <= dx[3:0];
        a_dy         <= dy[3:0];
        a_enemy      <= in_form_grid && form_alive[form_cell];
        a_goei       <= ~form_ry[5];          // rows 0-1
        a_flap       <= flap;
        a_form_rx    <= form_rx[3:0];
        a_form_ry    <= form_ry[3:0];
        a_border     <= on_border;
        a_star       <= star_on && in_playfield;
        a_star_pixel <= star_pixel;
    end

    // ================= stage 2: sprite ROMs =================
    wire [3:0] sprite_pixel;
    wire [3:0] bee_pixel, goei_a_pixel, goei_b_pixel;

    sprite_rom SPRITE (
        .addr({4'd0, a_dy, a_dx}),
        .pixel(sprite_pixel)
    );

    sprite_rom #(.FILE("bee.mem")) SPRITE_BEE (
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(bee_pixel)
    );

    sprite_rom #(.FILE("goei_a.mem")) SPRITE_GOEI_A (   // wings open
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(goei_a_pixel)
    );

    sprite_rom #(.FILE("goei_b.mem")) SPRITE_GOEI_B (   // wings closed
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(goei_b_pixel)
    );

    wire [3:0] enemy_pixel = !a_goei ? bee_pixel :
                             (a_flap ? goei_b_pixel : goei_a_pixel);

    // stage 2 -> 3 registers
    logic       b_valid, b_text_on, b_bullet, b_player, b_enemy, b_border, b_star;
    logic [5:0] b_text_rgb;
    logic [3:0] b_sprite_pixel, b_enemy_pixel, b_star_pixel;

    always_ff @(posedge clk) begin
        b_valid        <= a_valid;
        b_text_on      <= a_text_on;
        b_text_rgb     <= a_text_rgb;
        b_bullet       <= a_bullet;
        b_player       <= a_player && (sprite_pixel != 4'h0);   // 0 = transparent
        b_sprite_pixel <= sprite_pixel;
        b_enemy        <= a_enemy && (enemy_pixel != 4'h0);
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

    // Priority: text, bullets, player, enemies, border, starfield.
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