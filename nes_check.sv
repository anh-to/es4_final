// Synthesizable check harness: nes.sv wired to a model of the controller's
// 4021 shift register. Pressed buttons are given by PRESSED (1 = pressed).
module nes_check #(parameter logic [7:0] PRESSED = 8'b1001_0010) (
    input  logic       clk,
    output logic [7:0] buttons
);
    logic data, latch, nes_clock;
    nes dut (.clk(clk), .data(data), .latch(latch), .nes_clock(nes_clock), .buttons(buttons));

    // Controller model: latch loads the buttons (active low, A first),
    // each rising edge of nes_clock shifts the next button out.
    logic [7:0] sr = 8'hFF;
    logic nclk_d = 1'b0;
    always_ff @(posedge clk) begin
        nclk_d <= nes_clock;
        if (latch)                   sr <= ~PRESSED;
        else if (nes_clock & ~nclk_d) sr <= {sr[6:0], 1'b1};
    end
    assign data = sr[7];
endmodule