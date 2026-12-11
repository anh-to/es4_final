// text_layer.sv
// Text / HUD layer (build plan Part 7): draws a 40x30 grid of 8x8 characters
// over the whole 320x240 game screen.
//
// - Tile map: dual-port RAM (Lab 7 style). The game side writes a character code
//   into port A; this module reads port B every pixel. Address = ty * 64 + tx
//   (a shift, not a multiply), so 2048 entries, of which 40 x 30 are used.
//   Each entry: bits [5:0] = character code (ASCII - 0x20), bits [7:6] = color.
// - Font ROM: 64 characters x 8 rows, from font.mem (bit 7 = leftmost pixel).
//
// Both memories have a 1-clock read delay, so the tile is fetched 2 screen pixels
// ahead (col + 2). After the two reads, the font row lines up with the current
// pixel again, and nothing else in the design needs to be delayed.

module text_layer (
    input  logic        clk,
    input  logic [9:0]  row,
    input  logic [9:0]  col,

    // write port (from text_writer)
    input  logic        we,
    input  logic [10:0] waddr,     // {ty[4:0], tx[5:0]}
    input  logic [7:0]  wdata,     // {color[1:0], char[5:0]}

    output logic        text_on,   // 1 = draw a text pixel here
    output logic [5:0]  text_rgb
);

    // ---------------- tile map (dual-port RAM) ----------------
    logic [7:0] tile_map [0:2047];
    initial begin
        for (int i = 0; i < 2048; i++)
            tile_map[i] = 8'h00;   // all spaces, color 0
    end

    always_ff @(posedge clk)
        if (we)
            tile_map[waddr] <= wdata;

    // Stage 1: read the tile 2 screen pixels ahead.
    // Each tile is 8 game pixels = 16 screen pixels, so tx = col / 16, ty = row / 16.
    logic [9:0] col_ahead;
    assign col_ahead = col + 10'd2;

    logic [7:0] tile_q;
    always_ff @(posedge clk)
        tile_q <= tile_map[{row[8:4], col_ahead[9:4]}];

    // ---------------- font ROM ----------------
    logic [7:0] font [0:511];
    initial $readmemh("font.mem", font);

    // Stage 2: read the font row for that character.
    // Row within the character = game pixel row mod 8 = row[3:1].
    logic [7:0] font_q;
    logic [1:0] color_q;
    always_ff @(posedge clk) begin
        font_q  <= font[{tile_q[5:0], row[3:1]}];
        color_q <= tile_q[7:6];
    end

    // Stage 3 (combinational): pick the bit for this pixel.
    // Column within the character = game pixel column mod 8 = col[3:1].
    logic [2:0] fx;
    assign fx      = col[3:1];
    assign text_on = font_q[3'd7 - fx];

    always_comb begin
        case (color_q)
            2'd0:    text_rgb = 6'b111111;   // white
            2'd1:    text_rgb = 6'b110000;   // red
            2'd2:    text_rgb = 6'b111100;   // yellow
            default: text_rgb = 6'b001111;   // cyan
        endcase
    end

endmodule