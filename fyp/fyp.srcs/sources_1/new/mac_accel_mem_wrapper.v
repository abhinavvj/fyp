`timescale 1ns/1ps

module mac_accel_mem_wrapper #(
    parameter FEATURE_AW = 11,
    parameter WEIGHT_AW  = 11,
    parameter NUM_MACS = 16,
    parameter APPROX_MODE = 0,
    parameter APPROX_LSBS = 2
)(
    input wire clk,
    input wire rst_n,

    // MMIO interface
    input wire [31:0] addr,
    input wire [31:0] wdata,
    input wire wr_en,
    input wire rd_en,
    output wire [31:0] rdata,

    // Feature loading interface
    input wire feature_we,
    input wire [FEATURE_AW-1:0] feature_wr_addr,
    input wire signed [7:0] feature_wr_data,

    // Weight loading interface
    input wire weight_we,
    input wire [WEIGHT_AW-1:0] weight_wr_addr,
    input wire signed [7:0] weight_wr_data,

    output wire load_ready
);

    wire busy;
    wire bram_rd_en;

    wire [31:0] feature_addr;
    wire [31:0] weight_addr;

    wire signed [7:0] bram_a;
    wire signed [7:0] bram_b;

    // Prevent memory writes during computation.
    assign load_ready = rst_n && !busy;

    operand_bram #(
        .ADDR_WIDTH(FEATURE_AW)
    ) u_feature_bram (
        .clk(clk),
        .wr_en(feature_we && load_ready),
        .wr_addr(feature_wr_addr),
        .wr_data(feature_wr_data),
        .rd_en(bram_rd_en),
        .rd_addr(feature_addr[FEATURE_AW-1:0]),
        .rd_data(bram_a)
    );

    operand_bram #(
        .ADDR_WIDTH(WEIGHT_AW)
    ) u_weight_bram (
        .clk(clk),
        .wr_en(weight_we && load_ready),
        .wr_addr(weight_wr_addr),
        .wr_data(weight_wr_data),
        .rd_en(bram_rd_en),
        .rd_addr(weight_addr[WEIGHT_AW-1:0]),
        .rd_data(bram_b)
    );

    mac_accel_top #(
        .NUM_MACS(NUM_MACS),
        .APPROX_MODE(APPROX_MODE),
        .APPROX_LSBS(APPROX_LSBS),
        .FEATURE_DEPTH(33'd1 << FEATURE_AW),
        .WEIGHT_DEPTH(33'd1 << WEIGHT_AW)
    ) u_accel (
        .clk(clk),
        .rst_n(rst_n),
        .addr(addr),
        .wdata(wdata),
        .wr_en(wr_en),
        .rd_en(rd_en),
        .rdata(rdata),
        .busy(busy),
        .bram_rd_en(bram_rd_en),
        .feature_addr(feature_addr),
        .weight_addr(weight_addr),
        .bram_a(bram_a),
        .bram_b(bram_b)
    );

endmodule