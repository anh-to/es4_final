module vga(
    input  logic clk,
    output logic [9:0] col,
    output logic [9:0] row,
    output logic hsync,
    output logic vsync,
    output logic valid
);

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
// horizontal sync
always_comb begin
    // high when visbile area, front, back porch
    if ((col >= 656) && (col < 752))
        hsync = 1'b0;
    else
        hsync = 1'b1;
end
// vertical sync
always_comb begin
    // high when visbile area, front, back porch
    if ((row >= 490) && (row < 492))
        vsync = 1'b0;
    else
        vsync = 1'b1;
end

assign valid = (row < 640) && (col < 480);

endmodule