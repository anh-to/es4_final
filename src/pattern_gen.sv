module pattern_gen (
    input  logic       clk,
    input  logic [9:0] row,
    input  logic [9:0] col,
    input  logic       valid,
    output logic [5:0] rgb
);

    logic [9:0] sprite_x = 0;
    localparam SPRITE_Y = 100;
    
    always_ff @(posedge clk) begin
    if ((row == 524) && (col == 799)) begin

        if (sprite_x < 624)
            sprite_x <= sprite_x + 1;
        else
            sprite_x <= 0;

    end
end

    logic inside_sprite;

    logic [3:0] sx;
    logic [3:0] sy;

    logic [7:0] sprite_addr;

    logic [3:0] sprite_pixel;
    logic [5:0] sprite_rgb;

    logic [9:0] dx;
    logic [9:0] dy;

    assign inside_sprite =
    (col >= sprite_x) &&
    (col <  sprite_x + 16) &&
    (row >= SPRITE_Y) &&
    (row <  SPRITE_Y + 16);

    assign dx = col - sprite_x;
    assign dy = row - SPRITE_Y;

    assign sx = dx[3:0];
    assign sy = dy[3:0];

    assign sprite_addr = {sy, sx};

    sprite_rom SPRITE (
        .addr(sprite_addr),
        .pixel(sprite_pixel)
    );

    palette PAL (
        .index(sprite_pixel),
        .rgb(sprite_rgb)
    );

    always_comb begin
        rgb = 6'b000000;

        if (valid &&
            inside_sprite &&
            sprite_pixel != 4'h0)
            rgb = sprite_rgb;
    end

endmodule