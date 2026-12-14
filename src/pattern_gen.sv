module pattern_gen #(
    parameter int         NUM_BULLETS = 8,     // must match player.sv
    parameter logic [8:0] FORM_Y      = 9'd40, // must match formation.sv FORM_Y
    parameter int         NUM_DIVERS  = 3,     // must match divers.sv
    parameter int         NUM_EB      = 4,     // must match divers.sv
    parameter int         BOSS_SIZE   = 64,    // must match final_boss.sv SIZE (power of 2)
    parameter int         NUM_EXPL    = 4      // must match explosions.sv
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

    // from divers.sv
    input  logic [31:0]                 diving,    // these bees are in the air, not in the grid
    input  logic [NUM_DIVERS-1:0]       dv_on,
    input  logic [NUM_DIVERS-1:0][8:0]  dv_x,
    input  logic [NUM_DIVERS-1:0][8:0]  dv_y,
    input  logic [NUM_DIVERS-1:0][3:0]  dv_frame,    // {is_goei, frame}
    input  logic [NUM_DIVERS-1:0]       dv_hflip,
    input  logic [NUM_DIVERS-1:0]       dv_vflip,
    input  logic [NUM_EB-1:0]           eb_on,
    input  logic [NUM_EB-1:0][8:0]      eb_x,
    input  logic [NUM_EB-1:0][8:0]      eb_y,

    // from final_boss.sv (its bullets come in with eb_* from top.sv)
    input  logic [8:0]  boss_x,
    input  logic [8:0]  boss_y,
    input  logic        boss_on,
    input  logic        boss_flash,     // just got hit: draw it white

    // from explosions.sv
    input  logic [NUM_EXPL-1:0]         ex_on,
    input  logic [NUM_EXPL-1:0][8:0]    ex_x,
    input  logic [NUM_EXPL-1:0][8:0]    ex_y,
    input  logic [NUM_EXPL-1:0][2:0]    ex_frame,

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
    wire in_playfield_c = (gx >= 9'd48) && (gx < 9'd272);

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

    // ---- diving enemies: 16x16 sprites anywhere on screen ----
    // The subtraction wraps mod 512, so a bee partly above the top edge
    // (y = 496..511) still draws its bottom rows. Lowest index on top.
    // The result is the pixel's address in the diver ROM (frame, row, column,
    // with mirroring), which goes to block RAM; the pixel comes out in stage 2
    // next to the other ROMs.
    // To keep the path into the RAM short, this is worked out one clock early
    // and registered: each game pixel lasts 2 clocks, so the game x of the
    // NEXT clock is (col + 1) / 2 = gx + col[0].
    wire [8:0] gx_next = gx + {8'd0, col[0]};
    logic        in_diver_c, in_diver;
    logic [11:0] diver_addr_c, diver_addr;
    logic [8:0]  dv_rx, dv_ry;
    always_comb begin
        in_diver_c   = 1'b0;
        diver_addr_c = '0;
        dv_rx = '0;
        dv_ry = '0;
        for (int i = NUM_DIVERS - 1; i >= 0; i--) begin
            dv_rx = gx_next - dv_x[i];
            dv_ry = gy - dv_y[i];
            if (dv_on[i] && (dv_rx < 9'd16) && (dv_ry < 9'd16)) begin
                in_diver_c   = 1'b1;
                diver_addr_c = {dv_frame[i],
                                dv_ry[3:0] ^ {4{dv_vflip[i]}},
                                dv_rx[3:0] ^ {4{dv_hflip[i]}}};
            end
        end
    end
    always_ff @(posedge clk) begin
        in_diver   <= in_diver_c;      // now lines up with gx, gy
        diver_addr <= diver_addr_c;
    end

    // ---- explosions: 16x16, same one-clock-early addressing as the divers ----
    logic        in_expl_c, in_expl;
    logic [10:0] expl_addr_c, expl_addr;
    logic [8:0]  ex_rx, ex_ry;
    always_comb begin
        in_expl_c   = 1'b0;
        expl_addr_c = '0;
        ex_rx = '0;
        ex_ry = '0;
        for (int i = 0; i < NUM_EXPL; i++) begin
            ex_rx = gx_next - ex_x[i];
            ex_ry = gy - ex_y[i];
            if (ex_on[i] && (ex_rx < 9'd16) && (ex_ry < 9'd16)) begin
                in_expl_c   = 1'b1;
                expl_addr_c = {ex_frame[i], ex_ry[3:0], ex_rx[3:0]};
            end
        end
    end
    always_ff @(posedge clk) begin
        in_expl   <= in_expl_c;
        expl_addr <= expl_addr_c;
    end

    // ---- enemy bullets: 2x5, red with a white tip ----
    logic in_ebullet, eb_tip;
    logic [8:0] eb_ry;
    always_comb begin
        in_ebullet = 1'b0;
        eb_tip     = 1'b0;
        eb_ry      = '0;
        for (int j = 0; j < NUM_EB; j++) begin
            eb_ry = gy - eb_y[j];
            if (eb_on[j] && enemies_visible && in_playfield_c &&
                ((gx - eb_x[j]) < 9'd2) && (eb_ry < 9'd5)) begin
                in_ebullet = 1'b1;
                eb_tip     = (eb_ry == 9'd4);
            end
        end
    end

    // ---- boss: BOSS_SIZE x BOSS_SIZE sprite (boss.mem, in block RAM) ----
    // The subtraction wraps mod 512 like the divers, so it can slide in from the top.
    // Like the divers, the RAM address is worked out one clock early (gx_next)
    // and registered, so the pixel comes out in stage 2 with the other ROMs.
    wire [8:0] boss_rx = gx - boss_x;
    wire [8:0] boss_ry = gy - boss_y;
    wire in_boss = boss_on && enemies_visible && in_playfield_c &&
                   (boss_rx < 9'(BOSS_SIZE)) && (boss_ry < 9'(BOSS_SIZE));
    localparam int BOSS_W = $clog2(BOSS_SIZE);
    wire [8:0] boss_rx_next = gx_next - boss_x;
    logic [2*BOSS_W-1:0] boss_addr;
    always_ff @(posedge clk) boss_addr <= {boss_ry[BOSS_W-1:0], boss_rx_next[BOSS_W-1:0]};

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

    wire in_playfield = in_playfield_c;
    wire on_border    = (gx == 9'd47) || (gx == 9'd272);

    // stage 1 -> 2 registers
    logic       a_valid, a_text_on, a_bullet, a_player, a_enemy, a_goei, a_flap, a_border, a_star;
    logic       a_diver, a_ebullet, a_eb_tip, a_expl;
    logic       a_boss, a_boss_flash;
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
        a_enemy      <= in_form_grid && form_alive[form_cell] && !diving[form_cell];
        a_diver      <= in_diver && enemies_visible && in_playfield_c;
        a_expl       <= in_expl && in_playfield_c;
        a_ebullet    <= in_ebullet;
        a_eb_tip     <= eb_tip;
        a_goei       <= ~form_ry[5];          // rows 0-1
        a_flap       <= flap;
        a_form_rx    <= form_rx[3:0];
        a_form_ry    <= form_ry[3:0];
        a_border     <= on_border;
        a_star       <= star_on && in_playfield;
        a_star_pixel <= star_pixel;
        a_boss       <= in_boss;
        a_boss_flash <= boss_flash;
    end

    // ================= stage 2: sprite ROMs =================
    wire [3:0] sprite_pixel;
    wire [3:0] bee_pixel, bee_b_pixel, goei_a_pixel, goei_b_pixel;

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

    sprite_rom #(.FILE("bee_b.mem")) SPRITE_BEE_B (     // bee wings closed
        .addr({4'd0, a_form_ry, a_form_rx}),
        .pixel(bee_b_pixel)
    );

    // diving enemy frames: 16 x 256 pixels in block RAM (bee frames 0-7,
    // Goei frames 8-15), read with the address from stage 1, so diver_pixel
    // lines up with the other stage-2 signals
    logic [3:0] diver_rom [0:4095];
    logic [3:0] diver_pixel;
    initial begin
        $readmemh("bee_dive.mem",  diver_rom, 0,    2047);
        $readmemh("goei_dive.mem", diver_rom, 2048, 4095);
    end
    always_ff @(posedge clk) diver_pixel <= diver_rom[diver_addr];

    // boss pixels in block RAM, read with the address from stage 1
    logic [3:0] boss_rom [0:BOSS_SIZE*BOSS_SIZE-1];
    logic [3:0] boss_pixel;
    initial $readmemh("boss.mem", boss_rom);
    always_ff @(posedge clk) boss_pixel <= boss_rom[boss_addr];

    // explosion frames: 5 x 256 pixels in block RAM (enemydeath1..5.mem)
    logic [3:0] expl_rom [0:1279];
    logic [3:0] expl_pixel;
    initial begin
        $readmemh("enemydeath1.mem", expl_rom, 0,    255);
        $readmemh("enemydeath2.mem", expl_rom, 256,  511);
        $readmemh("enemydeath3.mem", expl_rom, 512,  767);
        $readmemh("enemydeath4.mem", expl_rom, 768,  1023);
        $readmemh("enemydeath5.mem", expl_rom, 1024, 1279);
    end
    always_ff @(posedge clk) expl_pixel <= expl_rom[expl_addr];
    wire expl_visible = a_expl && (expl_pixel != 4'h0);   // 0 = transparent

    wire [3:0] enemy_pixel = !a_goei ? (a_flap ? bee_b_pixel  : bee_pixel) :
                                       (a_flap ? goei_b_pixel : goei_a_pixel);

    // stage 2 -> 3 registers
    logic       b_valid, b_text_on, b_bullet, b_player, b_enemy, b_border, b_star;
    logic       b_ebullet, b_eb_tip;
    logic       b_boss, b_boss_flash;
    logic [3:0] b_boss_pixel;
    logic [5:0] b_text_rgb;
    logic [3:0] b_sprite_pixel, b_enemy_pixel, b_star_pixel;

    always_ff @(posedge clk) begin
        b_valid        <= a_valid;
        b_text_on      <= a_text_on;
        b_text_rgb     <= a_text_rgb;
        b_bullet       <= a_bullet;
        b_player       <= a_player && (sprite_pixel != 4'h0);   // 0 = transparent
        b_sprite_pixel <= sprite_pixel;
        // explosions are drawn over divers, divers over the formation
        b_enemy        <= expl_visible || (a_diver && (diver_pixel != 4'h0)) || (a_enemy && (enemy_pixel != 4'h0));
        b_enemy_pixel  <= expl_visible ? expl_pixel :
                          (a_diver && (diver_pixel != 4'h0)) ? diver_pixel : enemy_pixel;
        b_ebullet      <= a_ebullet;
        b_eb_tip       <= a_eb_tip;
        b_border       <= a_border;
        b_star         <= a_star;
        b_star_pixel   <= a_star_pixel;
        b_boss         <= a_boss && (boss_pixel != 4'h0);   // 0 = transparent
        b_boss_flash   <= a_boss_flash;
        b_boss_pixel   <= boss_pixel;
    end

    // ================= stage 3: palette + priority =================
    wire [5:0] sprite_rgb, enemy_rgb, star_rgb, boss_rgb;
    palette PAL      (.index(b_sprite_pixel), .rgb(sprite_rgb));
    palette PAL_ENEMY(.index(b_enemy_pixel),  .rgb(enemy_rgb));
    palette PAL_STAR (.index(b_star_pixel),   .rgb(star_rgb));
    palette #(.FILE("boss_palette.mem")) PAL_BOSS (.index(b_boss_pixel), .rgb(boss_rgb));

    // Priority: text, bullets, enemy bullets, player, boss, enemies, border, starfield.
    always_comb begin
        rgb = 6'b000000;
        if (b_valid) begin
            if (b_text_on)
                rgb = b_text_rgb;
            else if (b_bullet)
                rgb = 6'b111111;
            else if (b_ebullet)
                rgb = b_eb_tip ? 6'b111111 : 6'b110000;   // red, white tip
            else if (b_player)
                rgb = sprite_rgb;
            else if (b_boss)
                rgb = b_boss_flash ? 6'b111111 : boss_rgb;
            else if (b_enemy)
                rgb = enemy_rgb;
            else if (b_border)
                rgb = 6'b000011;
            else if (b_star)
                rgb = star_rgb;
        end
    end
endmodule