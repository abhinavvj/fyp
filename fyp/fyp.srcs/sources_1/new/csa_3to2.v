`timescale 1ns/1ps

// ============================================================
// csa_3to2.v
// Carry-save adder (3:2 compressor), bit-sliced from full_adder.
// Takes three N-bit rows, produces:
//   sum[N-1:0]   - same-weight sum bits
//   carry[N-1:0] - carry bits, EACH ALREADY AT THE WEIGHT OF THE
//                  NEXT BIT POSITION (i.e. carry[i] is the carry
//                  generated at bit i, which belongs to bit i+1).
// The caller must left-shift `carry` by 1 (i.e. treat carry as
// representing value carry << 1) when summing sum+carry to get
// the true arithmetic result. This is the standard CSA convention -
// made explicit here as comments because ad-hoc concatenation of
// {carry,sum} from a plain '+' (as in earlier buggy drafts) is NOT
// equivalent to this and silently produces wrong results.
// ============================================================
module csa_3to2 #(
    parameter WIDTH = 17
)(
    input  wire [WIDTH-1:0] in0,
    input  wire [WIDTH-1:0] in1,
    input  wire [WIDTH-1:0] in2,
    output wire [WIDTH-1:0] sum,
    output wire [WIDTH-1:0] carry
);
    genvar i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : fa_slice
            full_adder u_fa (
                .x    (in0[i]),
                .y    (in1[i]),
                .cin  (in2[i]),
                .sum  (sum[i]),
                .cout (carry[i])
            );
        end
    endgenerate
endmodule
