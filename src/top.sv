// Galaga top level -- Stage 3: teammate's VGA top + NES reader + frame_tick
// + a white 16x16 placeholder ship at a FIXED position.
//
// Changes from the VGA test top.sv (marked "NEW" or "CHANGED" below):
//   - CHANGED: removed pll_test (it was on pin 28, which the NES controller clock uses)
//   - CHANGED: pll_locked now outputs the PLL's lock signal (it was wired to clk12)
//   - NEW: NES controller ports and the nes reader
//   - NEW: frame_tick, game coordinates gx/gy, and the white box drawn over pattern_gen
module top(
    // pll clk: 12 MHz
    input  wire clk12,
    output wire pll_locked,

    output wire hsync,
    output wire vsync,
    output wire valid_test,

    output logic [5:0] rgb,

    // NEW: NES controller
    input  wire data,
    output wire latch,
    output wire nes_clock
);

wire pixel_clk;
wire locked_clk;

wire [9:0] row;
wire [9:0] col;
wire valid;

mypll pll_inst (
    .clock_in(clk12),
    .clock_out(pixel_clk),
    .locked(locked_clk)
);

vga vga_inst (
    .clk(pixel_clk),
    .row(row),
    .col(col),
    .hsync(hsync),
    .vsync(vsync),
    .valid(valid)
);

// teammate's test pattern becomes the background for now
wire [5:0] pattern_rgb;
pattern_gen pattern_gen_inst (
    .clk(pixel_clk),
    .row(row),
    .col(col),
    .valid(valid),
    .rgb(pattern_rgb)
);

assign pll_locked = locked_clk;   // CHANGED: was clk12
assign valid_test = valid;

// ---------------- NEW: controller ----------------
wire [7:0] buttons;   // {A, B, Select, Start, Up, Down, Left, Right}, 1 = pressed
nes nes_inst (
    .clk(pixel_clk),
    .data(data),
    .latch(latch),
    .nes_clock(nes_clock),
    .buttons(buttons)
);

// ---------------- NEW: frame tick ----------------
// one-cycle pulse at the start of vertical blank; all game state updates on it
wire frame_tick = (row == 10'd480) && (col == 10'd0);

// ---------------- NEW: game coordinates (320x240) ----------------
wire [8:0] gx = col[9:1];
wire [8:0] gy = row[9:1];

// ---------------- NEW: placeholder ship ----------------
wire [8:0] player_x = 9'd152;     // fixed in Stage 3; player.sv drives it in Stage 4
localparam [8:0] SHIP_Y = 9'd220;

wire in_player = (gx >= player_x) && (gx < player_x + 9'd16) &&
                 (gy >= SHIP_Y)   && (gy < SHIP_Y + 9'd16);

// draw order: ship over the background; black outside the visible area
always_comb begin
    if (!valid)          rgb = 6'b000000;
    else if (in_player)  rgb = 6'b111111;   // white placeholder
    else                 rgb = pattern_rgb;
end

endmodule