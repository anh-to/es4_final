module top (
    input  wire clk12,
    output wire pll_locked,

    output wire hsync,
    output wire vsync,
    output wire valid_test,
    output wire [5:0] rgb,

    input  wire data,
    output wire latch,
    output wire nes_clock
);

    // ---------------- pixel clock ----------------
    wire pixel_clk;
    wire locked_clk;

    mypll pll_inst (
        .clock_in(clk12),
        .clock_out(pixel_clk),
        .locked(locked_clk)
    );

    assign pll_locked = locked_clk;

    // ---------------- VGA timing ----------------
    wire [9:0] row;
    wire [9:0] col;
    wire valid;

    vga vga_inst (
        .clk(pixel_clk),
        .row(row),
        .col(col),
        .hsync(hsync),
        .vsync(vsync),
        .valid(valid)
    );

    assign valid_test = valid;

    // One cycle at the start of vertical blanking.
    wire frame_tick;
    assign frame_tick = (row == 10'd480) && (col == 10'd0);

    // ---------------- NES controller ----------------
    // {A, B, Select, Start, Up, Down, Left, Right}; 1 = pressed.
    wire [7:0] buttons;

    nes nes_inst (
        .clk(pixel_clk),
        .data(data),
        .latch(latch),
        .nes_clock(nes_clock),
        .buttons(buttons)
    );

    // ---------------- player state ----------------
    wire [8:0] player_x;
    wire [1:0][8:0] pb_x;
    wire [1:0][7:0] pb_y;
    wire [1:0] pb_on;
    wire start_press; // Available for a future game state machine.

    player player_inst (
        .clk(pixel_clk),
        .reset(1'b0),
        .frame_tick(frame_tick),
        .play(1'b1),
        .buttons(buttons),
        .pb_clear(2'b00),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .start_press(start_press)
    );

    // ---------------- graphics ----------------
    // All coordinate conversion and color selection live in pattern_gen.
    pattern_gen graphics_inst (
        .clk(pixel_clk),
        .frame_tick(frame_tick),
        .row(row),
        .col(col),
        .valid(valid),
        .player_x(player_x),
        .pb_x(pb_x),
        .pb_y(pb_y),
        .pb_on(pb_on),
        .rgb(rgb)
    );

endmodule
