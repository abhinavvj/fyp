`timescale 1ns/1ps

module operand_bram #(
    parameter ADDR_WIDTH = 11
)(
    input wire clk,

    // Write port
    input wire wr_en,
    input wire [ADDR_WIDTH-1:0] wr_addr,
    input wire signed [7:0] wr_data,

    // Synchronous read port
    input wire rd_en,
    input wire [ADDR_WIDTH-1:0] rd_addr,
    output reg signed [7:0] rd_data
);

    localparam DEPTH = 2**ADDR_WIDTH;

    (* ram_style = "block" *)
    reg signed [7:0] mem [0:DEPTH-1];

    always @(posedge clk) begin
        if (wr_en)
            mem[wr_addr] <= wr_data;
    end

    always @(posedge clk) begin
        if (rd_en)
            rd_data <= mem[rd_addr];
    end

endmodule