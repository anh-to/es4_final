module top(
    // pll clk: 12 MHz
    input  wire clk12,
    // new clk: 25.125 MHz
    output wire pll_test,
    output wire pll_locked,

    output wire hsync,
    output wire vsync,
    output wire valid_test,

    output logic [5:0] rgb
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

pattern_gen pattern_gen_inst (
    .clk(pixel_clk),
    .row(row),
    .col(col),
    .valid(valid),
    .rgb(rgb)
);

assign pll_test = pixel_clk;
assign pll_locked = clk12;
assign valid_test = valid;

endmodule