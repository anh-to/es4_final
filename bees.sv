// Bee formation: 2 rows x 8 columns of bees that sway left and right,
// and the collision check between player bullets and bees.
//
// All positions are game pixels (320x240). Each bee sits in a 16x16 cell;
// its art fills x 1..13 and y 3..12 of the cell (see bee.mem), which is
// also the hit box.
//
// Collision runs right after each frame_tick (after player.sv has moved
// the bullets): one bullet per clock, in a 2-stage pipeline so it meets
// the 25 MHz clock. Stage 1 works out where the bullet is in the bee grid;
// stage 2 checks the alive bit and kills the bee. Takes NUM_BULLETS + 1 clocks.
// A hit clears the bee's alive bit and pulses pb_clear for that bullet.

module bees #(
    parameter int         NUM_BULLETS = 8,
    parameter logic [7:0] FORM_Y      = 8'd72    // top of the bee rows
) (
    input  logic                       clk,
    input  logic                       reset,       // power-on reset or a new round
    input  logic                       frame_tick,
    input  logic                       active,      // game FSM enemies_active (PLAY)

    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    output logic [8:0]                 form_x,      // left edge of the formation
    output logic [15:0]                alive,       // bit {row, col}: 1 = bee still there
    output logic                       empty,       // every bee is gone
    output logic [NUM_BULLETS-1:0]     pb_clear,    // to player.sv: remove this bullet
    output logic                       bee_killed   // 1-clock pulse per kill (for the score later)
);

    localparam int         COLS    = 8;
    localparam logic [8:0] WIDTH   = 9'd128;       // 8 cells x 16 px
    localparam logic [8:0] X_START = 9'd96;        // centered: 48 + (224 - 128) / 2
    localparam logic [8:0] X_LEFT  = 9'd72;        // sway limits
    localparam logic [8:0] X_RIGHT = 9'd120;
    localparam int         IDX_W   = (NUM_BULLETS > 1) ? $clog2(NUM_BULLETS) : 1;

    // ---------------- sway ----------------
    logic       sway_right;
    logic       sway_slow;     // move 1 px every other frame

    logic             scanning;  // collision check in progress
    logic [IDX_W-1:0] scan_idx;  // bullet being checked

    // stage 1 -> stage 2 pipeline registers
    logic             s1_valid;
    logic [IDX_W-1:0] s1_idx;
    logic             s1_geom;   // bullet is inside some bee's art box
    logic [3:0]       s1_cell;

    initial begin
        form_x     = X_START;
        alive      = 16'hFFFF;
        sway_right = 1'b1;
        sway_slow  = 1'b0;
        scanning   = 1'b0;
        scan_idx   = '0;
        s1_valid   = 1'b0;
        s1_idx     = '0;
        s1_geom    = 1'b0;
        s1_cell    = '0;
        pb_clear   = '0;
        bee_killed = 1'b0;
    end

    // ---------------- collision sequencer ----------------

    // geometry for the bullet being checked this clock
    logic [8:0] bx;
    logic [7:0] by;
    logic [8:0] rel_x;
    logic [7:0] rel_y;
    logic       in_x, in_y, in_art;
    logic [3:0] hit_cell;

    assign bx    = pb_x[scan_idx];
    assign by    = pb_y[scan_idx];
    assign rel_x = bx - form_x;
    assign rel_y = by - FORM_Y;
    assign in_x  = (bx >= form_x) && (rel_x < WIDTH);
    assign in_y  = (by >= FORM_Y) && (rel_y < 8'd32);
    // inside the bee's art within its 16x16 cell
    assign in_art = (rel_x[3:0] >= 4'd1) && (rel_x[3:0] <= 4'd13) &&
                    (rel_y[3:0] >= 4'd3) && (rel_y[3:0] <= 4'd12);
    assign hit_cell = {rel_y[4], rel_x[6:4]};

    always_ff @(posedge clk) begin
        pb_clear   <= '0;
        bee_killed <= 1'b0;

        if (reset) begin
            form_x     <= X_START;
            alive      <= 16'hFFFF;
            sway_right <= 1'b1;
            sway_slow  <= 1'b0;
            scanning   <= 1'b0;
            s1_valid   <= 1'b0;
        end else begin
            // ---- stage 2: kill the bee found in stage 1 (if still alive) ----
            if (s1_valid && s1_geom && alive[s1_cell]) begin
                alive[s1_cell]   <= 1'b0;
                pb_clear[s1_idx] <= 1'b1;
                bee_killed       <= 1'b1;
            end

            // ---- stage 1: locate the bullet in the bee grid ----
            s1_valid <= scanning && !frame_tick;
            s1_idx   <= scan_idx;
            s1_geom  <= pb_on[scan_idx] && in_x && in_y && in_art;
            s1_cell  <= hit_cell;

            if (frame_tick) begin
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

    assign empty = (alive == 16'h0000);

endmodule