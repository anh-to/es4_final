// Diving enemies -- bees (Zako, rows 2-3) and Goei (rows 0-1, round 2 on) --
// and the enemy bullets they fire.
//
// Every LAUNCH_FRAMES frames during PLAY, one random enemy from the formation
// peels off and dives, as in the arcade:
//
//   PEEL   : flies up out of its slot and loops outward 180 degrees
//            (left-half enemies loop to the left, right-half to the right)
//   DIVE   : heads down toward the ship and fires 2 shots
//              bee : steep dive, at most 30 degrees off straight down,
//                    turns one step every 4 frames
//              Goei: shallow dive, up to 60 degrees off straight down,
//                    turns every 2 frames (twice as fast), and once it is
//                    near the ship's x it weaves side to side, so it is
//                    harder to hit and spends more time on screen
//   RETURN : after leaving the bottom of the screen it comes back in from the
//            top, straight down into its slot (following the sway), and rejoins
//
// Motion uses a heading (24 directions, 15 degrees apart, 0 = up, 6 = right,
// 12 = down, 18 = left) and a fixed speed. Positions are fixed point,
// 1/16 pixel, so slow diagonal speeds work. The pixel part is 9 bits and
// wraps mod 512, so y = 496 means 16 px above the top of the screen.
//
// The heading also picks the sprite: frames 0..6 turn the enemy from facing
// left (frame 0) to facing up (frame 6) in 15 degree steps; the other three
// quarters are the same frames mirrored (hflip / vflip). Frame 7 is the
// wings-closed flap frame for frame 6. dv_frame = {is_goei, frame}:
// frames 0-7 are in bee_dive.mem, 8-15 in goei_dive.mem.
//
// While an enemy is diving, its alive bit stays set (the wave isn't cleared yet)
// and its diving bit is set, so formation.sv doesn't draw it in the grid or
// let bullets hit it there; this module does the collisions instead:
//   player bullet vs diver   -> diver dies (kill_mask), bullet removed
//   diver vs ship            -> both die (player_hit pulse)
//   enemy bullet vs ship     -> player_hit pulse
// Ship collisions only count while the ship is vulnerable (PLAY, not
// blinking), so the invincibility frames work.
//
// To save logic, the work is done one step per clock right after each
// frame_tick, sharing one datapath (a frame is 420,000 clocks; this takes ~25):
//   steps 0 .. NUM_DIVERS     move diver 0, 1, 2 ... (load one, update the one before)
//   step  NUM_DIVERS + 1      launch a new diver, move / fire enemy bullets
//   then                      collision checks, one pair per clock:
//                             every player bullet vs every diver,
//                             every diver vs the ship, every enemy bullet vs the ship
// The collision check is a 3-stage pipeline (pick the pair, compare, act).

