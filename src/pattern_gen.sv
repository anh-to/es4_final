module pattern_gen (
    input  logic       clk,
    input  logic [9:0] row,
    input  logic [9:0] col,
    input  logic       valid,
    output logic [5:0] rgb
);

    logic [9:0] block_x = 0;
    logic [9:0] block_x2 = 0;
    logic block;
    logic block2;

    // move block once per completed VGA frame
    always_ff @(posedge clk) begin
        if ((row == 524) && (col == 799)) begin
            if (block_x == 619)
                block_x <= 0;
            else
                block_x <= block_x + 1;
        end
    end

    always_ff @(posedge clk) begin
        if ((row == 524) && (col == 799)) begin
            if (block_x2 == 619)
                block_x2 <= 0;
            else
                block_x2 <= block_x2 + 2;
        end
    end
    // define where the block exists (10 x 10)
    assign block = (row >= 220 && row < 230) &&
            (col >= block_x && col < block_x + 10);

    assign block2 = (col >= 225 && col < 235) &&
            (row >= block_x2 && row < block_x2 + 10);

    // Color
    always_comb begin
        if (valid && block)
            rgb = 6'b111111;   // white
        else if (valid && block2)
            rgb = 6'b001100;   // green
            else
            rgb = 6'b000000;
    end

endmodule