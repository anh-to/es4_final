// final_boss.sv
// The boss for the last round (round 5 of 5). Based on Bryan's first version
// (fly in, pause, move).
//
// The boss is a SIZE x SIZE sprite (64x64 by default): boss.mem (SIZE*SIZE
// 4-bit pixels, row by row, 0 = transparent) with its own 16 colors in
// boss_palette.mem, drawn by pattern_gen. tools/convert_boss.py makes both
// files from a photo.
// It takes BOSS_HP hits. Each hit flashes it white for a few frames; the last
// hit makes it blink for about 1 s, then it's gone and `defeated` goes high,
// which clears the round (top.sv sends that to game_fsm as "wave cleared").
//
// Movement (game pixels, boss_x / boss_y = top-left corner):
//   ENTER : comes down from above the screen (y = 512 - SIZE wraps to -SIZE) to y = TOP_Y
//   SWAY  : slides left and right across the playfield, 1 px per frame
//   DOWN  : every SWOOP_FRAMES it swoops down 2 px per frame to y = BOTTOM_Y,
//           steering toward the ship's x
//   UP    : climbs back to TOP_Y at 1 px per frame, then sways again
// At the bottom of a swoop (BOTTOM_Y + SIZE = 236) it reaches the ship's row
// (y 220..235), so touching the boss costs a life. It also drops a bullet
// straight down from its center every FIRE_FRAMES (up to NUM_BB on screen at once).
//
// Collisions run one check per clock right after each frame_tick (after
// player.sv has moved the bullets), in a 2-stage pipeline like formation.sv:
//   steps 0 .. NUM_BULLETS-1          player bullet i vs boss   -> pb_clear[i], hp - 1
//   steps NUM_BULLETS .. +NUM_BB-1    boss bullet j vs ship     -> player_hit, bullet removed
//   last step                         boss body vs ship         -> player_hit (the boss survives)
// Ship hits only count while `vulnerable` (PLAY, not blinking).
//
// Everything freezes while `active` is low (ROUND_START, HIT, ...).

