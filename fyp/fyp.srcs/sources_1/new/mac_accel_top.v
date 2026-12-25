`timescale 1ns/1ps

// INT8 dot-product accelerator with independent synchronous memories.
// DATA_WIDTH must remain 8 and ACC_WIDTH must remain 32 for the
// existing fixed 8-row Wallace tree and 32-bit MMIO result.
//
// 32-byte MMIO window at base 0x4000_0000:
// +0x00 CTRL: bit 0 START, bit 1 RESET (RESET has priority).
// +0x04 STATUS: bit 0 BUSY, bit 1 DONE, bit 2 ERROR.
// +0x08 FEATURE_PTR: first activation element address.
// +0x0C OUTPUT: signed INT32 result; reading when DONE clears DONE.
// +0x10 WEIGHT_PTR: first weight element address.
// +0x14 MAC_COUNT: number of consecutive operand pairs, 1..65535.
//
// MMIO writes and reads are one-cycle strobes on the common clock.
// START latches both pointers and the count. START is rejected when
// BUSY, DONE, or invalid count. Config writes while BUSY are rejected.
// ERROR stays set until RESET or the next accepted START.
// Read OUTPUT only after DONE; an early read returns zero.
// No hidden assumption of paired addresses or zero-latency memory.

module mac_accel_top #(
    parameter DATA_WIDTH  = 8,
    parameter ACC_WIDTH   = 32,
    parameter NUM_MACS    = 16, // reset default, not fixed transaction size
    parameter APPROX_MODE = 0,
    parameter APPROX_LSBS = 4,
    parameter [32:0] FEATURE_DEPTH = 33'h1_0000_0000,
    parameter [32:0] WEIGHT_DEPTH  = 33'h1_0000_0000
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    input  wire wr_en,
    input  wire rd_en,
    output reg  [31:0] rdata,
    
    output wire busy,

    // One-cycle synchronous BRAM read interface.
    // Both memories sample enable/address on the same rising edge.
    output wire        bram_rd_en,
    output wire [31:0] feature_addr,
    output wire [31:0] weight_addr,
    input  wire signed [DATA_WIDTH-1:0] bram_a,
    input  wire signed [DATA_WIDTH-1:0] bram_b
);

    localparam [31:0] BASE_ADDR   = 32'h4000_0000;
    localparam [4:0]  CTRL_OFF    = 5'h00;
    localparam [4:0]  STATUS_OFF  = 5'h04;
    localparam [4:0]  FEATURE_OFF = 5'h08;
    localparam [4:0]  OUTPUT_OFF  = 5'h0C;
    localparam [4:0]  WEIGHT_OFF  = 5'h10;
    localparam [4:0]  COUNT_OFF   = 5'h14;

    localparam COUNT_WIDTH = 16;

    wire [4:0] reg_addr = addr[4:0];
    wire addr_hit = (addr[31:5] == BASE_ADDR[31:5]);
    wire wr_hit = wr_en && addr_hit;
    wire rd_hit = rd_en && addr_hit;

    reg [31:0] feature_ptr;
    reg [31:0] weight_ptr;
    reg [31:0] count_cfg;

    reg [31:0] active_feature_ptr;
    reg [31:0] active_weight_ptr;

    reg error_reg;

    wire done;
    wire mac_valid_in, mac_valid_out, accum_clear;
    wire [COUNT_WIDTH-1:0] fetch_index;
    wire signed [ACC_WIDTH-1:0] acc_result;

    wire ctrl_write = wr_hit && (reg_addr == CTRL_OFF);
    wire soft_reset = ctrl_write && wdata[1];
    wire start_req = ctrl_write && wdata[0] && !wdata[1];

    // Reject zero and counts outside the 16-bit supported range.
    // 65535 signed 16-bit products still fit into signed INT32.
    wire count_ok = (count_cfg[31:16] == 0) &&
                    (count_cfg[15:0] != 0);

    wire [32:0] feature_end = {1'b0, feature_ptr} + {1'b0, count_cfg};
                    
    wire [32:0] weight_end = {1'b0, weight_ptr} + {1'b0, count_cfg};
                    
    wire range_ok = (feature_end <= FEATURE_DEPTH) && (weight_end <= WEIGHT_DEPTH);
                    
    wire start_ok = start_req && !busy && !done && count_ok && range_ok;
                        
    wire clear_done = rd_hit && (reg_addr == OUTPUT_OFF) && done;

    // Addresses refer to INT8 elements within their respective banks.
    assign feature_addr = active_feature_ptr + {16'b0, fetch_index};
    assign weight_addr  = active_weight_ptr  + {16'b0, fetch_index};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            feature_ptr        <= 0;
            weight_ptr         <= 0;
            count_cfg          <= NUM_MACS;
            active_feature_ptr <= 0;
            active_weight_ptr  <= 0;
            error_reg          <= 0;
        end else if (soft_reset) begin
            feature_ptr        <= 0;
            weight_ptr         <= 0;
            count_cfg          <= NUM_MACS;
            active_feature_ptr <= 0;
            active_weight_ptr  <= 0;
            error_reg          <= 0;
        end else if (wr_hit) begin
            case (reg_addr)
                CTRL_OFF: begin
                    if (start_req) begin
                        if (start_ok) begin
                            active_feature_ptr <= feature_ptr;
                            active_weight_ptr  <= weight_ptr;
                            error_reg          <= 0;
                        end else begin
                            error_reg <= 1;
                        end
                    end
                end

                FEATURE_OFF: begin
                    if (!busy)
                        feature_ptr <= wdata;
                    else
                        error_reg <= 1;
                end

                WEIGHT_OFF: begin
                    if (!busy)
                        weight_ptr <= wdata;
                    else
                        error_reg <= 1;
                end

                COUNT_OFF: begin
                    if (!busy)
                        count_cfg <= wdata;
                    else
                        error_reg <= 1;
                end

                default: ;
            endcase
        end
    end

    always @(*) begin
        rdata = 32'h0;

        if (rd_hit) begin
            case (reg_addr)
                STATUS_OFF:  rdata = {29'b0, error_reg, done, busy};
                FEATURE_OFF: rdata = feature_ptr;
                WEIGHT_OFF:  rdata = weight_ptr;
                COUNT_OFF:   rdata = count_cfg;
                OUTPUT_OFF:  rdata = done ? acc_result[31:0] : 32'h0;
                default:     rdata = 32'h0;
            endcase
        end
    end

    ctrl_fsm #(
        .COUNT_WIDTH(COUNT_WIDTH)
    ) u_fsm (
        .clk(clk),
        .rst_n(rst_n),
        .soft_reset(soft_reset),
        .start(start_ok),
        .clear_done(clear_done),
        .mac_total(count_cfg[15:0]),
        .mac_valid_out(mac_valid_out),
        .busy(busy),
        .done(done),
        .accum_clear(accum_clear),
        .mem_rd_en(bram_rd_en),
        .fetch_index(fetch_index),
        .mac_valid_in(mac_valid_in)
    );

    // The verified arithmetic datapath is NOT modified.
    wallace_mac #(
        .DATA_WIDTH(DATA_WIDTH),
        .ACC_WIDTH(ACC_WIDTH),
        .APPROX_MODE(APPROX_MODE),
        .APPROX_LSBS(APPROX_LSBS)
    ) u_mac (
        .clk(clk),
        .rst_n(rst_n),
        .valid_in(mac_valid_in),
        .a(bram_a),
        .b(bram_b),
        .accum_clear(accum_clear),
        .acc_out(acc_result),
        .valid_out(mac_valid_out)
    );

endmodule
