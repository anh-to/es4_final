// Draw game objects in 320x240 coordinates, scaled to 640x480 VGA.
// Movement and firing are handled by player.sv, not this module.
module pattern_gen (
    // Retained for compatibility with top.sv; currently unused.
    input  logic clk,
    input  logic frame_tick,
    input  logic [9:0] row,
    input  logic [9:0] col,
    input  logic valid,

    input  logic [8:0] player_x,
    input  logic [1:0][8:0] pb_x,
    input  logic [1:0][7:0] pb_y,
    input  logic [1:0] pb_on,

    output logic [5:0] rgb
);

    // Each logical game pixel occupies 2x2 screen pixels.
    wire [8:0] gx = col[9:1];
    wire [8:0] gy = row[9:1];

    // ---------------- player artwork ----------------
    // Must match the fixed ship height in player.sv.
    localparam logic [8:0] SHIP_Y = 9'd220;

    wire in_player =
        (gx >= player_x) && (gx < player_x + 9'd16) &&
        (gy >= SHIP_Y) && (gy < SHIP_Y + 9'd16);

    wire [8:0] dx = gx - player_x;
    wire [8:0] dy = gy - SHIP_Y;

    // Match the branch's 12-bit {sprite_id, y, x} interface.
    // Gate off-screen requests to address zero; only player ID 0 is used.
    wire [11:0] sprite_addr = in_player
        ? {4'd0, dy[3:0], dx[3:0]} : 12'd0;
    wire [3:0] sprite_pixel;
    wire [5:0] sprite_rgb;

    sprite_rom SPRITE (
        .addr(sprite_addr),
        .pixel(sprite_pixel)
    );

    palette PAL (
        .index(sprite_pixel),
        .rgb(sprite_rgb)
    );

    // ---------------- bullets: 2x4 game pixels ----------------
    wire in_pb0 = pb_on[0] &&
        (gx >= pb_x[0]) && (gx < pb_x[0] + 9'd2) &&
        (gy >= {1'b0, pb_y[0]}) &&
        (gy < {1'b0, pb_y[0]} + 9'd4);

    wire in_pb1 = pb_on[1] &&
        (gx >= pb_x[1]) && (gx < pb_x[1] + 9'd2) &&
        (gy >= {1'b0, pb_y[1]}) &&
        (gy < {1'b0, pb_y[1]} + 9'd4);

    // ---------------- background ----------------
    // Replace this constant with starfield colors when that module is ready.
    wire [5:0] background_rgb = 6'b000000;
    wire on_border = (gx == 9'd47) || (gx == 9'd272);

    // ---------------- ROUND ONE ----------------
    // This artwork uses full-resolution screen coordinates.
    // wire round_one_on;
    // round_one_sprite round_text (
    //     .pixel_x(col),
    //     .pixel_y(row),
    //     .sprite_on(round_one_on)
    // );

    // ---------------- final color selection ----------------
    // Priority: text, bullets, player, border, background.
    // This is the only block that drives rgb.
    always_comb begin
        rgb = 6'b000000;
        if (valid) begin
            rgb = background_rgb;
            // if (round_one_on)
            //     rgb = 6'b111111;
            if (in_pb0 || in_pb1)
                rgb = 6'b111111;
            else if (in_player && sprite_pixel != 4'h0)
                rgb = sprite_rgb;
            else if (on_border)
                rgb = 6'b000011;
        end
    end

endmodule
