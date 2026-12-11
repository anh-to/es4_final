module text_writer (
    input  logic        clk,
    input  logic        frame_tick,
    input  logic [2:0]  game_state,
    input  logic [1:0]  lives,
    input  logic [3:0]  wave,
    input  logic [19:0] score_bcd,
    output logic        we,
    output logic [10:0] waddr,
    output logic [7:0]  wdata
);
    // Placeholder until Step 4: write nothing.
    assign we    = ____;
    assign waddr = ____;
    assign wdata = ____;
endmodule