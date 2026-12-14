module score (
    input  logic        clk,
    input  logic        reset,      // new_game pulse from game_fsm: back to 00000
    input  logic        add,        // enemy_killed pulse from formation.sv
    input  logic        is_goei,    // killed_goei: 1 = Goei (80), 0 = bee (50)
    output logic [19:0] score_bcd   // {ten-thousands, thousands, hundreds, tens, ones}
);

logic [3:0] tens, hunds, thous, tthous,

assign tens = [7:4] score_bcd;
assign hunds = [11:8] score_bcd;
assign thous = [15:12] score_bcd;
assign tthous = [19:16] score_bcd;

logic [4:0] t_sum;
logic c1;
logic [3:0] tens_n;
assign t_sum = {1'b0, tens} + (is_goei ? 5'd8 : 5'd5);
assign c1 <= (t_sum >= 5'd10);
assign ten_n = c1 ? t_sum - 5'd10 : t_sum[3:0];



endmodule