`timescale 1ns/1ps

// ============================================================
// full_adder.v
// Single-bit full adder: sum = x^y^cin, cout = majority(x,y,cin)
// Building block for the Wallace tree 3:2 compressors.
// ============================================================
module full_adder (
    input  wire x,
    input  wire y,
    input  wire cin,
    output wire sum,
    output wire cout
);
    assign sum  = x ^ y ^ cin;
    assign cout = (x & y) | (y & cin) | (x & cin);
endmodule
