module renderer(
    input  logic        clk,
    input  logic [9:0]  row,
    input  logic [9:0]  col,
    input  logic        valid,

    output logic [5:0]  rgb
);

    localparam SPRITE_X = 100;
    localparam SPRITE_Y = 100;

    logic [8:0] gx;
    logic [7:0] gy;

    assign gx = col[9:1];
    assign gy = row[9:1];

    logic inside_sprite;

    assign inside_sprite =
           (gx >= SPRITE_X)
        && (gx <  SPRITE_X + 16)
        && (gy >= SPRITE_Y)
        && (gy <  SPRITE_Y + 16);

    logic [3:0] sx;
    logic [3:0] sy;

    assign sx = gx - SPRITE_X;
    assign sy = gy - SPRITE_Y;

    logic [7:0] sprite_addr;

    assign sprite_addr = {sy, sx};

    logic [3:0] sprite_pixel;

    sprite_rom SPRITE(
        .addr(sprite_addr),
        .pixel(sprite_pixel)
    );

    logic [5:0] sprite_rgb;

    palette PAL(
        .index(sprite_pixel),
        .rgb(sprite_rgb)
    );

    always_comb begin

        rgb = 6'b000000;

        if (valid) begin

            if (inside_sprite && sprite_pixel != 0)
                rgb = sprite_rgb;
            else
                rgb = 6'b000000;

        end

    end

endmodule