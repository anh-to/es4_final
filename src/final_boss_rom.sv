module enemy_rom (
    input  logic [3:0] pixel_x,
    input  logic [3:0] pixel_y,

    output logic [3:0] color_index,
    output logic [7:0] red,
    output logic [7:0] green,
    output logic [7:0] blue,
    output logic       opaque
);

    logic [63:0] row_bits;
    logic [5:0]  bit_offset;
    logic [23:0] rgb;

    // Each row contains 16 four-bit color indices.
    always_comb begin
        case (pixel_y)
            4'd0:  row_bits = 64'h221216ABBA882123;
            4'd1:  row_bits = 64'h22216EFEDDDD6122;
            4'd2:  row_bits = 64'h3314DFFFFFFF8122;
            4'd3:  row_bits = 64'h331AEEBBDEFFA122;
            4'd4:  row_bits = 64'h323BC767899DB622;
            4'd5:  row_bits = 64'h322B8666789AC723;
            4'd6:  row_bits = 64'h331AABE99DDCD614;
            4'd7:  row_bits = 64'h331ACFFC9FFEB234;
            4'd8:  row_bits = 64'h331889B77BBBA234;
            4'd9:  row_bits = 64'h441787767879A144;
            4'd10: row_bits = 64'h44269889B88C8144;
            4'd11: row_bits = 64'h4432898CE99B6345;
            4'd12: row_bits = 64'h44418CDDEEDA5544;
            4'd13: row_bits = 64'h54416CBCECC85555;
            4'd14: row_bits = 64'h5326AC99BCD85355;
            4'd15: row_bits = 64'h36ADBBDDDEDEA355;
            default: row_bits = 64'h0000000000000000;
        endcase
    end

    // Select a pixel, reading each row left to right.
    assign bit_offset  = {~pixel_x, 2'b00};
    assign color_index = row_bits[bit_offset +: 4];

    // Index zero is reserved for transparent pixels.
    assign opaque = (color_index != 4'd0);

    // Palette: convert each index to 24-bit RGB.
    always_comb begin
        case (color_index)
            4'h0: rgb = 24'h000000;
            4'h1: rgb = 24'hDDD9CA;
            4'h2: rgb = 24'hD7D4C8;
            4'h3: rgb = 24'hD4D1C4;
            4'h4: rgb = 24'hD3CDC0;
            4'h5: rgb = 24'hD0CDC0;
            4'h6: rgb = 24'hD0BDAD;
            4'h7: rgb = 24'hD1A495;
            4'h8: rgb = 24'hC59082;
            4'h9: rgb = 24'hB2786A;
            4'hA: rgb = 24'h95806C;
            4'hB: rgb = 24'h8C6A58;
            4'hC: rgb = 24'h8A5B4A;
            4'hD: rgb = 24'h6D533F;
            4'hE: rgb = 24'h6B4635;
            4'hF: rgb = 24'h3B2110;
            default: rgb = 24'h000000;
        endcase
    end

    assign {red, green, blue} = rgb;

endmodule