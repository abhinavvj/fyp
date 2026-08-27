`timescale 1ns/1ps

// ============================================================
// ctrl_fsm.v
// Control FSM: IDLE -> LOAD -> COMPUTE -> DONE
// ============================================================
module ctrl_fsm #(
    parameter NUM_MACS = 16   // number of MAC ops per inference (placeholder,
                              // depends on final CNN layer dimensions from Teammate A)
)(
    input  wire clk,
    input  wire rst_n,
    input  wire start,        // from CTRL.START register
    input  wire mac_valid_out,
    output reg  busy,
    output reg  done,
    output reg  mac_valid_in,
    output reg  accum_clear,
    output reg  [31:0] fetch_addr,   // address into Feature/Weight BRAM
    input  wire clear_done           // pulsed when RISC-V reads OUTPUT
);

    localparam IDLE    = 2'd0;
    localparam LOAD    = 2'd1;
    localparam COMPUTE = 2'd2;
    localparam DONE_ST = 2'd3;

    reg [1:0]  state;
    reg [31:0] mac_count;

        always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            busy         <= 1'b0;
            done         <= 1'b0;
            mac_valid_in <= 1'b0;
            accum_clear  <= 1'b0;
            mac_count    <= 32'd0;
            fetch_addr   <= 32'd0;
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        state       <= LOAD;
                        busy        <= 1'b1;
                        accum_clear <= 1'b1;
                        mac_count   <= 32'd0;
                        fetch_addr  <= 32'd0;
                    end
                end

                LOAD: begin
                    accum_clear  <= 1'b0;
                    state        <= COMPUTE;
                    mac_valid_in <= 1'b1;   // pulse for operand 0
                end

                COMPUTE: begin
                    // one operand consumed per cycle while mac_valid_in is high
                    if (mac_valid_in) begin
                        if (mac_count == NUM_MACS - 1) begin
                            mac_valid_in <= 1'b0;   // last operand issued
                        end else begin
                            mac_count  <= mac_count + 1;
                            fetch_addr <= fetch_addr + 1;
                        end
                    end
                    // wait for the final result to land before leaving
                    if (!mac_valid_in && mac_valid_out) begin
                        state <= DONE_ST;
                    end
                end

                DONE_ST: begin
                    busy <= 1'b0;
                    done <= 1'b1;
                    if (clear_done) begin
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
