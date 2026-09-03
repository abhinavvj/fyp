// ---- Approximate 3:2 compressor (low-power variant) ----
// Sum kept exact; Cout approximated as (A OR B), dropping Cin from the
// majority function. Verified error profile: 2/8 input cases in error
// (010, 100), each +2 magnitude, ER=25%, MED=0.5, MSE=1.0 (per-bit-slice).
module csa_3to2_approx #(parameter WIDTH = 8) (
    input  wire [WIDTH-1:0] in0,
    input  wire [WIDTH-1:0] in1,
    input  wire [WIDTH-1:0] in2,
    output wire [WIDTH-1:0] sum,
    output wire [WIDTH-1:0] carry
);
    assign sum   = in0 ^ in1 ^ in2;   // exact
    assign carry = in0 | in1;         // approximated: in2 (Cin) dropped
endmodule