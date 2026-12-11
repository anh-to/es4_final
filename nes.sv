// NES controller reader for the Galaga final project.
// Adapted from the ES 4 Lab 7 reader. Changes from the lab version:
//   - runs on the 25.125 MHz pixel clock (no SB_HFOSC), so `buttons` is already
//     in the same clock domain as game.sv and renderer.sv
//   - no logic-generated clock: NESclk is only used to make a one-cycle enable,
//     so every flip-flop is clocked by `clk`
//   - polls about 96 times per second (the lab polled 45.8 times), so each
//     60 Hz game frame sees fresh input
//   - latch and nes_clock are registered so they can't glitch on the wire

module nes (
    input  logic       clk,        // 25.125 MHz pixel clock from mypll
    input  logic       data,       // from controller
    output logic       latch,      // to controller
    output logic       nes_clock,  // to controller
    output logic [7:0] buttons     // {A, B, Select, Start, Up, Down, Left, Right}, 1 = pressed
);

    // 18-bit counter: rolls over every 2^18 / 25.125 MHz = 10.4 ms (95.8 Hz)
    logic [17:0] counter = 18'd0;
    always_ff @(posedge clk)
        counter <= counter + 18'd1;

    logic       NESclk;
    logic [9:0] NEScount;
    logic       sample;
    assign NESclk   = counter[7];           // 25.125 MHz / 256 = 98 kHz
    assign NEScount = counter[17:8];        // which NESclk cycle we are in
    assign sample   = (counter[7:0] == 8'h7F); // last cycle before NESclk rises

    // Controller signals (same timing as Lab 7, registered)
    initial begin
        latch     = 1'b0;
        nes_clock = 1'b0;
    end
    always_ff @(posedge clk) begin
        latch     <= (NEScount == 10'h3FF);                 // 1 period before rollover
        nes_clock <= (NEScount < 10'd8) ? NESclk : 1'b0;    // 8 pulses on counts 0..7
    end

    // Shift register + output register
    // A arrives first and ends in bit 7, Right arrives last and ends in bit 0.
    logic [7:0] shift_reg = 8'h00;
    initial buttons = 8'h00;

    always_ff @(posedge clk) begin
        if (sample) begin
            if (NEScount < 10'd8)
                shift_reg <= {shift_reg[6:0], data};
            else if (NEScount == 10'd8)
                buttons <= ~shift_reg;      // data is active-LOW: 0 = pressed
        end
    end

endmodule