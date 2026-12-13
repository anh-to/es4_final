// Enemy death explosions. Each kill starts a 5-frame animation at the dead
// enemy's position. pattern_gen.sv does the drawing.
module explosions #(
    parameter int NUM_EXPL   = 4,   // explosions on screen at once (power of 2, >= 2)
    parameter int FRAME_HOLD = 5    // game frames per animation frame (1..8)
) (
    input  logic       clk,
    input  logic       reset,
    input  logic       frame_tick,

    input  logic       a_kill,      // formation kill, 1-clock pulse
    input  logic [8:0] a_x, a_y,
    input  logic       b_kill,      // diver shot, 1-clock pulse
    input  logic [8:0] b_x, b_y,

    output logic [NUM_EXPL-1:0]      ex_on,
    output logic [NUM_EXPL-1:0][8:0] ex_x, ex_y,
    output logic [NUM_EXPL-1:0][2:0] ex_frame   // 0..4
);
    localparam int W = $clog2(NUM_EXPL);

    logic [2:0]   hold [NUM_EXPL];
    logic [W-1:0] wr_slot;          // round robin: the oldest gets reused

    // if both kill on the same clock, the diver one waits a clock
    logic         pend;
    logic [8:0]   pend_x, pend_y;

    initial begin
        ex_on = '0; ex_x = '0; ex_y = '0; ex_frame = '0;
        wr_slot = '0; pend = 1'b0; pend_x = '0; pend_y = '0;
        for (int i = 0; i < NUM_EXPL; i++) hold[i] = '0;
    end

    always_ff @(posedge clk) begin
        if (frame_tick)
            for (int i = 0; i < NUM_EXPL; i++)
                if (ex_on[i]) begin
                    if (hold[i] == 3'(FRAME_HOLD - 1)) begin
                        hold[i] <= '0;
                        if (ex_frame[i] == 3'd4) ex_on[i]    <= 1'b0;
                        else                     ex_frame[i] <= ex_frame[i] + 3'd1;
                    end else
                        hold[i] <= hold[i] + 3'd1;
                end

        if (a_kill || b_kill || pend) begin
            ex_on[wr_slot]    <= 1'b1;
            ex_x[wr_slot]     <= a_kill ? a_x : pend ? pend_x : b_x;
            ex_y[wr_slot]     <= a_kill ? a_y : pend ? pend_y : b_y;
            ex_frame[wr_slot] <= '0;
            hold[wr_slot]     <= '0;
            wr_slot           <= wr_slot + 1'b1;
        end

        if (b_kill && (a_kill || pend)) begin
            pend <= 1'b1; pend_x <= b_x; pend_y <= b_y;
        end else if (!a_kill)
            pend <= 1'b0;

        if (reset) begin
            ex_on <= '0;
            pend  <= 1'b0;
        end
    end
endmodule
