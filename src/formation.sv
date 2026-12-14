// Enemy formation: 4 rows x 8 columns that sway left and right together,
// plus the collision check between player bullets and enemies.
//
//   rows 0-1 (top):    Goei (butterflies) -- only from round 2 on
//   rows 2-3 (bottom): Zako (bees)        -- every round
//
// alive[31:0] has one bit per enemy, bit = row * 8 + col
// (bits 0-15 = Goei, bits 16-31 = bees).
//
// All positions are game pixels (320x240). Each enemy sits in a 16x16 cell;
// the art of both types fills x 1..13 and y 3..12 of the cell (bee.mem,
// goei_a.mem, goei_b.mem), which is also the hit box.
//
// Collision runs right after each frame_tick (after player.sv has moved
// the bullets): one bullet per clock, in a 2-stage pipeline so it meets
// the 25 MHz clock. Stage 1 works out where the bullet is in the grid;
// stage 2 checks the alive bit and kills the enemy. Takes NUM_BULLETS + 1 clocks.
// A hit clears the enemy's alive bit and pulses pb_clear for that bullet.

module formation #(
    parameter int         NUM_BULLETS = 8,
    parameter logic [7:0] FORM_Y      = 8'd40    // top of the formation (row 0)
) (
    input  logic                       clk,
    input  logic                       reset,       // power-on reset or a new round
    input  logic                       frame_tick,
    input  logic                       active,      // game FSM enemies_active (PLAY)
    input  logic                       goei_enable, // spawn the Goei rows on reset (round >= 2)
    input  logic                       no_enemies,  // spawn nobody on reset (the boss round)
    input  logic [31:0]                diving,      // from divers.sv: these are in the air, skip them here
    input  logic [31:0]                kill_mask,   // from divers.sv: divers that died, clear their bits

    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    output logic [8:0]                 form_x,      // left edge of the formation
    output logic [31:0]                alive,       // bit {row, col}: 1 = enemy still there
    output logic                       flap,        // wing frame: 0 = open, 1 = closed
    output logic                       empty,       // every enemy is gone
    output logic [NUM_BULLETS-1:0]     pb_clear,    // to player.sv: remove this bullet
    output logic                       killed,      // 1-clock pulse per kill (for the score)
    output logic                       killed_goei, // with killed: 1 = it was a Goei, 0 = a bee
    output logic [8:0]                 kill_x,      // with killed: dead enemy's top-left corner
    output logic [8:0]                 kill_y
);

    localparam logic [8:0] WIDTH   = 9'd128;       // 8 cells x 16 px
    localparam logic [7:0] HEIGHT  = 8'd64;        // 4 cells x 16 px
    localparam logic [8:0] X_START = 9'd96;        // centered: 48 + (224 - 128) / 2
    localparam logic [8:0] X_LEFT  = 9'd72;        // sway limits
    localparam logic [8:0] X_RIGHT = 9'd120;
    localparam int         IDX_W   = (NUM_BULLETS > 1) ? $clog2(NUM_BULLETS) : 1;

    // ---------------- sway and wing flap ----------------
    logic       sway_right;
    logic       sway_slow;     // move 1 px every other frame
    logic [4:0] flap_count;    // wings switch every 16 frames
    assign flap = flap_count[4];

    logic             scanning;  // collision check in progress
    logic [IDX_W-1:0] scan_idx;  // bullet being checked

    // stage 1 -> stage 2 pipeline registers
    logic             s1_valid;
    logic [IDX_W-1:0] s1_idx;
    logic             s1_geom;   // bullet is inside some enemy's art box
    logic [4:0]       s1_cell;

    initial begin
        form_x      = X_START;
        alive       = 32'hFFFF_0000;   // bees only (round 1)
        sway_right  = 1'b1;
        sway_slow   = 1'b0;
        flap_count  = '0;
        scanning    = 1'b0;
        scan_idx    = '0;
        s1_valid    = 1'b0;
        s1_idx      = '0;
        s1_geom     = 1'b0;
        s1_cell     = '0;
        pb_clear    = '0;
        killed      = 1'b0;
        killed_goei = 1'b0;
    end

    // ---------------- geometry for the bullet being checked ----------------
    logic [8:0] bx;
    logic [7:0] by;
    logic [8:0] rel_x;
    logic [7:0] rel_y;
    logic       in_x, in_y, in_art;
    logic [4:0] hit_cell;

    assign bx    = pb_x[scan_idx];
    assign by    = pb_y[scan_idx];
    assign rel_x = bx - form_x;
    assign rel_y = by - FORM_Y;
    assign in_x  = (bx >= form_x) && (rel_x < WIDTH);
    assign in_y  = (by >= FORM_Y) && (rel_y < HEIGHT);
    // inside the enemy's art within its 16x16 cell
    assign in_art = (rel_x[3:0] >= 4'd1) && (rel_x[3:0] <= 4'd13) &&
                    (rel_y[3:0] >= 4'd3) && (rel_y[3:0] <= 4'd12);
    assign hit_cell = {rel_y[5:4], rel_x[6:4]};

    logic grid_kill;
    assign grid_kill = s1_valid && s1_geom && alive[s1_cell] && !diving[s1_cell];

    always_ff @(posedge clk) begin
        pb_clear    <= '0;
        killed      <= 1'b0;
        killed_goei <= 1'b0;

        if (reset) begin
            form_x     <= X_START;
            alive      <= no_enemies  ? 32'h0000_0000 :
                          goei_enable ? 32'hFFFF_FFFF : 32'hFFFF_0000;
            sway_right <= 1'b1;
            sway_slow  <= 1'b0;
            scanning   <= 1'b0;
            s1_valid   <= 1'b0;
        end else begin
            // ---- stage 2: kill the enemy found in stage 1 (if still in its slot) ----
            // divers.sv handles bees that are diving, and reports its kills in kill_mask
            if (grid_kill) begin
                pb_clear[s1_idx] <= 1'b1;
                killed           <= 1'b1;
                killed_goei      <= ~s1_cell[4];   // rows 0-1 are Goei
                kill_x           <= form_x + {2'b00, s1_cell[2:0], 4'b0000};
                kill_y           <= {1'b0, FORM_Y} + {3'b000, s1_cell[4:3], 4'b0000};
            end
            alive <= alive & ~kill_mask & ~(grid_kill ? (32'd1 << s1_cell) : 32'd0);

            // ---- stage 1: locate the bullet in the grid ----
            s1_valid <= scanning && !frame_tick;
            s1_idx   <= scan_idx;
            s1_geom  <= pb_on[scan_idx] && in_x && in_y && in_art;
            s1_cell  <= hit_cell;

            if (frame_tick) begin
                flap_count <= flap_count + 5'd1;
                // sway while the game is being played
                if (active) begin
                    sway_slow <= ~sway_slow;
                    if (sway_slow) begin
                        if (sway_right) begin
                            if (form_x >= X_RIGHT) sway_right <= 1'b0;
                            else                   form_x <= form_x + 9'd1;
                        end else begin
                            if (form_x <= X_LEFT)  sway_right <= 1'b1;
                            else                   form_x <= form_x - 9'd1;
                        end
                    end
                end
                // start checking bullets on the next clock (after they've moved)
                scanning <= active;
                scan_idx <= '0;
            end else if (scanning) begin
                if (scan_idx == IDX_W'(NUM_BULLETS - 1)) scanning <= 1'b0;
                else                                     scan_idx <= scan_idx + 1'b1;
            end
        end
    end

    assign empty = (alive == 32'h0000_0000);

endmodule
