module sprite_rom (
    input  logic [11:0] addr,
    output logic [3:0] pixel
);

    logic [3:0] rom [0:255];

    initial begin
        $readmemh("player.mem", rom);
    end
    assign pixel = rom[addr];

endmodule