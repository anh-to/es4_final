// enemy_death.sv
// Remembers which enemy cells are currently exploding and which frame of the
// explosion each one is on. Needs no changes to formation.sv: it watches form_alive
// and starts an explosion whenever a bit goes 1 -> 0.
//
//   phase 0   = not exploding
//   phase 1..NUM_FRAMES = explosion frame 0..NUM_FRAMES-1 (enemydeath1.mem ...)
//
// Every cell advances to its next frame every FRAMES_PER_STEP video frames.
// (The step timer is shared, so the first frame of an explosion can be a little
// shorter than the others.)

module enemy_death #(
    parameter int NUM_FRAMES      = 5,    // number of explosion pictures (max 7)
    parameter int FRAMES_PER_STEP = 4     // video frames per explosion picture
) (
    input  logic        clk,
    input  logic        frame_tick,
    input  logic        enable,           // enemies_visible; clears everything when 0
    input  logic [31:0] alive,            // form_alive from formation.sv

    input  logic [4:0]  cell_idx,             // which cell to look up (form_cell)
    output logic        on,               // that cell is exploding
    output logic [2:0]  frame             // 0..NUM_FRAMES-1 = which explosion sprite to draw
);

    logic [31:0] alive_q;
    logic [2:0]  phase [0:31];
    logic [7:0]  step_cnt;

    wire step_tick = frame_tick && (step_cnt == 8'(FRAMES_PER_STEP - 1));
    wire [31:0] died = alive_q & ~alive;   // 1 for one clock when a cell is killed

    always_ff @(posedge clk) begin
        alive_q <= alive;

        if (frame_tick)
            step_cnt <= step_tick ? 8'd0 : step_cnt + 8'd1;

        for (int i = 0; i < 32; i++) begin
            if (!enable)
                phase[i] <= 3'd0;
            else if (died[i])
                phase[i] <= 3'd1;
            else if (step_tick && phase[i] != 3'd0)
                phase[i] <= (phase[i] == 3'(NUM_FRAMES)) ? 3'd0 : phase[i] + 3'd1;
        end
    end

    wire [2:0] ph = phase[cell_idx];
    assign on    = (ph != 3'd0);
    assign frame = ph - 3'd1;              // phase 1..N -> frame 0..N-1

endmodule