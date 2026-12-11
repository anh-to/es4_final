// death_anim.sv
// Sequencer for the 4-frame player death animation.
// While 'active' is 1 it steps frame 0,1,2,3 (one step every FRAMES_PER_STEP video
// frames), then sets done = 1. Dropping 'active' resets it for the next game.
// pattern_gen uses 'frame' to pick death sprite 1..4 in sprite_rom.

module death_anim #(
    parameter int FRAMES_PER_STEP = 15    // 4 x 15 = 60 frames = 1 s
) (
    input  logic       clk,
    input  logic       frame_tick,
    input  logic       active,
    output logic [1:0] frame,
    output logic       done
);

    logic [7:0] step_cnt;

    always_ff @(posedge clk) begin
        if (!active) begin
            frame    <= 2'd0;
            step_cnt <= 8'd0;
            done     <= 1'b0;
        end else if (frame_tick && !done) begin
            if (step_cnt == 8'(FRAMES_PER_STEP - 1)) begin
                step_cnt <= 8'd0;
                if (frame == 2'd3) done  <= 1'b1;
                else               frame <= frame + 2'd1;
            end else begin
                step_cnt <= step_cnt + 8'd1;
            end
        end
    end

endmodule