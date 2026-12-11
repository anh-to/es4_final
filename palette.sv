module palette (
    input  logic [3:0] index,
    output logic [5:0] rgb
);

    logic [5:0] mem [0:15];

    initial begin
        $readmemh("palette.mem", mem);
    end

    assign rgb = mem[index];

endmodule