module final_boss #(
    parameter int         SIZE         = 64,      // sprite is SIZE x SIZE game pixels
    parameter int         NUM_BULLETS  = 4,       // player bullets, must match player.sv
    parameter int         NUM_BB       = 3,       // boss bullets on screen at once
    parameter logic [7:0] BOSS_HP      = 8'd150,   // hits to kill it (1..255)
    parameter logic [7:0] FIRE_FRAMES  = 8'd40,   // frames between boss shots
    parameter logic [8:0] SWOOP_FRAMES = 9'd240,  // frames of swaying between swoops (4 s)
    parameter logic [3:0] BB_SPEED     = 4'd3     // boss bullet speed, px per frame
) (
    input  logic        clk,
    input  logic        reset,       // power-on reset or a new round
    input  logic        enable,      // sampled on reset: 1 = this is the boss round
    input  logic        frame_tick,
    input  logic        active,      // game FSM enemies_active (PLAY)
    input  logic        hit_reset,   // ship was hit: clear the boss bullets
    input  logic        vulnerable,  // ship can be hit (PLAY and not invincible)

    input  logic [8:0]                  player_x,
    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    output logic [8:0]              boss_x,
    output logic [8:0]              boss_y,      // wraps mod 512 while entering
    output logic                    boss_on,     // draw the boss this frame
    output logic                    boss_flash,  // draw it white (just got hit)
    output logic [NUM_BB-1:0]       bb_on,       // boss bullets (2x5, like enemy bullets)
    output logic [NUM_BB-1:0][8:0]  bb_x,
    output logic [NUM_BB-1:0][8:0]  bb_y,

    output logic [NUM_BULLETS-1:0]  pb_clear,    // to player.sv: remove this bullet
    output logic                    killed,      // 1-clock pulse when the boss dies (score)
    output logic                    defeated,    // level: boss is dead and gone (round cleared)
    output logic                    player_hit   // 1-clock pulse: a boss bullet hit the ship
);

    // ---------------- constants ----------------
    localparam logic [8:0] S        = 9'(SIZE);
    localparam logic [8:0] X_START  = 9'(48 + (224 - SIZE) / 2);   // centered
    localparam logic [8:0] X_MIN    = 9'd52;           // sway limits (playfield is x 48..271)
    localparam logic [8:0] X_MAX    = 9'(268 - SIZE);
    localparam logic [8:0] Y_START  = 9'(512 - SIZE);  // just above the top of the screen
    localparam logic [8:0] TOP_Y    = 9'd32;
    localparam logic [8:0] BOTTOM_Y = 9'(236 - SIZE);  // lowest point of a swoop
    // hit box: the middle of the sprite (the photo's corners are transparent)
    localparam logic [8:0] HB_X0 = 9'(SIZE / 8),  HB_X1 = 9'(SIZE - SIZE / 8);
    localparam logic [8:0] HB_Y0 = 9'(SIZE / 16), HB_Y1 = 9'(SIZE - SIZE / 16);
    localparam logic [8:0] SHIP_Y   = 9'd220;
    localparam logic [8:0] BB_OFF_Y = 9'd236;   // bullets past here are gone

    localparam int NSTEPS = NUM_BULLETS + NUM_BB + 1;   // last step: boss body vs ship
    localparam int STEP_W = $clog2(NSTEPS + 1);
    localparam int BI_W   = (NUM_BULLETS > 1) ? $clog2(NUM_BULLETS) : 1;
    localparam int BB_W   = (NUM_BB      > 1) ? $clog2(NUM_BB)      : 1;

    typedef enum logic [2:0] {
        S_OFF,     // not the boss round
        S_ENTER,
        S_SWAY,
        S_DOWN,
        S_UP,
        S_DYING,   // blinking after the last hit
        S_DONE     // gone: round cleared
    } state_t;

    state_t      state;
    logic [7:0]  hp;
    logic        sway_right;
    logic [8:0]  timer;       // SWAY: frames until the next swoop; DYING: blink time
    logic [7:0]  fire_cnt;
    logic [2:0]  flash_cnt;   // frames of white flash left

    wire alive_state = (state == S_ENTER) || (state == S_SWAY) ||
                       (state == S_DOWN)  || (state == S_UP);
    wire hittable    = (state == S_SWAY) || (state == S_DOWN) || (state == S_UP);
    wire firing      = hittable;

    assign boss_on    = alive_state || (state == S_DYING && timer[2]);
    assign boss_flash = (flash_cnt != 3'd0) || (state == S_DYING);
    assign defeated   = (state == S_DONE);

    // where the swoop steers to: boss center (x + SIZE/2) over the ship
    // center (player_x + 8); the sway limits still apply
    wire [8:0] steer_x = player_x + 9'd8 - S / 2;

    // first free boss bullet slot
    logic [BB_W-1:0] free_bb;
    logic            has_free_bb;
    always_comb begin
        has_free_bb = 1'b0;
        free_bb     = '0;
        for (int j = NUM_BB - 1; j >= 0; j--)
            if (!bb_on[j]) begin
                has_free_bb = 1'b1;
                free_bb     = BB_W'(j);
            end
    end

    // ---------------- collision pipeline ----------------
    logic              scanning;
    logic [STEP_W-1:0] step;

    // stage 1: the pair for this step. Both kinds of check share one datapath:
    // "object" (a bullet) vs "target" (the boss or the ship). The object
    // overlaps the target box if (object - target - lo) mod 512 < width,
    // which takes one subtract and one compare per axis.
    //   player bullet 2x4 vs boss hit box  x+HB_X0..x+HB_X1, y+HB_Y0..y+HB_Y1
    //   boss bullet   2x5 vs ship          x+2..x+13,         y 222..233
    //   ship         16x16 vs boss hit box
    localparam logic [8:0] PB_LO_X = HB_X0 - 9'd1, PB_W_X = HB_X1 - HB_X0 + 9'd1;
    localparam logic [8:0] PB_LO_Y = HB_Y0 - 9'd3, PB_W_Y = HB_Y1 - HB_Y0 + 9'd3;
    localparam logic [8:0] BB_LO_X = 9'd1,         BB_W_X = 9'd13;
    localparam logic [8:0] BB_LO_Y = 9'd218,       BB_W_Y = 9'd16;
    localparam logic [8:0] BD_LO_X = HB_X0 - 9'd15, BD_W_X = HB_X1 - HB_X0 + 9'd15;
    localparam logic [8:0] BD_LO_Y = HB_Y0 - 9'd15, BD_W_Y = HB_Y1 - HB_Y0 + 9'd15;

    logic [BI_W-1:0] pi;
    logic [BB_W-1:0] bj;
    logic            c_pb, c_on;
    logic [8:0]      ox, oy, tx, ty, lox, loy, wx, wy, dx, dy;
    logic            c_geom;

    always_comb begin
        c_pb = (32'(step) < NUM_BULLETS);
        pi   = BI_W'(step);
        bj   = BB_W'(32'(step) - NUM_BULLETS);
        if (c_pb) begin
            ox = pb_x[pi];  oy = {1'b0, pb_y[pi]};  c_on = pb_on[pi] && hittable;
            tx = boss_x;    ty = boss_y;
            lox = PB_LO_X;  loy = PB_LO_Y;  wx = PB_W_X;  wy = PB_W_Y;
        end else if (32'(step) < NUM_BULLETS + NUM_BB) begin
            ox = bb_x[bj];  oy = bb_y[bj];          c_on = bb_on[bj] && vulnerable;
            tx = player_x;  ty = 9'd0;
            lox = BB_LO_X;  loy = BB_LO_Y;  wx = BB_W_X;  wy = BB_W_Y;
        end else begin
            // boss body vs ship
            ox = player_x;  oy = SHIP_Y;            c_on = hittable && vulnerable;
            tx = boss_x;    ty = boss_y;
            lox = BD_LO_X;  loy = BD_LO_Y;  wx = BD_W_X;  wy = BD_W_Y;
        end
        dx = ox - tx - lox;
        dy = oy - ty - loy;
        c_geom = c_on && (dx < wx) && (dy < wy);
    end

    // stage 1 -> 2 registers
    logic            s1_hit, s1_pb, s1_body;
    logic [BI_W-1:0] s1_pi;
    logic [BB_W-1:0] s1_bj;

    initial begin
        state      = S_OFF;
        hp         = BOSS_HP;
        boss_x     = X_START;
        boss_y     = Y_START;
        sway_right = 1'b1;
        timer      = '0;
        fire_cnt   = '0;
        flash_cnt  = '0;
        bb_on      = '0;
        bb_x       = '0;
        bb_y       = '0;
        scanning   = 1'b0;
        step       = '0;
        s1_hit     = 1'b0;
        s1_pb      = 1'b0;
        s1_body    = 1'b0;
        s1_pi      = '0;
        s1_bj      = '0;
        pb_clear   = '0;
        killed     = 1'b0;
        player_hit = 1'b0;
    end

    always_ff @(posedge clk) begin
        pb_clear   <= '0;
        killed     <= 1'b0;
        player_hit <= 1'b0;

        if (reset) begin
            state      <= enable ? S_ENTER : S_OFF;
            hp         <= BOSS_HP;
            boss_x     <= X_START;
            boss_y     <= Y_START;
            sway_right <= 1'b1;
            timer      <= '0;
            fire_cnt   <= '0;
            flash_cnt  <= '0;
            bb_on      <= '0;
            scanning   <= 1'b0;
            s1_hit     <= 1'b0;
        end else begin
            // ---- stage 2: act on the hit found in stage 1 ----
            if (s1_hit) begin
                if (s1_pb) begin
                    if (hp != 8'd0) begin
                        pb_clear[s1_pi] <= 1'b1;
                        flash_cnt       <= 3'd4;
                        hp              <= hp - 8'd1;
                        if (hp == 8'd1) begin
                            state  <= S_DYING;
                            timer  <= '0;
                            killed <= 1'b1;
                        end
                    end
                end else begin
                    if (!s1_body) bb_on[s1_bj] <= 1'b0;   // a bullet hit: remove it
                    player_hit <= 1'b1;
                end
            end

            // ---- stage 1 ----
            s1_hit <= scanning && !frame_tick && c_geom;
            s1_pb  <= c_pb;
            s1_body <= (32'(step) == NSTEPS - 1);
            s1_pi  <= pi;
            s1_bj  <= bj;

            if (frame_tick) begin
                // start the checks on the next clock (after the bullets have moved)
                scanning <= active && (state != S_OFF);
                step     <= '0;

                if (active) begin
                    if (flash_cnt != 3'd0)
                        flash_cnt <= flash_cnt - 3'd1;

                    // ---- boss movement ----
                    case (state)
                        S_ENTER: begin
                            boss_y <= boss_y + 9'd1;
                            if (boss_y == TOP_Y - 9'd1) begin
                                state <= S_SWAY;
                                timer <= '0;
                            end
                        end

                        S_SWAY, S_DOWN: begin
                            if (state == S_SWAY) begin
                                if (sway_right) begin
                                    if (boss_x >= X_MAX) sway_right <= 1'b0;
                                    else                 boss_x <= boss_x + 9'd1;
                                end else begin
                                    if (boss_x <= X_MIN) sway_right <= 1'b1;
                                    else                 boss_x <= boss_x - 9'd1;
                                end
                                if (timer == SWOOP_FRAMES - 9'd1) begin
                                    state <= S_DOWN;
                                    timer <= '0;
                                end else begin
                                    timer <= timer + 9'd1;
                                end
                            end else begin
                                if      (boss_x < steer_x && boss_x < X_MAX) boss_x <= boss_x + 9'd1;
                                else if (boss_x > steer_x && boss_x > X_MIN) boss_x <= boss_x - 9'd1;
                                if (boss_y >= BOTTOM_Y - 9'd2) begin
                                    boss_y <= BOTTOM_Y;
                                    state  <= S_UP;
                                end else begin
                                    boss_y <= boss_y + 9'd2;
                                end
                            end
                        end

                        S_UP: begin
                            boss_y <= boss_y - 9'd1;
                            if (boss_y == TOP_Y + 9'd1)
                                state <= S_SWAY;
                        end

                        S_DYING: begin
                            timer <= timer + 9'd1;
                            if (timer == 9'd63)
                                state <= S_DONE;
                        end

                        default: ;
                    endcase

                    // ---- boss bullets: move, then maybe fire a new one ----
                    for (int j = 0; j < NUM_BB; j++)
                        if (bb_on[j]) begin
                            if (bb_y[j] + 9'(BB_SPEED) >= BB_OFF_Y)
                                bb_on[j] <= 1'b0;
                            else
                                bb_y[j] <= bb_y[j] + 9'(BB_SPEED);
                        end

                    if (firing) begin
                        if (fire_cnt >= FIRE_FRAMES - 8'd1) begin
                            if (has_free_bb) begin
                                fire_cnt        <= '0;
                                bb_on[free_bb]  <= 1'b1;
                                bb_x[free_bb]   <= boss_x + S / 2 - 9'd1;
                                bb_y[free_bb]   <= boss_y + S - 9'd4;
                            end
                        end else begin
                            fire_cnt <= fire_cnt + 8'd1;
                        end
                    end
                end
            end else if (scanning) begin
                if (32'(step) == NSTEPS - 1) scanning <= 1'b0;
                else                         step <= step + 1'b1;
            end

            // ship was hit: boss bullets vanish (the boss stays where it is)
            if (hit_reset)
                bb_on <= '0;
        end
    end

endmodule
