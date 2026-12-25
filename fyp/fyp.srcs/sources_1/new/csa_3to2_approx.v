`timescale 1ns/1ps

module csa_3to2_approx #(
    parameter WIDTH = 16,
    parameter APPROX_LSBS = 2
)(
    input  wire [WIDTH-1:0] in0,
    input  wire [WIDTH-1:0] in1,
    input  wire [WIDTH-1:0] in2,
    output wire [WIDTH-1:0] sum,
    output wire [WIDTH-1:0] carry
);

    assign sum = in0 ^ in1 ^ in2;
    genvar i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : compressor
            if (i < APPROX_LSBS) begin
                assign carry[i] = in0[i] | in1[i];
            end
            else begin
                assign carry[i] =
                    (in0[i] & in1[i]) |
                    (in1[i] & in2[i]) |
                    (in0[i] & in2[i]);
            end
        end
    endgenerate
endmodule