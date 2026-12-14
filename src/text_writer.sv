// text_writer.sv
// Game side of the text / HUD layer (build plan Part 7).
//
// Once per frame (starting at frame_tick, during vertical blank) it rewrites every
// text slot on screen into the tile map, one character per clock (44 clocks).
// Each slot always gets written, with spaces when it has nothing to show, so the
// screen never needs a separate "clear" step when the game state changes.
//
// Layout (tile coordinates, 40 x 30 tiles of 8x8 game pixels; playfield is tx 6..33):
//   left margin   ty 2  "SCORE"        ty 3  5-digit score
//                 ty 6  "LIVES"        ty 7  lives
//   right margin  ty 2  "ROUND"        ty 3  round number
//   center        ty 12 message 1      ty 15 message 2
//                 (ROUND_START of the boss round says "BOSS ROUND"; WIN says "YOU  WIN")
//
// Character codes: code = ASCII - 0x20 (space = 0, '0' = 16, 'A' = 33).

module text_writer #(
    parameter logic [3:0] BOSS_WAVE = 4'd5   // must match game_fsm MAX_WAVE
) (
    input  logic        clk,
    input  logic        frame_tick,

    input  logic [2:0]  game_state,    // S_* codes from game_fsm
    input  logic [1:0]  lives,
    input  logic [3:0]  wave,
    input  logic [19:0] score_bcd,     // 5 BCD digits, most significant first

    output logic        we,
    output logic [10:0] waddr,         // {ty[4:0], tx[5:0]} for text_layer
    output logic [7:0]  wdata          // {color[1:0], char[5:0]}
);

    localparam logic [2:0] S_TITLE = 3'd0, S_ROUND = 3'd1, S_PLAY = 3'd2,
                           S_HIT   = 3'd3, S_GAME_OVER = 3'd4, S_WIN = 3'd5;

    localparam logic [1:0] WHITE = 2'd0, RED = 2'd1, YELLOW = 2'd2, CYAN = 2'd3;

    localparam int NUM_SLOTS = 44;

    // Fixed strings (8 bits per character, first character in the top byte)
    localparam logic [8*5-1:0]  STR_SCORE  = "SCORE";
    localparam logic [8*5-1:0]  STR_LIVES  = "LIVES";
    localparam logic [8*5-1:0]  STR_ROUND  = "ROUND";
    localparam logic [8*10-1:0] STR_GALAGA = "  GALAGA  ";
    localparam logic [8*10-1:0] STR_OVER   = "GAME  OVER";
    localparam logic [8*10-1:0] STR_WIN    = " YOU  WIN ";
    localparam logic [8*10-1:0] STR_BOSS   = "BOSS ROUND";
    localparam logic [8*10-1:0] STR_BLANK  = "          ";
    localparam logic [8*11-1:0] STR_START  = "PRESS START";

    // ASCII byte -> 6-bit character code
    function automatic logic [5:0] code(input logic [7:0] ascii);
        logic [7:0] c;
        c    = ascii - 8'h20;
        code = c[5:0];
    endfunction

    // digit 0..9 -> character code
    function automatic logic [5:0] digit(input logic [3:0] d);
        digit = 6'd16 + {2'b00, d};
    endfunction

    // character i (0 = first) of an n-character string
    function automatic logic [7:0] str_char(input logic [8*11-1:0] s, input int n, input logic [5:0] i);
        str_char = s[8*(n-1-int'(i)) +: 8];
    endfunction

    // round number as two digits (tens is 0 or 1, since wave <= 15)
    logic       wave_tens;
    logic [3:0] wave_ones;
    assign wave_tens = (wave >= 4'd10);
    assign wave_ones = wave_tens ? (wave - 4'd10) : wave;

    // ---------------- slot table ----------------
    // For slot number s: where it goes (tx, ty), which character, which color.
    logic [5:0] slot;
    logic [5:0] s_tx;
    logic [4:0] s_ty;
    logic [5:0] s_char;
    logic [1:0] s_color;

    always_comb begin
        s_tx    = 6'd0;
        s_ty    = 5'd0;
        s_char  = 6'd0;    // space
        s_color = WHITE;

        if (slot < 6'd5) begin                         // "SCORE" label
            s_tx = 6'd1 + slot;            s_ty = 5'd2;  s_color = RED;
            s_char = code(str_char({48'd0, STR_SCORE}, 5, slot));
        end else if (slot < 6'd10) begin               // score digits
            s_tx = 6'd1 + slot - 6'd5;     s_ty = 5'd3;
            s_char = digit(score_bcd[4*(4 - (slot - 6'd5)) +: 4]);
        end else if (slot < 6'd15) begin               // "LIVES" label
            s_tx = 6'd1 + slot - 6'd10;    s_ty = 5'd6;  s_color = RED;
            s_char = code(str_char({48'd0, STR_LIVES}, 5, slot - 6'd10));
        end else if (slot == 6'd15) begin              // lives digit
            s_tx = 6'd1 + 6'd0;            s_ty = 5'd7;
            s_char = digit({2'b00, lives});
        end else if (slot < 6'd21) begin               // "ROUND" label
            s_tx = 6'd35 + (slot - 6'd16);  s_ty = 5'd2;  s_color = RED;
            s_char = code(str_char({48'd0, STR_ROUND}, 5, slot - 6'd16));
        end else if (slot < 6'd23) begin               // round number
            s_tx = 6'd35 + (slot - 6'd21);  s_ty = 5'd3;
            if (game_state == S_TITLE)
                s_char = 6'd0;                         // no round number on the title screen
            else if (slot == 6'd21)
                s_char = wave_tens ? digit(4'd1) : digit(wave_ones);
            else
                s_char = wave_tens ? digit(wave_ones) : 6'd0;
        end else if (slot < 6'd33) begin               // message 1 (10 chars, center)
            s_tx = 6'd15 + (slot - 6'd23);  s_ty = 5'd12;  s_color = YELLOW;
            case (game_state)
                S_TITLE:     s_char = code(str_char({8'd0, STR_GALAGA}, 10, slot - 6'd23));
                S_GAME_OVER: begin
                    s_char  = code(str_char({8'd0, STR_OVER}, 10, slot - 6'd23));
                    s_color = RED;
                end
                S_WIN: begin
                    s_char  = code(str_char({8'd0, STR_WIN}, 10, slot - 6'd23));
                    s_color = YELLOW;
                end
                S_ROUND: if (wave == BOSS_WAVE) begin  // "BOSS ROUND"
                    s_color = RED;
                    s_char  = code(str_char({8'd0, STR_BOSS}, 10, slot - 6'd23));
                end else begin                         // " ROUND 1  " or " ROUND 12 "
                    s_color = CYAN;
                    case (slot - 6'd23)
                        6'd1:    s_char = code("R");
                        6'd2:    s_char = code("O");
                        6'd3:    s_char = code("U");
                        6'd4:    s_char = code("N");
                        6'd5:    s_char = code("D");
                        6'd7:    s_char = wave_tens ? digit(4'd1) : digit(wave_ones);
                        6'd8:    s_char = wave_tens ? digit(wave_ones) : 6'd0;
                        default: s_char = 6'd0;
                    endcase
                end
                default:     s_char = code(str_char({8'd0, STR_BLANK}, 10, slot - 6'd23));
            endcase
        end else begin                                 // message 2 (11 chars, center)
            s_tx = 6'd14 + (slot - 6'd33);  s_ty = 5'd15;
            if (game_state == S_TITLE || game_state == S_GAME_OVER || game_state == S_WIN)
                s_char = code(str_char(STR_START, 11, slot - 6'd33));
            else
                s_char = 6'd0;
        end
    end

    // ---------------- writer: one slot per clock after frame_tick ----------------
    logic busy = 1'b0;
    initial begin
        slot  = 6'd0;
        we    = 1'b0;
        waddr = 11'd0;
        wdata = 8'd0;
    end

    always_ff @(posedge clk) begin
        we <= 1'b0;
        if (frame_tick) begin
            busy <= 1'b1;
            slot <= 6'd0;
        end else if (busy) begin
            we    <= 1'b1;
            waddr <= {s_ty, s_tx};
            wdata <= {s_color, s_char};
            if (slot == 6'(NUM_SLOTS - 1))
                busy <= 1'b0;
            else
                slot <= slot + 6'd1;
        end
    end

endmodule