// VGA timing for 640x480 @ 60 Hz (800 x 525 total, 25.125 MHz pixel clock).
// Changes from the original:
//   - FIX: valid had row and col swapped. It must be (col < 640) && (row < 480).
//   - row and col start at 0, so simulations don't begin with X values.
module vga(
    input  logic clk,
    output logic [9:0] col,
    output logic [9:0] row,
    output logic hsync,
    output logic vsync,
    output logic valid
);

initial begin
    col = 10'd0;
    row = 10'd0;
end

always_ff @(posedge clk) begin
    if (col == 799) begin
        col <= 0;

        if (row == 524)
            row <= 0;
        else
            row <= row + 1;
    end
    else begin
        col <= col + 1;
    end
end

// horizontal sync: low during the sync pulse, high otherwise
always_comb begin
    if ((col >= 656) && (col < 752))
        hsync = 1'b0;
    else
        hsync = 1'b1;
end

// vertical sync: low during the sync pulse, high otherwise
always_comb begin
    if ((row >= 490) && (row < 492))
        vsync = 1'b0;
    else
        vsync = 1'b1;
end

// visible area is 640 columns x 480 rows
assign valid = (col < 640) && (row < 480);

endmodule