module text_layer (
    input  logic        clk,
    input  logic [9:0]  row,
    input  logic [9:0]  col,
    input  logic        we,       // write port from text_writer (unused until Step 3)
    input  logic [10:0] waddr,
    input  logic [7:0]  wdata,
    output logic        text_on,
    output logic [5:0]  text_rgb
);

    wire [5:0] tx = col[9:4];
    wire [5:0] ty = row[9:4];
    wire [2:0] fx = col[3:1];
    wire [2:0] fy = row[3:1];

    assign text_on = tx[0] ^ ty[0];
    assign text_rgb = 6'b001111;
endmodule