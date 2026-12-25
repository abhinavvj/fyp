`timescale 1ns/1ps

// Synchronous-memory dot-product controller.
// BRAM samples mem_rd_en and addresses at a rising edge.
// Its outputs become available after that edge; mac_valid_in
// qualifies those operands at the following rising edge.
module ctrl_fsm #(
    parameter COUNT_WIDTH = 16
)(
    input  wire clk,
    input  wire rst_n,
    input  wire soft_reset,
    input  wire start,
    input  wire clear_done,
    input  wire [COUNT_WIDTH-1:0] mac_total,
    input  wire mac_valid_out,

    output reg busy,
    output reg done,
    output wire accum_clear,
    output wire mem_rd_en,
    output wire [COUNT_WIDTH-1:0] fetch_index,
    output reg mac_valid_in
);

    localparam IDLE  = 2'd0;
    localparam CLEAR = 2'd1;
    localparam RUN   = 2'd2;

    reg [1:0] state;
    reg [COUNT_WIDTH-1:0] total;
    reg [COUNT_WIDTH-1:0] issued;
    reg [COUNT_WIDTH-1:0] completed;

    assign fetch_index = issued;

    // At most one activation/weight pair requested per clock.
    assign mem_rd_en =
        (state == RUN) && (issued < total) && !soft_reset;

    assign accum_clear = (state == CLEAR) || soft_reset;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            total        <= 0;
            issued       <= 0;
            completed    <= 0;
            busy         <= 0;
            done         <= 0;
            mac_valid_in <= 0;
        end else if (soft_reset) begin
            state        <= IDLE;
            total        <= 0;
            issued       <= 0;
            completed    <= 0;
            busy         <= 0;
            done         <= 0;
            mac_valid_in <= 0;
        end else begin

            // Delay request-valid by exactly the synchronous
            // memory read latency (one clock).
            mac_valid_in <= mem_rd_en;

            case (state)
                IDLE: begin
                    if (clear_done)
                        done <= 0;

                    // Wrapper only issues START for a valid count
                    // when no previous result is pending.
                    if (start) begin
                        total     <= mac_total;
                        issued    <= 0;
                        completed <= 0;
                        busy      <= 1;
                        done      <= 0;
                        state     <= CLEAR;
                    end
                end

                CLEAR: begin
                    // Accumulator is synchronously cleared here.
                    state <= RUN;
                end

                RUN: begin
                    if (mem_rd_en)
                        issued <= issued + 1'b1;

                    // Retire only actual MAC output-valid events.
                    // Issuing the final memory request is NOT DONE.
                    if (mac_valid_out) begin
                        completed <= completed + 1'b1;

                        if (completed == total - 1'b1) begin
                            busy  <= 0;
                            done  <= 1;
                            state <= IDLE;
                        end
                    end
                end

                default: begin
                    state        <= IDLE;
                    busy         <= 0;
                    done         <= 0;
                    mac_valid_in <= 0;
                end
            endcase
        end
    end
endmodule
