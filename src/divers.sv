// Controls enemies once they leave the formation, including their bullets.
// A diver peels away, dives toward the ship, then returns to its old slot.
// Keep its alive bit set during the dive so the wave doesn't end early.
//
// Position is stored in 1/16 pixels to avoid losing fractional movement.
// The whole pixel coordinate wraps at 512 (496 is 16 pixels above the screen).
// Heading: 0 = up, 6 = right, 12 = down, 18 = left.
//
// Share the movement and collision logic between enemies to save FPGA resources.
// All of this runs in the time between frame updates.

module divers #(
    parameter int         NUM_DIVERS    = 3,
    parameter int         NUM_BULLETS   = 4,      // must match player.sv
    parameter int         NUM_EB        = 4,
    parameter logic [7:0] FORM_Y        = 8'd40,  // same y offset as formation.sv
    parameter logic [7:0] LAUNCH_FRAMES = 8'd80,  // delay between launches (frames)
    parameter logic [3:0] EB_SPEED      = 4'd3    // pixels per frame
) (
    input  logic        clk,
    input  logic        reset,
    input  logic        frame_tick,
    input  logic        active,
    input  logic        hit_reset,   // player hit, return enemies to formation
    input  logic        vulnerable,  // false during the player's invincibility period
    input  logic        flap,        // use the same wing animation as the formation

    input  logic [8:0]  form_x,
    input  logic [31:0] alive,
    input  logic [8:0]  player_x,

    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    // Sprite data for pattern_gen
    output logic [NUM_DIVERS-1:0]       dv_on,
    output logic [NUM_DIVERS-1:0][8:0]  dv_x,
    output logic [NUM_DIVERS-1:0][8:0]  dv_y,     // wraps at 512
    output logic [NUM_DIVERS-1:0][3:0]  dv_frame, // {is_goei, frame}
    output logic [NUM_DIVERS-1:0]       dv_hflip,
    output logic [NUM_DIVERS-1:0]       dv_vflip,

    // Enemy bullets are 2 x 5 pixels.
    output logic [NUM_EB-1:0]           eb_on,
    output logic [NUM_EB-1:0][8:0]      eb_x,
    output logic [NUM_EB-1:0][8:0]      eb_y,

    output logic [31:0]                 diving,     // hide these slots in formation.sv
    output logic [31:0]                 kill_mask,  // clear these alive bits in formation.sv
    output logic [NUM_BULLETS-1:0]      pb_clear,   // remove hit bullets in player.sv
    output logic                        killed,     // one-cycle score pulse
    output logic                        killed_goei,// 1 for Goei, 0 for bee
    output logic                        player_hit,
    output logic [8:0]                  kill_x,     // explosion position (top-left)
    output logic [8:0]                  kill_y
);

    localparam logic [1:0] IDLE = 2'd0, PEEL = 2'd1, DIVE = 2'd2, RETURN = 2'd3;
    localparam logic [8:0] SHIP_Y = 9'd220;
    localparam int DV_W = (NUM_DIVERS  > 1) ? $clog2(NUM_DIVERS)  : 1;
    localparam int EB_W = (NUM_EB      > 1) ? $clog2(NUM_EB)      : 1;
    localparam int BI_W = (NUM_BULLETS > 1) ? $clog2(NUM_BULLETS) : 1;

    // Steps to run after frame_tick
    localparam int ST_LAUNCH = NUM_DIVERS + 1;   // wait for the last movement writeback
    localparam int ST_PB     = ST_LAUNCH + 1;
    localparam int ST_SHIP   = ST_PB + NUM_BULLETS * NUM_DIVERS;
    localparam int ST_EB     = ST_SHIP + NUM_DIVERS;
    localparam int ST_END    = ST_EB + NUM_EB;
    localparam int STEP_W    = $clog2(ST_END + 1);

    // State for each diver
    logic [1:0]  phase [NUM_DIVERS];
    logic [4:0]  slot  [NUM_DIVERS];   // 5-bit formation index: row and column
    logic [12:0] xf    [NUM_DIVERS];   // 1/16 pixel units
    logic [12:0] yf    [NUM_DIVERS];
    logic [4:0]  dir   [NUM_DIVERS];   // 0-23, each step is 15 degrees
    logic        ccw   [NUM_DIVERS];   // which way to turn when leaving the grid
    logic [6:0]  tmr   [NUM_DIVERS];   // frames spent in this phase

    logic [7:0]  launch_cnt;
    logic [15:0] lfsr;
    logic        fire_pend;            // hold a shot request until the launch step
    logic [8:0]  fire_x, fire_y;

    // Use a lookup table instead of calculating sine/cosine in hardware.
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

    // Y velocity is the same table shifted by 90 degrees.
    function automatic logic [12:0] vel_y(input logic [4:0] d);
        vel_y = vel_x((d >= 5'd6) ? d - 5'd6 : d + 5'd18);
    endfunction

    function automatic logic [4:0] turn(input logic [4:0] d, input logic left);
        if (left) turn = (d == 5'd0)  ? 5'd23 : d - 5'd1;
        else      turn = (d == 5'd23) ? 5'd0  : d + 5'd1;
    endfunction

    // Sprite outputs
    logic [31:0] diving_c;
    logic [2:0]  fr;
    always_ff @(posedge clk) diving <= diving_c;   // register to shorten the path to formation.sv

    always_comb begin
        diving_c = '0;
        for (int i = 0; i < NUM_DIVERS; i++) begin
            dv_on[i] = (phase[i] != IDLE);
            dv_x[i]  = xf[i][12:4];
            dv_y[i]  = yf[i][12:4];
            if (phase[i] != IDLE) diving_c[slot[i]] = 1'b1;

            // Reuse the same rotation frames with flips rather than store all 24 angles.
            fr          = 3'd0;
            dv_hflip[i] = 1'b0;
            dv_vflip[i] = 1'b0;
            if (dir[i] <= 5'd6) begin
                fr          = 3'(5'd6 - dir[i]);
                dv_hflip[i] = (dir[i] != 5'd0);
            end else if (dir[i] <= 5'd12) begin
                fr          = 3'(dir[i] - 5'd6);
                dv_hflip[i] = (dir[i] != 5'd12);
                dv_vflip[i] = 1'b1;
            end else if (dir[i] <= 5'd18) begin
                fr          = 3'(5'd18 - dir[i]);
                dv_vflip[i] = (dir[i] != 5'd18);
            end else begin
                fr          = 3'(dir[i] - 5'd18);
            end
            if (fr == 3'd6 && flap) fr = 3'd7;        // frame 7 is the closed-wing version of frame 6
            dv_frame[i] = {~slot[i][4], fr};          // the top two formation rows use Goei graphics
        end
    end

    // Frame sequence
    logic              running;
    logic [STEP_W-1:0] step;
    logic [BI_W-1:0]   cb;     // player bullet index
    logic [DV_W-1:0]   cd;     // diver index

    // Movement pipeline
    // Load one diver while the previous diver is being written back.
    // This way only one movement circuit is needed for all divers.
    logic [DV_W-1:0] u;
    logic [8:0]  l_sx, l_sy, l_xs;
    logic [4:0]  l_want;
    logic signed [9:0] steer_diff;

    assign u = DV_W'(step);

    always_comb begin
        l_sx = form_x + {2'b00, slot[u][2:0], 4'b0000};                // 16 pixels between formation columns
        l_sy = {1'b0, FORM_Y} + {3'b000, slot[u][4:3], 4'b0000};
        l_xs = xf[u][12:4];
        steer_diff = $signed({1'b0, player_x}) - $signed({1'b0, l_xs});
        if (!slot[u][4]) begin
            // Goei have a wider dive angle so they can move farther sideways.
            // Weave near the player instead of going straight down.
            // Check the edges first to keep them within the playfield.
            if (l_xs < 9'd64)                l_want = 5'd8;
            else if (l_xs > 9'd232)          l_want = 5'd16;
            else if (steer_diff > 10'sd24)   l_want = 5'd8;
            else if (steer_diff < -10'sd24)  l_want = 5'd16;
            else                             l_want = tmr[u][4] ? 5'd9 : 5'd15;
        end else begin
            // Bees dive straighter than Goei; the dead zone prevents constant turning.
            if (steer_diff > 10'sd8)       l_want = 5'd10;
            else if (steer_diff < -10'sd8) l_want = 5'd14;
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
                if (r_tmr[0]) begin                              // turn every other frame for a smoother loop
                    n_dir = turn(r_dir, r_ccw);
                    if (n_dir == 5'd12) begin
                        n_phase = DIVE;
                        n_tmr   = '0;
                    end
                end
            end

            DIVE: begin
                // Turn gradually instead of instantly snapping to the target heading.
                // Stop steering near the ship so the diver finishes its descent.
                if (r_goei ? (r_tmr[0] && r_ys < 9'd200)
                           : (r_tmr[1:0] == 2'd3 && r_ys < 9'd180)) begin
                    if (r_dir < r_want)      n_dir = r_dir + 5'd1;
                    else if (r_dir > r_want) n_dir = r_dir - 5'd1;
                end
                // Fire only above y=170 so the player has room to react.
                u_fire = (r_goei ? (r_tmr == 7'd14 || r_tmr == 7'd40)
                                 : (r_tmr == 7'd10 || r_tmr == 7'd30)) && (r_ys < 9'd170);
                // 496 wraps to the top of the screen; don't confuse it with the bottom.
                if (r_ys >= 9'd244 && r_ys < 9'd400) begin
                    n_phase = RETURN;
                    n_x     = {r_sx, 4'b0000};
                    n_y     = {9'd496, 4'b0000};
                    n_dir   = 5'd12;
                end
            end

            RETURN: begin
                n_x = {r_sx, 4'b0000};                           // follow the formation's sway while returning
                n_y = r_y + 13'd24;                              // 1.5 pixels per frame
                if (r_ys < 9'd240 && r_ys >= r_sy) begin         // ignore the wrapped coordinates above the screen
                    n_phase = IDLE;
                    n_y     = {r_sy, 4'b0000};                   // snap into place so the sprite lines up with the grid
                    n_dir   = 5'd0;
                end
            end

            default: ;
        endcase
    end

    // Find a free bullet slot and diver slot before spawning.
    logic             eb_free;
    logic [EB_W-1:0]  eb_free_idx;
    logic             dv_free;
    logic [DV_W-1:0]  dv_free_idx;
    logic [4:0]       cand;
    logic             cand_ok;       // don't launch an enemy that is dead or already diving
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

    // Use one hitbox check for all three collision types.
    // Offsets let the same unsigned comparison work with wrapped coordinates.
    logic [8:0] ax, ay, bx, by, ox, oy, wx, wy;
    logic       c_en;                 // only check a pair if both objects are active
    logic [1:0] c_kind;               // 0: player shot, 1: diver/ship, 2: enemy shot
    logic [DV_W-1:0] c_dv;
    logic [EB_W-1:0] c_eb;
    logic [8:0] rx, ry;

    always_comb begin
        ax = '0; ay = '0; bx = '0; by = '0; ox = '0; oy = '0; wx = '0; wy = '0;
        c_en = 1'b0; c_kind = 2'd0; c_dv = cd; c_eb = '0;
        if (32'(step) >= ST_PB && 32'(step) < ST_SHIP) begin
            // Use a smaller hitbox than the full enemy sprite (2 x 4 player bullet).
            c_kind = 2'd0;
            ax = pb_x[cb];     ay = {1'b0, pb_y[cb]};
            bx = xf[cd][12:4]; by = yf[cd][12:4];
            ox = 9'd0;  wx = 9'd13;
            oy = 9'd1;  wy = 9'd14;
            c_en = pb_on[cb] && (phase[cd] != IDLE);
        end else if (32'(step) >= ST_SHIP && 32'(step) < ST_EB) begin
            // Allow a 10-pixel difference in both x and y for a ship collision.
            c_kind = 2'd1;
            c_dv = DV_W'(32'(step) - ST_SHIP);
            ax = xf[c_dv][12:4]; ay = yf[c_dv][12:4];
            bx = player_x;       by = SHIP_Y;
            ox = 9'd10; wx = 9'd20;
            oy = 9'd10; wy = 9'd20;
            c_en = (phase[c_dv] != IDLE) && vulnerable;
        end else if (32'(step) >= ST_EB && 32'(step) < ST_END) begin
            // Use the ship's visible area rather than its whole sprite cell.
            c_kind = 2'd2;
            c_eb = EB_W'(32'(step) - ST_EB);
            ax = eb_x[c_eb]; ay = eb_y[c_eb];
            bx = player_x;   by = 9'd218;
            ox = 9'h1FF; wx = 9'd12;     // -1 in 9 bits
            oy = 9'd0;   wy = 9'd13;
            c_en = eb_on[c_eb] && vulnerable;
        end
    end

    // Stage 0: save operands and IDs so the hit check can run next clock.
    logic            s0_en;
    logic [1:0]      s0_kind;
    logic [DV_W-1:0] s0_dv;
    logic [EB_W-1:0] s0_eb;
    logic [BI_W-1:0] s0_pb;
    logic [8:0]      s0_ax, s0_ay, s0_bx, s0_by, s0_wx, s0_wy;
    assign rx = s0_ax - s0_bx;
    assign ry = s0_ay - s0_by;

    // Stage 1: keep the result with its original object IDs.
    logic            s1_hit;
    logic [1:0]      s1_kind;
    logic [DV_W-1:0] s1_dv;
    logic [EB_W-1:0] s1_eb;
    logic [BI_W-1:0] s1_pb;

    // Initialize and update registers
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
        // Pick from all 32 slots using the LFSR.
        // Check eligibility a clock early to keep the launch path short.
        cand    <= lfsr[4:0];
        cand_ok <= alive[lfsr[4:0]] && !diving[lfsr[4:0]];

        // Run a new pass only when gameplay is active.
        if (frame_tick) begin
            running <= active;
            step    <= '0;
            cb      <= '0;
            cd      <= '0;
        end else if (running) begin
            if (32'(step) == ST_END) running <= 1'b0;
            else                     step    <= step + 1'b1;
            // Test every diver against one bullet before advancing to the next bullet.
            if (32'(step) >= ST_PB && 32'(step) < ST_SHIP) begin
                if (cd == DV_W'(NUM_DIVERS - 1)) begin
                    cd <= '0;
                    cb <= cb + 1'b1;
                end else begin
                    cd <= cd + 1'b1;
                end
            end
        end

        // Update one diver per clock after the initial register load.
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

        // Launch and enemy bullet updates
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
                ccw[dv_free_idx]    <= ~cand[2];   // enemies on the left loop left, others loop right
                tmr[dv_free_idx]    <= '0;
            end

            // Only spawn if there's an open slot; clear the request either way.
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

        // Collision stage 0: select the pair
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

        // Collision stage 1: compare the saved coordinates
        s1_hit  <= s0_en && active && (rx <= s0_wx) && (ry <= s0_wy);
        s1_kind <= s0_kind;
        s1_dv   <= s0_dv;
        s1_eb   <= s0_eb;
        s1_pb   <= s0_pb;

        // Collision stage 2: send hit signals and clear objects
        if (s1_hit) begin
            case (s1_kind)
                2'd0: if (phase[s1_dv] != IDLE) begin     // ignore a second hit if the diver was already removed
                    phase[s1_dv] <= IDLE;
                    kill_mask[slot[s1_dv]] <= 1'b1;
                    pb_clear[s1_pb] <= 1'b1;
                    killed <= 1'b1;
                    killed_goei <= ~slot[s1_dv][4];
                    kill_x <= xf[s1_dv][12:4];
                    kill_y <= yf[s1_dv][12:4];
                end
                2'd1: begin
                    phase[s1_dv] <= IDLE;
                    kill_mask[slot[s1_dv]] <= 1'b1;
                    player_hit <= 1'b1;
                end
                default: begin
                    eb_on[s1_eb] <= 1'b0;
                    player_hit <= 1'b1;
                end
            endcase
        end

        // Clear active shots and pending pipeline work after a reset or ship hit.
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
