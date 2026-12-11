// Player ship and player bullets (build plan Part 4).
// Instantiate inside game.sv. All positions are game pixels (320x240),
// measured from the object's top-left corner. State only changes on frame_tick.

module player #(
    parameter int NUM_BULLETS = 8          // bullet slots (max bullets on screen)
) (
    input  logic            clk,
    input  logic            reset,        // also use to respawn the ship
    input  logic            frame_tick,   // one-cycle pulse at row 480, col 0
    input  logic            play,         // 1 while the ship may move (game FSM can_move)
    input  logic            fire_enable,  // 1 while the ship may fire (game FSM can_fire)
    input  logic [7:0]      buttons,      // {A, B, Select, Start, Up, Down, Left, Right}, 1 = pressed
    input  logic [NUM_BULLETS-1:0]      pb_clear,  // from collision logic: free this bullet slot

    output logic [8:0]      player_x,     // ship y is fixed at SHIP_Y
    output logic [NUM_BULLETS-1:0][8:0] pb_x,
    output logic [NUM_BULLETS-1:0][7:0] pb_y,
    output logic [NUM_BULLETS-1:0]      pb_on,
    output logic            start_press   // one-cycle pulse when Start goes down, for the game FSM
);

    localparam logic [8:0] X_MIN        = 9'd48;   // playfield left edge
    localparam logic [8:0] X_MAX        = 9'd255;  // per build plan (256 would touch the right border)
    localparam logic [8:0] X_START      = 9'd152;  // centered: 48 + (224 - 16) / 2
    localparam logic [7:0] SHIP_Y       = 8'd220;
    localparam logic [8:0] SPEED        = 9'd2;
    localparam logic [7:0] BULLET_SPEED = 8'd4;

    logic btn_a, btn_start, btn_left, btn_right;
    assign btn_a     = buttons[7];
    assign btn_start = buttons[4];
    assign btn_left  = buttons[1];
    assign btn_right = buttons[0];

    // Edge detection, sampled once per frame
    logic a_prev, start_prev;
    logic fire;
    assign fire = btn_a & ~a_prev;   // one shot per press, even if A is held

    // First free bullet slot (lowest index), if any
    localparam int IDX_W = (NUM_BULLETS > 1) ? $clog2(NUM_BULLETS) : 1;
    logic [IDX_W-1:0] free_idx;
    logic             has_free;
    always_comb begin
        has_free = 1'b0;
        free_idx = '0;
        for (int i = NUM_BULLETS - 1; i >= 0; i--)
            if (!pb_on[i]) begin
                has_free = 1'b1;
                free_idx = IDX_W'(i);
            end
    end

    // Power-up values, so the ship starts centered even if reset is never pulsed
    initial begin
        player_x    = X_START;
        pb_on       = '0;
        pb_x        = '0;
        pb_y        = '0;
        a_prev      = 1'b0;
        start_prev  = 1'b0;
        start_press = 1'b0;
    end

    always_ff @(posedge clk) begin
        start_press <= 1'b0;

        if (reset) begin
            player_x   <= X_START;
            pb_on      <= '0;
            // keep tracking the buttons, so a button held through a reset
            // doesn't count as a new press afterwards
            a_prev     <= btn_a;
            start_prev <= btn_start;
        end else begin
            if (frame_tick) begin
                a_prev      <= btn_a;
                start_prev  <= btn_start;
                start_press <= btn_start & ~start_prev;

                if (play) begin
                    // Ship movement, clamped to the playfield
                    if (btn_left && !btn_right)
                        player_x <= (player_x < X_MIN + SPEED) ? X_MIN : player_x - SPEED;
                    else if (btn_right && !btn_left)
                        player_x <= (player_x + SPEED > X_MAX) ? X_MAX : player_x + SPEED;

                    // Move active bullets up; free the slot once it leaves the top
                    for (int i = 0; i < NUM_BULLETS; i++)
                        if (pb_on[i]) begin
                            if (pb_y[i] < BULLET_SPEED) pb_on[i] <= 1'b0;
                            else                        pb_y[i] <= pb_y[i] - BULLET_SPEED;
                        end

                    // New shot goes into the first free slot, at the ship's nose.
                    // If every slot is busy, the press is ignored.
                    if (fire && fire_enable && has_free) begin
                        pb_on[free_idx] <= 1'b1;
                        pb_x[free_idx]  <= player_x + 9'd7;
                        pb_y[free_idx]  <= SHIP_Y - 8'd4;
                    end
                end
            end

            // Collision logic can free a bullet on any cycle (Part 6)
            for (int i = 0; i < NUM_BULLETS; i++)
                if (pb_clear[i]) pb_on[i] <= 1'b0;
        end
    end

endmodule