module divers #(
    parameter int         NUM_DIVERS    = 3,      // bees in the air at once
    parameter int         NUM_BULLETS   = 4,      // player bullets, must match player.sv
    parameter int         NUM_EB        = 4,      // enemy bullets on screen at once
    parameter logic [7:0] FORM_Y        = 8'd40,  // must match formation.sv
    parameter logic [7:0] LAUNCH_FRAMES = 8'd80,  // frames between dives
    parameter logic [3:0] EB_SPEED      = 4'd3    // enemy bullet speed, px per frame
) (
    input  logic        clk,
    input  logic        reset,       // power-on reset or a new round
    input  logic        frame_tick,
    input  logic        active,      // game FSM enemies_active (PLAY)
    input  logic        hit_reset,   // ship was hit: divers back to the formation
    input  logic        vulnerable,  // ship can be hit (PLAY and not invincible)
    input  logic        flap,        // wing frame from formation.sv

    input  logic [8:0]  form_x,
    input  logic [31:0] alive,
    input  logic [8:0]  player_x,

    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    // to pattern_gen: one 16x16 sprite per diver
    output logic [NUM_DIVERS-1:0]       dv_on,
    output logic [NUM_DIVERS-1:0][8:0]  dv_x,     // left edge, game pixels
    output logic [NUM_DIVERS-1:0][8:0]  dv_y,     // top edge, wraps mod 512
    output logic [NUM_DIVERS-1:0][3:0]  dv_frame, // {is_goei, frame 0-7}
    output logic [NUM_DIVERS-1:0]       dv_hflip,
    output logic [NUM_DIVERS-1:0]       dv_vflip,

    // enemy bullets, 2x5 pixels, move straight down
    output logic [NUM_EB-1:0]           eb_on,
    output logic [NUM_EB-1:0][8:0]      eb_x,
    output logic [NUM_EB-1:0][8:0]      eb_y,

    output logic [31:0]                 diving,     // alive bits that are in the air
    output logic [31:0]                 kill_mask,  // 1-clock: clear these alive bits
    output logic [NUM_BULLETS-1:0]      pb_clear,   // to player.sv: remove this bullet
    output logic                        killed,     // 1-clock pulse per diver shot (score)
    output logic                        killed_goei,// with killed: 1 = it was a Goei, 0 = a bee
    output logic                        player_hit, // 1-clock pulse: ship was hit
    output logic [8:0]                  kill_x,     // with killed: dead diver's top-left corner
    output logic [8:0]                  kill_y
);

    localparam logic [1:0] IDLE = 2'd0, PEEL = 2'd1, DIVE = 2'd2, RETURN = 2'd3;
    localparam logic [8:0] SHIP_Y = 9'd220;
    localparam int DV_W = (NUM_DIVERS  > 1) ? $clog2(NUM_DIVERS)  : 1;
    localparam int EB_W = (NUM_EB      > 1) ? $clog2(NUM_EB)      : 1;
    localparam int BI_W = (NUM_BULLETS > 1) ? $clog2(NUM_BULLETS) : 1;

    // sequencer steps after frame_tick
    localparam int ST_LAUNCH = NUM_DIVERS + 1;   // diver updates take steps 0 .. NUM_DIVERS
    localparam int ST_PB     = ST_LAUNCH + 1;                       // bullet x diver pairs
    localparam int ST_SHIP   = ST_PB + NUM_BULLETS * NUM_DIVERS;    // diver vs ship
    localparam int ST_EB     = ST_SHIP + NUM_DIVERS;                // enemy bullet vs ship
    localparam int ST_END    = ST_EB + NUM_EB;
    localparam int STEP_W    = $clog2(ST_END + 1);

    // ---------------- per-diver state ----------------
    logic [1:0]  phase [NUM_DIVERS];
    logic [4:0]  slot  [NUM_DIVERS];   // alive bit = {row, col}; row 0-1 Goei, 2-3 bees
    logic [12:0] xf    [NUM_DIVERS];   // x, 1/16 px
    logic [12:0] yf    [NUM_DIVERS];   // y, 1/16 px
    logic [4:0]  dir   [NUM_DIVERS];   // heading 0..23
    logic        ccw   [NUM_DIVERS];   // peel loop turns counter-clockwise
    logic [6:0]  tmr   [NUM_DIVERS];   // frames in the current phase

    logic [7:0]  launch_cnt;
    logic [15:0] lfsr;
    logic        fire_pend;            // a diver fired this frame
    logic [8:0]  fire_x, fire_y;

    // ---------------- heading -> velocity (1/16 px per frame, speed 28 = 1.75 px) ----------------
    function automatic logic [12:0] vel_x(input logic [4:0] d);
        case (d)
            5'd0:  vel_x = 13'd0;     5'd1:  vel_x = 13'd7;     5'd2:  vel_x = 13'd14;
            5'd3:  vel_x = 13'd20;    5'd4:  vel_x = 13'd24;    5'd5:  vel_x = 13'd27;
            5'd6:  vel_x = 13'd28;    5'd7:  vel_x = 13'd27;    5'd8:  vel_x = 13'd24;
            5'd9:  vel_x = 13'd20;    5'd10: vel_x = 13'd14;    5'd11: vel_x = 13'd7;
            5'd12: vel_x = 13'd0;     5'd13: vel_x = -13'd7;    5'd14: vel_x = -13'd14;
            5'd15: vel_x = -13'd20;   5'd16: vel_x = -13'd24;   5'd17: vel_x = -13'd27;
            5'd18: vel_x = -13'd28;   5'd19: vel_x = -13'd27;   5'd20: vel_x = -13'd24;
            5'd21: vel_x = -13'd20;   5'd22: vel_x = -13'd14;   default: vel_x = -13'd7;
        endcase
    endfunction

    // vel_y(d) = vel_x(d + 18): the same sine table a quarter turn later
    function automatic logic [12:0] vel_y(input logic [4:0] d);
        vel_y = vel_x((d >= 5'd6) ? d - 5'd6 : d + 5'd18);
    endfunction

    function automatic logic [4:0] turn(input logic [4:0] d, input logic left);
        if (left) turn = (d == 5'd0)  ? 5'd23 : d - 5'd1;
        else      turn = (d == 5'd23) ? 5'd0  : d + 5'd1;
    endfunction

    // ---------------- outputs that come straight from the state ----------------
    logic [31:0] diving_c;
    logic [2:0]  fr;
    always_ff @(posedge clk) diving <= diving_c;   // registered: keeps paths short

    always_comb begin
        diving_c = '0;
        for (int i = 0; i < NUM_DIVERS; i++) begin
            dv_on[i] = (phase[i] != IDLE);
            dv_x[i]  = xf[i][12:4];
            dv_y[i]  = yf[i][12:4];
            if (phase[i] != IDLE) diving_c[slot[i]] = 1'b1;

            // heading -> frame + mirror
            fr          = 3'd0;
            dv_hflip[i] = 1'b0;
            dv_vflip[i] = 1'b0;
            if (dir[i] <= 5'd6) begin                 // up .. right
                fr          = 3'(5'd6 - dir[i]);
                dv_hflip[i] = (dir[i] != 5'd0);
            end else if (dir[i] <= 5'd12) begin       // right .. down
                fr          = 3'(dir[i] - 5'd6);
                dv_hflip[i] = (dir[i] != 5'd12);
                dv_vflip[i] = 1'b1;
            end else if (dir[i] <= 5'd18) begin       // down .. left
                fr          = 3'(5'd18 - dir[i]);
                dv_vflip[i] = (dir[i] != 5'd18);
            end else begin                            // left .. up
                fr          = 3'(dir[i] - 5'd18);
            end
            if (fr == 3'd6 && flap) fr = 3'd7;        // wings closed
            dv_frame[i] = {~slot[i][4], fr};          // Goei frames are 8-15
        end
    end

    // ---------------- sequencer ----------------
    logic              running;
    logic [STEP_W-1:0] step;
    logic [BI_W-1:0]   cb;     // bullet index in the bullet x diver loop
    logic [DV_W-1:0]   cd;     // diver index in the bullet x diver loop

    // ---------------- shared diver-update datapath ----------------
    // 2 clocks per diver, overlapped: on step k diver k is loaded into the r_*
    // registers (with its slot position and steering target worked out); on
    // step k+1 its next state is computed from those and written back.
    logic [DV_W-1:0] u;        // diver being loaded
    logic [8:0]  l_sx, l_sy, l_xs;
    logic [4:0]  l_want;
    logic signed [9:0] steer_diff;

    assign u = DV_W'(step);

    always_comb begin
        l_sx = form_x + {2'b00, slot[u][2:0], 4'b0000};                // its slot in the grid
        l_sy = {1'b0, FORM_Y} + {3'b000, slot[u][4:3], 4'b0000};
        l_xs = xf[u][12:4];
        steer_diff = $signed({1'b0, player_x}) - $signed({1'b0, l_xs});
        // heading it wants while diving
        if (!slot[u][4]) begin
            // Goei: 60 degrees toward the ship; near it, weave between
            // 15 degrees right and left of down, switching every 16 frames;
            // turn back before it reaches the side of the playfield
            if (l_xs < 9'd64)                l_want = 5'd8;    // near left edge
            else if (l_xs > 9'd232)          l_want = 5'd16;   // near right edge
            else if (steer_diff > 10'sd24)   l_want = 5'd8;    // ship to the right
            else if (steer_diff < -10'sd24)  l_want = 5'd16;   // ship to the left
            else                             l_want = tmr[u][4] ? 5'd9 : 5'd15;
        end else begin
            // bee: 30 degrees toward the ship, or straight down above it
            if (steer_diff > 10'sd8)       l_want = 5'd10;   // ship to the right
            else if (steer_diff < -10'sd8) l_want = 5'd14;   // ship to the left
            else                           l_want = 5'd12;
        end
    end

    logic            r_valid;
    logic [DV_W-1:0] r_idx;
    logic [1:0]      r_phase, n_phase;
    logic [12:0]     r_x, r_y, n_x, n_y;
    logic [4:0]      r_dir, n_dir, r_want;
    logic [6:0]      r_tmr, n_tmr;
    logic            r_ccw;
    logic            r_goei;
    logic [8:0]      r_sx, r_sy, r_ys;
    logic            u_fire;

    assign r_ys = r_y[12:4];

    always_comb begin
        n_phase = r_phase;
        n_dir   = r_dir;
        n_tmr   = (r_tmr == 7'h7F) ? r_tmr : r_tmr + 7'd1;
        n_x     = r_x;
        n_y     = r_y;
        u_fire  = 1'b0;
        if (r_phase == PEEL || r_phase == DIVE) begin
            n_x = r_x + vel_x(r_dir);
            n_y = r_y + vel_y(r_dir);
        end

        case (r_phase)
            PEEL: begin
                if (r_tmr[0]) begin                              // turn every 2nd frame
                    n_dir = turn(r_dir, r_ccw);
                    if (n_dir == 5'd12) begin                    // facing down: dive
                        n_phase = DIVE;
                        n_tmr   = '0;
                    end
                end
            end

            DIVE: begin
                // turn one step toward the wanted heading:
                // bee every 4 frames until y = 180, Goei every 2 frames until y = 200
                if (r_goei ? (r_tmr[0] && r_ys < 9'd200)
                           : (r_tmr[1:0] == 2'd3 && r_ys < 9'd180)) begin
                    if (r_dir < r_want)      n_dir = r_dir + 5'd1;
                    else if (r_dir > r_want) n_dir = r_dir - 5'd1;
                end
                // two shots (Goei a little later in the dive)
                u_fire = (r_goei ? (r_tmr == 7'd14 || r_tmr == 7'd40)
                                 : (r_tmr == 7'd10 || r_tmr == 7'd30)) && (r_ys < 9'd170);
                // off the bottom: come back in from the top above the slot
                if (r_ys >= 9'd244 && r_ys < 9'd400) begin
                    n_phase = RETURN;
                    n_x     = {r_sx, 4'b0000};
                    n_y     = {9'd496, 4'b0000};
                    n_dir   = 5'd12;
                end
            end

            RETURN: begin
                n_x = {r_sx, 4'b0000};                           // follow the sway
                n_y = r_y + 13'd24;                              // 1.5 px per frame
                if (r_ys < 9'd240 && r_ys >= r_sy) begin         // back in the formation
                    n_phase = IDLE;
                    n_y     = {r_sy, 4'b0000};                   // exactly in its slot
                    n_dir   = 5'd0;
                end
            end

            default: ;
        endcase
    end

    // ---------------- launch / free slots ----------------
    logic             eb_free;
    logic [EB_W-1:0]  eb_free_idx;
    logic             dv_free;
    logic [DV_W-1:0]  dv_free_idx;
    logic [4:0]       cand;          // random enemy to launch (registered)
    logic             cand_ok;       // it's alive and not already diving (registered)
    logic [8:0]       cand_x, cand_y;

    always_comb begin
        eb_free = 1'b0;
        eb_free_idx = '0;
        for (int j = NUM_EB - 1; j >= 0; j--)
            if (!eb_on[j]) begin eb_free = 1'b1; eb_free_idx = EB_W'(j); end

        dv_free = 1'b0;
        dv_free_idx = '0;
        for (int i = NUM_DIVERS - 1; i >= 0; i--)
            if (phase[i] == IDLE) begin dv_free = 1'b1; dv_free_idx = DV_W'(i); end

        cand_x = form_x + {2'b00, cand[2:0], 4'b0000};
        cand_y = {1'b0, FORM_Y} + {3'b000, cand[4:3], 4'b0000};
    end

    // ---------------- shared collision compare ----------------
    // a box test in mod-512 arithmetic:  (ax - bx + ox) <= wx  and  (ay - by + oy) <= wy
    logic [8:0] ax, ay, bx, by, ox, oy, wx, wy;
    logic       c_en;                 // the pair exists (both objects on)
    logic [1:0] c_kind;               // 0 = bullet vs diver, 1 = diver vs ship, 2 = enemy bullet vs ship
    logic [DV_W-1:0] c_dv;
    logic [EB_W-1:0] c_eb;
    logic [8:0] rx, ry;

    always_comb begin
        ax = '0; ay = '0; bx = '0; by = '0; ox = '0; oy = '0; wx = '0; wy = '0;
        c_en = 1'b0; c_kind = 2'd0; c_dv = cd; c_eb = '0;
        if (32'(step) >= ST_PB && 32'(step) < ST_SHIP) begin
            // 2x4 player bullet vs the enemy's art (x 1..13, y 2..13 of its cell)
            c_kind = 2'd0;
            ax = pb_x[cb];     ay = {1'b0, pb_y[cb]};
            bx = xf[cd][12:4]; by = yf[cd][12:4];
            ox = 9'd0;  wx = 9'd13;
            oy = 9'd1;  wy = 9'd14;
            c_en = pb_on[cb] && (phase[cd] != IDLE);
        end else if (32'(step) >= ST_SHIP && 32'(step) < ST_EB) begin
            // diver vs ship: centers within 10 px
            c_kind = 2'd1;
            c_dv = DV_W'(32'(step) - ST_SHIP);
            ax = xf[c_dv][12:4]; ay = yf[c_dv][12:4];
            bx = player_x;       by = SHIP_Y;
            ox = 9'd10; wx = 9'd20;
            oy = 9'd10; wy = 9'd20;
            c_en = (phase[c_dv] != IDLE) && vulnerable;
        end else if (32'(step) >= ST_EB && 32'(step) < ST_END) begin
            // 2x5 enemy bullet vs the ship (x 2..13, y 222..235)
            c_kind = 2'd2;
            c_eb = EB_W'(32'(step) - ST_EB);
            ax = eb_x[c_eb]; ay = eb_y[c_eb];
            bx = player_x;   by = 9'd218;
            ox = 9'h1FF; wx = 9'd12;     // -1
            oy = 9'd0;   wy = 9'd13;
            c_en = eb_on[c_eb] && vulnerable;
        end
    end

    // stage 0 registers: the two operands of the compare (offset folded in)
    logic            s0_en;
    logic [1:0]      s0_kind;
    logic [DV_W-1:0] s0_dv;
    logic [EB_W-1:0] s0_eb;
    logic [BI_W-1:0] s0_pb;
    logic [8:0]      s0_ax, s0_ay, s0_bx, s0_by, s0_wx, s0_wy;
    assign rx = s0_ax - s0_bx;
    assign ry = s0_ay - s0_by;

    // stage 1 registers
    logic            s1_hit;
    logic [1:0]      s1_kind;
    logic [DV_W-1:0] s1_dv;
    logic [EB_W-1:0] s1_eb;
    logic [BI_W-1:0] s1_pb;

    // ---------------- state update ----------------
    initial begin
        for (int i = 0; i < NUM_DIVERS; i++) begin
            phase[i] = IDLE; slot[i] = '0; xf[i] = '0; yf[i] = '0;
            dir[i] = '0; ccw[i] = 1'b0; tmr[i] = '0;
        end
        eb_on = '0; eb_x = '0; eb_y = '0;
        launch_cnt = '0; lfsr = 16'hACE1; cand = '0; cand_ok = 1'b0; diving = '0;
        fire_pend = 1'b0; fire_x = '0; fire_y = '0;
        running = 1'b0; step = '0; cb = '0; cd = '0;
        r_valid = 1'b0; r_idx = '0; r_phase = IDLE; r_x = '0; r_y = '0; r_dir = '0;
        r_tmr = '0; r_ccw = 1'b0; r_goei = 1'b0; r_sx = '0; r_sy = '0; r_want = '0;
        s0_en = 1'b0; s0_kind = '0; s0_dv = '0; s0_eb = '0; s0_pb = '0;
        s0_ax = '0; s0_ay = '0; s0_bx = '0; s0_by = '0; s0_wx = '0; s0_wy = '0;
        s1_hit = 1'b0; s1_kind = '0; s1_dv = '0; s1_eb = '0; s1_pb = '0;
        kill_mask = '0; pb_clear = '0; killed = 1'b0; killed_goei = 1'b0; player_hit = 1'b0;
    end

    always_ff @(posedge clk) begin
        kill_mask  <= '0;
        pb_clear   <= '0;
        killed     <= 1'b0;
        killed_goei <= 1'b0;
        player_hit <= 1'b0;
        lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        // pick a random enemy every clock (any of the 32; dead / missing ones
        // are skipped); registered so the launch logic has a short path
        cand    <= lfsr[4:0];
        cand_ok <= alive[lfsr[4:0]] && !diving[lfsr[4:0]];

        // ---- sequencer ----
        if (frame_tick) begin
            running <= active;
            step    <= '0;
            cb      <= '0;
            cd      <= '0;
        end else if (running) begin
            if (32'(step) == ST_END) running <= 1'b0;
            else                     step    <= step + 1'b1;
            // bullet x diver pair counters
            if (32'(step) >= ST_PB && 32'(step) < ST_SHIP) begin
                if (cd == DV_W'(NUM_DIVERS - 1)) begin
                    cd <= '0;
                    cb <= cb + 1'b1;
                end else begin
                    cd <= cd + 1'b1;
                end
            end
        end

        // ---- steps 0 .. NUM_DIVERS: load diver k, write back diver k-1 ----
        r_valid <= running && active && 32'(step) < NUM_DIVERS;
        r_idx   <= u;
        r_phase <= phase[u];
        r_x     <= xf[u];
        r_y     <= yf[u];
        r_dir   <= dir[u];
        r_tmr   <= tmr[u];
        r_ccw   <= ccw[u];
        r_goei  <= ~slot[u][4];
        r_sx    <= l_sx;
        r_sy    <= l_sy;
        r_want  <= l_want;
        if (r_valid && active) begin
            phase[r_idx] <= n_phase;
            xf[r_idx]    <= n_x;
            yf[r_idx]    <= n_y;
            dir[r_idx]   <= n_dir;
            if (r_phase != IDLE) tmr[r_idx] <= n_tmr;
            if (u_fire) begin
                fire_pend <= 1'b1;
                fire_x    <= r_x[12:4] + 9'd7;
                fire_y    <= r_ys + 9'd12;
            end
        end

        // ---- launch step: new diver, enemy bullets ----
        if (running && active && 32'(step) == ST_LAUNCH) begin
            if (launch_cnt != LAUNCH_FRAMES) begin
                launch_cnt <= launch_cnt + 8'd1;
            end else if (dv_free && cand_ok) begin
                launch_cnt          <= '0;
                phase[dv_free_idx]  <= PEEL;
                slot[dv_free_idx]   <= cand;
                xf[dv_free_idx]     <= {cand_x, 4'b0000};
                yf[dv_free_idx]     <= {cand_y, 4'b0000};
                dir[dv_free_idx]    <= 5'd0;
                ccw[dv_free_idx]    <= ~cand[2];   // left half loops left
                tmr[dv_free_idx]    <= '0;
            end

            // enemy bullets fall; a new one appears under a firing diver
            for (int j = 0; j < NUM_EB; j++)
                if (eb_on[j]) begin
                    eb_y[j] <= eb_y[j] + {5'd0, EB_SPEED};
                    if (eb_y[j] >= 9'd236) eb_on[j] <= 1'b0;
                end
            if (fire_pend && eb_free) begin
                eb_on[eb_free_idx] <= 1'b1;
                eb_x[eb_free_idx]  <= fire_x;
                eb_y[eb_free_idx]  <= fire_y;
            end
            fire_pend <= 1'b0;
        end

        // ---- collision stage 0: pick the pair ----
        s0_en   <= running && active && c_en;
        s0_kind <= c_kind;
        s0_dv   <= c_dv;
        s0_eb   <= c_eb;
        s0_pb   <= cb;
        s0_ax   <= ax;
        s0_ay   <= ay;
        s0_bx   <= bx - ox;
        s0_by   <= by - oy;
        s0_wx   <= wx;
        s0_wy   <= wy;

        // ---- collision stage 1: compare ----
        s1_hit  <= s0_en && active && (rx <= s0_wx) && (ry <= s0_wy);
        s1_kind <= s0_kind;
        s1_dv   <= s0_dv;
        s1_eb   <= s0_eb;
        s1_pb   <= s0_pb;

        // ---- collision stage 2: act ----
        if (s1_hit) begin
            case (s1_kind)
                2'd0: if (phase[s1_dv] != IDLE) begin     // player bullet shot a diver
                    phase[s1_dv] <= IDLE;
                    kill_mask[slot[s1_dv]] <= 1'b1;
                    pb_clear[s1_pb] <= 1'b1;
                    killed <= 1'b1;
                    killed_goei <= ~slot[s1_dv][4];
                    kill_x <= xf[s1_dv][12:4];
                    kill_y <= yf[s1_dv][12:4];
                end
                2'd1: begin                               // diver crashed into the ship
                    phase[s1_dv] <= IDLE;
                    kill_mask[slot[s1_dv]] <= 1'b1;
                    player_hit <= 1'b1;
                end
                default: begin                            // enemy bullet hit the ship
                    eb_on[s1_eb] <= 1'b0;
                    player_hit <= 1'b1;
                end
            endcase
        end

        // ship hit: everyone goes home, bullets vanish; new round: same
        if (reset || hit_reset) begin
            for (int i = 0; i < NUM_DIVERS; i++) begin
                phase[i] <= IDLE;
                dir[i]   <= 5'd0;
            end
            eb_on     <= '0;
            running   <= 1'b0;
            r_valid   <= 1'b0;
            s0_en     <= 1'b0;
            s1_hit    <= 1'b0;
            fire_pend <= 1'b0;
        end
        if (reset) launch_cnt <= '0;
    end

endmodule