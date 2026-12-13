module final_boss (
    input  logic clk,
    input  logic reset,
    input  logic frame_tick,
    input  logic hit,
    input  logic new_round,

    output logic [9:0] enemy_x,
    output logic [9:0] enemy_y,
    output logic       enemy_alive
);

    typedef enum logic [1:0] {
        ENTER,
        WAIT,
        MOVE,
        DEAD
    } state_t;

    state_t state;
    logic [9:0] frame_count;

    always_ff @(posedge clk) begin
        if (reset) begin
            state       <= ENTER;
            frame_count <= 10'd0;
            enemy_x     <= 10'd100;
            enemy_y     <= 10'd240;
            enemy_alive <= 1'b1;

        end else if (new_round) begin
            state       <= ENTER;
            frame_count <= 10'd0;
            enemy_x     <= 10'd100;
            enemy_y     <= 10'd240;
            enemy_alive <= 1'b1;

        end else if (hit && enemy_alive) begin
            state       <= DEAD;
            enemy_alive <= 1'b0;
            frame_count <= 10'd0;

        end else if (frame_tick) begin
            case (state)
                ENTER: begin
                    // Move upward and right toward the center.
                    if (enemy_x < 10'd144)
                        enemy_x <= enemy_x + 10'd1;

                    if (enemy_y > 10'd104)
                        enemy_y <= enemy_y - 10'd1;

                    if (enemy_x == 10'd144 &&
                        enemy_y == 10'd104) begin
                        state       <= WAIT;
                        frame_count <= 10'd0;
                    end
                end

                WAIT: begin
                    // Wait approximately five seconds at 60 Hz.
                    if (frame_count == 10'd299) begin
                        frame_count <= 10'd0;
                        state       <= MOVE;
                    end else begin
                        frame_count <= frame_count + 10'd1;
                    end
                end

                MOVE: begin
                    // Right edge: 272 - 32 = 240.
                    if (enemy_x < 10'd240)
                        enemy_x <= enemy_x + 10'd1;

                    // Bottom edge: 240 - 32 = 208.
                    if (enemy_y < 10'd208)
                        enemy_y <= enemy_y + 10'd1;

                    // Move for approximately one second.
                    if (frame_count == 10'd59) begin
                        frame_count <= 10'd0;
                        state       <= WAIT;
                    end else begin
                        frame_count <= frame_count + 10'd1;
                    end
                end

                DEAD: begin
                    enemy_alive <= 1'b0;
                    frame_count <= 10'd0;
                end

                default: ;
            endcase
        end
    end

endmodule