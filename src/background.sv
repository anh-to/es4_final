// background.sv
// Scrolling starfield drawn behind everything else in the game.
//
// The stars are not stored in memory. Each pixel's position goes through a
// small hash, and a star is drawn where the low 10 bits of the hash are 0:
//
//   star_hash = (col * 17) ^ (y * 31)
//
// This looks random but gives the same result every frame, so the stars hold
// their pattern. It uses no block RAM and gives at most one star per line.
//
// Scrolling: scroll_y goes up by 1 at the end of each frame and wraps at 480
// (the screen height). y is the row minus scroll_y, also wrapped to 0..479,
// so the whole pattern moves down one screen pixel per frame.
//
// Timing: y * 31 is registered to shorten the path for the 25.125 MHz pixel
// clock. It lags row by one clock, which only affects col 0, outside the
// playfield. Otherwise the outputs are combinational from row and col, so
// they line up with stage 1 of pattern_gen.
//
// Inputs:
//   clk        25.125 MHz pixel clock
//   row, col   current screen position from vga.sv, including blanking
//              (row 0..524, col 0..799)
// Outputs:
//   star_on    1 = there is a star at this pixel
//   star_pixel 4-bit palette index for the star's color, chosen by col[1:0];
//              only used when star_on is 1
//
// pattern_gen.sv limits the stars to the playfield and draws them as the
// lowest-priority layer.
module background(
    input  logic clk,
    input  logic [9:0] row,
    input  logic [9:0] col,
    output logic star_on,
    output logic [3:0] star_pixel
);

logic [9:0] scroll_y = 0;

    // move stars downward once per frame
    always_ff @(posedge clk) begin
        if ((row == 524) && (col == 799))
            // wrap at 480 (the screen height) so the starfield never jumps
            scroll_y <= (scroll_y == 10'd479) ? 10'd0 : scroll_y + 10'd1;
    end

    logic [10:0] y;

    // y = (row - scroll_y) wrapped to 0..479, so the pattern moves DOWN one
    // row per frame (row + scroll_y would move it up)
    always_comb begin
        if (row >= scroll_y)
            y = {1'b0, row} - {1'b0, scroll_y};
        else
            y = {1'b0, row} + 11'd480 - {1'b0, scroll_y};
    end

    // y only changes once per line, so y * 31 is worked out here and registered
    // (keeps the per-pixel path short enough for the 25 MHz pixel clock). It lags
    // the row by one clock, which only matters at col 0, outside the playfield.
    logic [10:0] y31;
    always_ff @(posedge clk) y31 <= 11'(y * 31);

    logic [10:0] star_hash;
    assign star_hash = 11'(col * 17) ^ y31;

    always_comb begin

        star_on = 1'b0;

        // pseudo-random star locations
        // only the low 10 bits of the hash matter, so compare those directly
        star_on = (star_hash[9:0] == 10'd0);

        case (col[1:0])   // same as col % 4
            2'b00: star_pixel = 4'hC; // red
            2'b01: star_pixel = 4'hA; // green
            2'b10: star_pixel = 4'h9; // blue
            2'b11: star_pixel = 4'hE; // yellow
            default: star_pixel = 4'h7;
        endcase

    end

endmodule
