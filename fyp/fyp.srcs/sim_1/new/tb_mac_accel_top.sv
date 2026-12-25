// ============================================================
// tb_mac_accel_top.sv
// Accelerator-level testbench with behavioral BRAM,
// register-interface driver and bit-accurate reference model.
//
// APPROX_MODE = 0: exact arithmetic.
// APPROX_MODE = 1: approximation in first reduction stage.
// APPROX_MODE = 2: approximation across all reduction stages.
//
// AUTO_FINISH = 1: standalone simulation.
// AUTO_FINISH = 0: concurrent configuration testing.
// ============================================================

`timescale 1ns/1ps

package mac_ref_pkg;

    // Carry is shifted here before returning.
    function automatic logic [31:0] compress(
        input logic [15:0] x, y, z,
        input int L
    );

        logic [15:0] s, c, mask, shifted_carry;

        s = x ^ y ^ z;
        c = (x & y) | (y & z) | (x & z);

        mask = (16'h0001 << L) - 1;

        c = (c & ~mask) | ((x | y) & mask);

        shifted_carry = c << 1;

        return {shifted_carry, s};

    endfunction


    function automatic logic signed [15:0] product_ref(
        input logic signed [7:0] a, b,
        input int mode,
        input int L
    );

        logic signed [15:0] b_ext;
        logic [15:0] pp [0:7];

        logic [31:0] t00, t01;
        logic [31:0] t10, t11;
        logic [31:0] t20, t30;

        int l0, later_l;

        b_ext = {{8{b[7]}}, b};

        for (int i = 0; i < 7; i++)
            pp[i] = a[i] ? (b_ext << i) : 16'd0;

        pp[7] = a[7] ? -(b_ext << 7) : 16'd0;

        l0      = (mode != 0) ? L : 0;
        later_l = (mode == 2) ? L : 0;

        t00 = compress(pp[0], pp[1], pp[2], l0);
        t01 = compress(pp[3], pp[4], pp[5], l0);

        t10 = compress(
            t00[15:0], t00[31:16],
            t01[15:0], later_l
        );

        t11 = compress(
            t01[31:16], pp[6], pp[7], later_l
        );

        t20 = compress(
            t10[15:0], t10[31:16],
            t11[15:0], later_l
        );

        t30 = compress(
            t20[15:0], t20[31:16],
            t11[31:16], later_l
        );

        return $signed(t30[15:0] + t30[31:16]);

    endfunction

endpackage


module tb_mac_accel_top(
    output reg finished
);

    import mac_ref_pkg::*;

    parameter DATA_WIDTH     = 8;
    parameter ACC_WIDTH      = 32;
    parameter NUM_MACS       = 16;
    parameter APPROX_MODE    = 0;
    parameter APPROX_LSBS    = 2;
    parameter NUM_RAND_TESTS = 1000;
    parameter AUTO_FINISH    = 1;

    localparam CTRL_OFF   = 32'h4000_0000;
    localparam STATUS_OFF = 32'h4000_0004;
    localparam INPTR_OFF  = 32'h4000_0008;
    localparam OUT_OFF    = 32'h4000_000C;

    reg clk = 0;
    reg rst_n = 0;

    reg [31:0] addr, wdata;
    reg wr_en, rd_en;
    wire [31:0] rdata;

    wire [31:0] bram_addr;
    reg signed [7:0] bram_a, bram_b;

    reg signed [7:0] feature_mem [0:511];
    reg signed [7:0] weight_mem  [0:511];

    integer seed = 123456;
    integer test_count = 0;
    integer error_count = 0;
    integer rel_count = 0;

    real sum_signed = 0.0;
    real sum_abs    = 0.0;
    real sum_sq     = 0.0;
    real sum_rel    = 0.0;
    real max_error  = 0.0;

    always #5 clk = ~clk;

    // Behavioral memory model for current accelerator.
    always @(*) begin
        bram_a = feature_mem[bram_addr[8:0]];
        bram_b = weight_mem[bram_addr[8:0]];
    end


    mac_accel_top #(
        .DATA_WIDTH(DATA_WIDTH),
        .ACC_WIDTH(ACC_WIDTH),
        .NUM_MACS(NUM_MACS),
        .APPROX_MODE(APPROX_MODE),
        .APPROX_LSBS(APPROX_LSBS)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .addr(addr),
        .wdata(wdata),
        .wr_en(wr_en),
        .rd_en(rd_en),
        .rdata(rdata),
        .bram_addr(bram_addr),
        .bram_a(bram_a),
        .bram_b(bram_b)
    );


    task automatic reg_write(
        input [31:0] a,
        input [31:0] d
    );

        @(negedge clk);
        addr = a;
        wdata = d;
        wr_en = 1;
        rd_en = 0;

        @(negedge clk);
        wr_en = 0;

    endtask


    task automatic reg_read(
        input [31:0] a,
        output [31:0] d
    );

        @(negedge clk);
        addr = a;
        rd_en = 1;
        wr_en = 0;

        #1;
        d = rdata;

        @(negedge clk);
        rd_en = 0;

    endtask


    task automatic poll_done;

        reg [31:0] status;
        integer timeout;

        status = 0;
        timeout = 0;

        while ((status[1] !== 1'b1) &&
               timeout < 1000) begin

            reg_read(STATUS_OFF, status);
            timeout++;
        end

        if (status[1] !== 1'b1)
            $fatal(1, "Accelerator DONE timeout");

    endtask


    task automatic run_test(
        input integer base_ptr
    );

        integer signed golden;
        integer signed approximate_golden;
        reg [31:0] result;

        longint signed diff;
        real err, abs_err;

        golden = 0;
        approximate_golden = 0;

        for (int i = 0; i < NUM_MACS; i++) begin

            golden +=
                $signed(feature_mem[base_ptr+i]) *
                $signed(weight_mem[base_ptr+i]);

            approximate_golden += $signed(
                product_ref(
                    feature_mem[base_ptr+i],
                    weight_mem[base_ptr+i],
                    APPROX_MODE,
                    APPROX_LSBS
                )
            );

        end

        reg_write(INPTR_OFF, base_ptr);
        reg_write(CTRL_OFF, 32'h1);

        poll_done();
        reg_read(OUT_OFF, result);

        // Compare against expected arithmetic for the mode.
        if ($signed(result) !== approximate_golden) begin

            $fatal(1,
                "RTL mismatch: test=%0d RTL=%0d expected=%0d",
                test_count,
                $signed(result),
                approximate_golden
            );

        end

        if (APPROX_MODE == 0 &&
            $signed(result) !== golden)
            $fatal(1, "Exact-mode arithmetic mismatch");

        // Characterize deviation from exact arithmetic.
        diff = longint'($signed(result)) -
               longint'(golden);

        err = diff;
        abs_err = (err < 0.0) ? -err : err;

        sum_signed += err;
        sum_abs += abs_err;
        sum_sq += err * err;

        if (diff != 0)
            error_count++;

        if (abs_err > max_error)
            max_error = abs_err;

        // Standard MRED: exclude only zero references.
        if (golden != 0) begin

            sum_rel += abs_err /
                ((golden < 0) ?
                -1.0 * golden : 1.0 * golden);

            rel_count++;

        end

        test_count++;

    endtask


    initial begin

        // Completion signal for concurrent verification.
        finished = 0;

        addr = 0;
        wdata = 0;
        wr_en = 0;
        rd_en = 0;

        #12;
        rst_n = 1;

        // Test 1: signed directed operands.
        for (int i = 0; i < NUM_MACS; i++) begin
            feature_mem[i] = i - 8;
            weight_mem[i] = (i % 2) ? 3 : -2;
        end
        run_test(0);

        // Test 2: randomized operands.
        for (int i = 0; i < NUM_MACS; i++) begin
            feature_mem[32+i] = $random(seed);
            weight_mem[32+i] = $random(seed);
        end
        run_test(32);

        // Test 3: maximum positive operands.
        for (int i = 0; i < NUM_MACS; i++) begin
            feature_mem[64+i] = 127;
            weight_mem[64+i] = 127;
        end
        run_test(64);

        // Test 4: zero operands.
        for (int i = 0; i < NUM_MACS; i++) begin
            feature_mem[96+i] = 0;
            weight_mem[96+i] = 0;
        end
        run_test(96);

        // Larger randomized characterization.
        // Reuse memory rather than exceeding its capacity.
        for (int t = 0; t < NUM_RAND_TESTS; t++) begin

            for (int i = 0; i < NUM_MACS; i++) begin
                feature_mem[128+i] = $random(seed);
                weight_mem[128+i] = $random(seed);
            end

            run_test(128);

        end

        $display("==================================");
        $display("RTL FUNCTIONAL VERIFICATION: PASS");
        $display("APPROX_MODE = %0d", APPROX_MODE);
        $display("APPROX_LSBS = %0d", APPROX_LSBS);
        $display("Tests       = %0d", test_count);

        $display("ME          = %f",
                 sum_signed / test_count);

        $display("MAE         = %f",
                 sum_abs / test_count);

        $display("MSE         = %f",
                 sum_sq / test_count);

        $display("NMED        = %f",
                 sum_abs /
                 (test_count * NUM_MACS * 16384.0));

        $display("Max error   = %f", max_error);

        $display("Error rate  = %f%%",
                 100.0 * error_count / test_count);

        if (rel_count != 0)
            $display("MRED        = %f (%0d nonzero references)",
                     sum_rel / rel_count, rel_count);
        else
            $display("MRED        = N/A");

        $display("==================================");

        // Notify the parent testbench.
        finished = 1;

        // Terminate only when running independently.
        if (AUTO_FINISH)
            $finish;

    end

endmodule