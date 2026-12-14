module palette #(
    parameter FILE = "palette.mem"   // the boss uses "boss_palette.mem"
) (
    input  logic [3:0] index,
    output logic [5:0] rgb
);

    logic [5:0] mem [0:15];

    initial begin
        $readmemh(FILE, mem);
    end

    assign rgb = mem[index];

endmodule