module sprite_rom #(
    parameter FILE = "player.mem"   // which sprite to load (bee: "bee.mem")
) (
    input  logic [11:0] addr,
    output logic [3:0] pixel
);

    logic [3:0] rom [0:255];

    initial begin
        $readmemh(FILE, rom);
    end
    // Only sprite 0 (the player, 256 pixels) is loaded so far, so use the
    // low 8 address bits. Widen rom[] when more sprites are added.
    assign pixel = rom[addr[7:0]];

endmodule