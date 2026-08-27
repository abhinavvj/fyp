`timescale 1ns/1ps

// ============================================================
// wallace_mac.v
// 8x8 signed multiply via Wallace tree reduction (built from verified
// csa_3to2 full-adder primitives) + accumulator.
// EXACT MODE - golden reference for Phase 1 approximation study
//
// Signed handling: two's complement a = -a[7]*2^7 + sum(a[i]*2^i, i=0..6).
// Row 7 (sign-bit-weighted row) is negated, not added as-is.
//
// Reduction: standard CSA (carry-save adder) tree using bit-sliced full
// adders (csa_3to2.v), verified standalone against 500 random cases
// before use here. Two's-complement addition is bitwise-identical to
// unsigned addition (ignoring final interpretation), so the CSA tree
// operates on the bit patterns directly; only the final addition needs
// to be a true arithmetic add to get the correct signed result.
// ============================================================
module wallace_mac #(
    parameter DATA_WIDTH = 8,
    parameter ACC_WIDTH  = 32
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire                          valid_in,
    input  wire signed [DATA_WIDTH-1:0]  a,          // INT8 activation
    input  wire signed [DATA_WIDTH-1:0]  b,          // INT8 weight
    input  wire                          accum_clear,
    output reg  signed [ACC_WIDTH-1:0]   acc_out,
    output reg                           valid_out
);

    localparam PP_WIDTH = 2*DATA_WIDTH; // 16 bits: enough for signed 8x8 product

    // ---- Stage 1: partial product generation ----
    // Flattened packed vector, indexed via +: part-select, in place of an
    // unpacked wire array driven by per-element assign (Vivado elaboration
    // rejects the latter; iverilog silently accepts it).
    wire [DATA_WIDTH*PP_WIDTH-1:0] pp_flat;
    genvar gi;
    generate
        for (gi = 0; gi < DATA_WIDTH-1; gi = gi + 1) begin : pp_gen
            assign pp_flat[gi*PP_WIDTH +: PP_WIDTH] =
                a[gi] ? ({{DATA_WIDTH{b[DATA_WIDTH-1]}}, b} << gi)
                      : {PP_WIDTH{1'b0}};
        end
    endgenerate
    // MSB row: two's complement negation of the sign-extended, shifted row
    assign pp_flat[(DATA_WIDTH-1)*PP_WIDTH +: PP_WIDTH] =
        a[DATA_WIDTH-1]
            ? (~({{DATA_WIDTH{b[DATA_WIDTH-1]}}, b} << (DATA_WIDTH-1)) + 1'b1)
            : {PP_WIDTH{1'b0}};

    // Named views into pp_flat, one per row, so the tree below is unchanged
    wire [PP_WIDTH-1:0] pp0 = pp_flat[0*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp1 = pp_flat[1*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp2 = pp_flat[2*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp3 = pp_flat[3*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp4 = pp_flat[4*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp5 = pp_flat[5*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp6 = pp_flat[6*PP_WIDTH +: PP_WIDTH];
    wire [PP_WIDTH-1:0] pp7 = pp_flat[7*PP_WIDTH +: PP_WIDTH];

    // ---- Stage 2: Wallace tree reduction via verified csa_3to2 ----
    wire [PP_WIDTH-1:0] s0_0, c0_0, s0_1, c0_1;
    csa_3to2 #(.WIDTH(PP_WIDTH)) u_csa0_0 (.in0(pp0), .in1(pp1), .in2(pp2), .sum(s0_0), .carry(c0_0));
    csa_3to2 #(.WIDTH(PP_WIDTH)) u_csa0_1 (.in0(pp3), .in1(pp4), .in2(pp5), .sum(s0_1), .carry(c0_1));

    wire [PP_WIDTH:0] s0_0_x  = {1'b0, s0_0};
    wire [PP_WIDTH:0] c0_0_x  = {c0_0, 1'b0};
    wire [PP_WIDTH:0] s0_1_x  = {1'b0, s0_1};
    wire [PP_WIDTH:0] c0_1_x  = {c0_1, 1'b0};
    wire [PP_WIDTH:0] p6_x    = {pp6[PP_WIDTH-1], pp6};
    wire [PP_WIDTH:0] p7_x    = {pp7[PP_WIDTH-1], pp7};

    wire [PP_WIDTH:0] s1_0, c1_0, s1_1, c1_1;
    csa_3to2 #(.WIDTH(PP_WIDTH+1)) u_csa1_0 (.in0(s0_0_x), .in1(c0_0_x), .in2(s0_1_x), .sum(s1_0), .carry(c1_0));
    csa_3to2 #(.WIDTH(PP_WIDTH+1)) u_csa1_1 (.in0(c0_1_x), .in1(p6_x),  .in2(p7_x),   .sum(s1_1), .carry(c1_1));

    wire [PP_WIDTH+1:0] s1_0_x = {1'b0, s1_0};
    wire [PP_WIDTH+1:0] c1_0_x = {c1_0, 1'b0};
    wire [PP_WIDTH+1:0] s1_1_x = {1'b0, s1_1};
    wire [PP_WIDTH+1:0] c1_1_x = {c1_1, 1'b0};

    wire [PP_WIDTH+1:0] s2_0, c2_0;
    csa_3to2 #(.WIDTH(PP_WIDTH+2)) u_csa2_0 (.in0(s1_0_x), .in1(c1_0_x), .in2(s1_1_x), .sum(s2_0), .carry(c2_0));
    wire [PP_WIDTH+1:0] pass2 = c1_1_x;

    wire [PP_WIDTH+2:0] s2_0_x  = {1'b0, s2_0};
    wire [PP_WIDTH+2:0] c2_0_x  = {c2_0, 1'b0};
    wire [PP_WIDTH+2:0] pass2_x = {1'b0, pass2};

    wire [PP_WIDTH+2:0] s3_0, c3_0;
    csa_3to2 #(.WIDTH(PP_WIDTH+3)) u_csa3_0 (.in0(s2_0_x), .in1(c2_0_x), .in2(pass2_x), .sum(s3_0), .carry(c3_0));

    // ---- Stage 3: final addition (2 rows -> product), true arithmetic add ----
    wire [PP_WIDTH+3:0] final_sum   = {1'b0, s3_0};
    wire [PP_WIDTH+3:0] final_carry = {c3_0, 1'b0};
    wire [PP_WIDTH+3:0] product_wide = final_sum + final_carry;

    wire signed [PP_WIDTH-1:0] product = product_wide[PP_WIDTH-1:0];

    // ---- Stage 4: accumulate ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            acc_out   <= {ACC_WIDTH{1'b0}};
            valid_out <= 1'b0;
        end else if (accum_clear) begin
            acc_out   <= {ACC_WIDTH{1'b0}};
            valid_out <= 1'b0;
        end else if (valid_in) begin
            acc_out   <= acc_out + $signed({{(ACC_WIDTH-PP_WIDTH){product[PP_WIDTH-1]}}, product});
            valid_out <= 1'b1;
        end else begin
            valid_out <= 1'b0;
        end
    end

endmodule
