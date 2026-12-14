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

    logic [15:0] color_hash; 
    logic [2:0]  color_sel;  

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
