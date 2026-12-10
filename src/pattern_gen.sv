module pattern_gen #(
    parameter int NUM_BULLETS = 8          // must match player.sv
) (
    input  logic clk,
    input  logic frame_tick,
    input  logic [9:0] row,
    input  logic [9:0] col,
    input  logic valid,
    input  logic [8:0] player_x,
    input  logic [NUM_BULLETS-1:0][8:0] pb_x,
    input  logic [NUM_BULLETS-1:0][7:0] pb_y,
    input  logic [NUM_BULLETS-1:0]      pb_on,

    // from game_fsm
    input  logic       ship_visible,  // 0 hides the ship (title, game over, blinking)
    input  logic [2:0] game_state,    // S_* codes from game_fsm
    input  logic [1:0] lives,
    // from text_layer (Part 7): text is drawn on top of everything
    input  logic       text_on,
    input  logic [5:0] text_rgb,

    output logic [5:0] rgb
);
    wire [8:0] gx = col[9:1];
    wire [8:0] gy = row[9:1];
    localparam logic [8:0] SHIP_Y = 9'd220;
    wire in_player = ship_visible &&
        (gx >= player_x) && (gx < player_x + 9'd16) &&
        (gy >= SHIP_Y) && (gy < SHIP_Y + 9'd16);
    wire [8:0] dx = gx - player_x;
    wire [8:0] dy = gy - SHIP_Y;
    wire [11:0] sprite_addr = in_player
        ? {4'd0, dy[3:0], dx[3:0]} : 12'd0;
    wire [3:0] sprite_pixel;
    wire [5:0] sprite_rgb;
    sprite_rom SPRITE (.addr(sprite_addr), .pixel(sprite_pixel));
    palette PAL (.index(sprite_pixel), .rgb(sprite_rgb));
    // in_bullet is 1 if this pixel is inside any active bullet
    logic in_bullet;
    always_comb begin
        in_bullet = 1'b0;
        for (int i = 0; i < NUM_BULLETS; i++)
            if (pb_on[i] &&
                (gx >= pb_x[i]) && (gx < pb_x[i] + 9'd2) &&
                (gy >= {1'b0, pb_y[i]}) && (gy < {1'b0, pb_y[i]} + 9'd4))
                in_bullet = 1'b1;
    end
    // Scrolling starfield (background.sv), colored through the shared palette.
    // Stars are drawn only inside the playfield; the side margins stay black
    // for the score / lives text.
    logic       star_on;
    logic [3:0] star_pixel;
    logic [5:0] star_rgb;

    background STARS (
        .clk(clk),
        .row(row),
        .col(col),
        .star_on(star_on),
        .star_pixel(star_pixel)
    );

    palette PAL_STAR (
        .index(star_pixel),
        .rgb(star_rgb)
    );

    wire in_playfield = (gx >= 9'd48) && (gx < 9'd272);
    wire [5:0] background_rgb = (star_on && in_playfield) ? star_rgb : 6'b000000;
    wire on_border = (gx == 9'd47) || (gx == 9'd272);

    always_comb begin
        rgb = 6'b000000;
        if (valid) begin
            rgb = background_rgb;
            if (text_on)
                rgb = text_rgb;
            else if (in_bullet)
                rgb = 6'b111111;
            else if (in_player && sprite_pixel != 4'h0)
                rgb = sprite_rgb;
            else if (on_border)
                rgb = 6'b000011;
        end
    end
endmodule