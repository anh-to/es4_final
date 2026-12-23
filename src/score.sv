// Everything here is pretty much just a ripple adder
module score (
    input  logic        clk,
    input  logic        reset,      // new_game pulse from game_fsm: back to 00000
    input  logic        add,        // enemy_killed pulse from formation.sv
    input  logic        is_goei,    // killed_goei: 1 = Goei (80), 0 = bee (50)
    input  logic        boss,       // killed boss: max score = 99999     
    output logic [19:0] score_bcd   // {ten-thousands, thousands, hundreds, tens, ones}
);

logic [3:0] tens, hunds, thous, tthous;

assign tens = score_bcd[7:4];
assign hunds = score_bcd[11:8] ;
assign thous = score_bcd[15:12];
assign tthous = score_bcd[19:16];

logic [4:0] t_sum;
logic c1; // tens carry
logic [3:0] tens_n;
assign t_sum = {1'b0, tens} + (is_goei ? 5'd8 : 5'd5);
assign c1 = (t_sum >= 5'd10);
assign tens_n = c1 ? t_sum - 5'd10 : t_sum[3:0];

logic c2;
logic [3:0] hunds_n;
assign c2 = c1 && (hunds == 4'd9);
assign hunds_n = c2 ? 4'd0: hunds + {3'b0, c1};

logic c3;
logic [3:0] thous_n;
assign c3 = c2 && (thous == 4'd9);
assign thous_n = c3 ? 4'd0: thous + {3'b0, c2};

logic c4;
logic [3:0] tthous_n;
assign c4 = c3 && (tthous == 4'd9);
assign tthous_n = c4 ? 4'd0: tthous + {3'b0, c3};

initial score_bcd = 20'h00000;

always_ff@(posedge clk) begin
    if (reset)
    score_bcd <= 20'h00000; //back to zero
    else if(boss) begin
        score_bcd <= 20'h99999;
    end
    else if (add) begin
        if (c4)
            score_bcd <= 20'h99999;
        else
        score_bcd <= {tthous_n, thous_n, hunds_n, tens_n, 4'h0};
    end
end
endmodule