// Accelerator integration regression: synchronous feature/weight memories,
// independent pointers, variable dot-product length, and MMIO protocol.
// Existing exhaustive multiplier test uses mac_ref_pkg below.
`timescale 1ns/1ps

package mac_ref_pkg;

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
        logic [31:0] t00, t01, t10, t11, t20, t30;
        int l0, later_l;

        b_ext = {{8{b[7]}}, b};

        for (int i = 0; i < 7; i++)
            pp[i] = a[i] ? (b_ext << i) : 16'd0;

        pp[7] = a[7] ? -(b_ext << 7) : 16'd0;

        l0      = (mode != 0) ? L : 0;
        later_l = (mode == 2) ? L : 0;

        t00 = compress(pp[0], pp[1], pp[2], l0);
        t01 = compress(pp[3], pp[4], pp[5], l0);
        t10 = compress(t00[15:0], t00[31:16],
                       t01[15:0], later_l);
        t11 = compress(t01[31:16], pp[6], pp[7], later_l);
        t20 = compress(t10[15:0], t10[31:16],
                       t11[15:0], later_l);
        t30 = compress(t20[15:0], t20[31:16],
                       t11[31:16], later_l);

        return $signed(t30[15:0] + t30[31:16]);
    endfunction

endpackage


module tb_mac_accel_top(
    output reg finished
);

    import mac_ref_pkg::*;

    parameter DATA_WIDTH = 8;
    parameter ACC_WIDTH = 32;
    parameter NUM_MACS = 16;
    parameter APPROX_MODE = 0;
    parameter APPROX_LSBS = 2;
    parameter NUM_RAND_TESTS = 1000;
    parameter AUTO_FINISH = 1;

    localparam CTRL_OFF    = 32'h4000_0000;
    localparam STATUS_OFF  = 32'h4000_0004;
    localparam FEATURE_OFF = 32'h4000_0008;
    localparam OUTPUT_OFF  = 32'h4000_000C;
    localparam WEIGHT_OFF  = 32'h4000_0010;
    localparam COUNT_OFF   = 32'h4000_0014;
    localparam MEM_DEPTH = 2048;

    reg clk = 0;
    reg rst_n = 0;

    reg [31:0] addr, wdata;
    reg wr_en, rd_en;
    wire [31:0] rdata;

    wire bram_rd_en;
    wire [31:0] feature_addr, weight_addr;
    reg signed [7:0] bram_a = 0, bram_b = 0;

    reg signed [7:0] feature_mem [0:MEM_DEPTH-1];
    reg signed [7:0] weight_mem [0:MEM_DEPTH-1];

    integer seed = 123456;
    integer test_count = 0;
    integer total_operands = 0;

    // Memory request monitor.
    reg monitor_on = 0;
    integer expected_feature_base = 0;
    integer expected_weight_base = 0;
    integer expected_count = 0;
    integer read_count = 0;

    always #5 clk = ~clk;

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
        .bram_rd_en(bram_rd_en),
        .feature_addr(feature_addr),
        .weight_addr(weight_addr),
        .bram_a(bram_a),
        .bram_b(bram_b)
    );

    // One-cycle synchronous BRAM behavior. No combinational read.
    // Nonblocking assignments model data becoming available AFTER
    // the edge at which the address was sampled.
    always @(posedge clk) begin
        if (bram_rd_en === 1'b1) begin
            if (!monitor_on)
                $fatal(1, "Unexpected memory read mode=%0d L=%0d",
                       APPROX_MODE, APPROX_LSBS);

            if (read_count >= expected_count)
                $fatal(1, "Too many memory requests");

            if (feature_addr !== (expected_feature_base + read_count))
                $fatal(1, "Wrong feature address: read=%0d actual=%0d",
                       read_count, feature_addr);

            if (weight_addr !== (expected_weight_base + read_count))
                $fatal(1, "Wrong weight address: read=%0d actual=%0d",
                       read_count, weight_addr);

            if (feature_addr >= MEM_DEPTH || weight_addr >= MEM_DEPTH)
                $fatal(1, "Memory access out of range");

            bram_a <= feature_mem[feature_addr];
            bram_b <= weight_mem[weight_addr];

            read_count = read_count + 1;
        end
    end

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

    task automatic check_status(input [31:0] expected);
        reg [31:0] s;
        reg_read(STATUS_OFF, s);
        if (s !== expected)
            $fatal(1, "STATUS mismatch: actual=%h expected=%h",
                   s, expected);
    endtask

    task automatic poll_done;
        reg [31:0] s;
        integer polls;
        s = 0;
        polls = 0;
        while ((s[1] !== 1'b1) && polls < 1000) begin
            reg_read(STATUS_OFF, s);
            if (s[2] !== 1'b0)
                $fatal(1, "Unexpected accelerator ERROR: status=%h", s);
            polls++;
        end
        if (s[1] !== 1'b1)
            $fatal(1, "Accelerator DONE timeout");
        if (s[0] !== 1'b0)
            $fatal(1, "BUSY and DONE asserted together");
    endtask

    task automatic set_monitor(
        input integer fb,
        input integer wb,
        input integer n
    );
        expected_feature_base = fb;
        expected_weight_base = wb;
        expected_count = n;
        read_count = 0;
        monitor_on = 1;
    endtask

    task automatic run_test(
        input integer fb,
        input integer wb,
        input integer n,
        input integer pattern_id
    );
        integer signed golden;
        integer signed approximate_golden;
        reg [31:0] result;

        if (n < 1 || fb < 0 || wb < 0 ||
            fb+n > MEM_DEPTH || wb+n > MEM_DEPTH)
            $fatal(1, "Invalid testbench memory range");

        // Distinct pointers and signed/corner-value stimuli.
        for (int i = 0; i < n; i++) begin
            case (pattern_id)
                1: begin
                    feature_mem[fb+i] = -128;
                    weight_mem[wb+i]  = -128;
                end
                2: begin
                    feature_mem[fb+i] = (i % 2) ? 127 : -128;
                    weight_mem[wb+i]  = (i % 2) ? -128 : 127;
                end
                3: begin
                    feature_mem[fb+i] = 0;
                    weight_mem[wb+i]  = 127;
                end
                4: begin
                    feature_mem[fb+i] = i - 8;
                    weight_mem[wb+i]  = (i % 2) ? 3 : -2;
                end
                default: begin
                    feature_mem[fb+i] = $random(seed);
                    weight_mem[wb+i]  = $random(seed);
                end
            endcase
        end

        golden = 0;
        approximate_golden = 0;
        for (int i = 0; i < n; i++) begin
            golden += $signed(feature_mem[fb+i]) *
                      $signed(weight_mem[wb+i]);

            approximate_golden += $signed(product_ref(
                feature_mem[fb+i], weight_mem[wb+i],
                APPROX_MODE, APPROX_LSBS
            ));
        end

        reg_write(FEATURE_OFF, fb);
        reg_write(WEIGHT_OFF, wb);
        reg_write(COUNT_OFF, n);

        set_monitor(fb, wb, n);
        reg_write(CTRL_OFF, 32'h1);

        poll_done();

        if (read_count != n)
            $fatal(1, "Request count mismatch: actual=%0d expected=%0d",
                   read_count, n);

        // DONE must remain asserted until OUTPUT is consumed.
        check_status(32'h2);
        reg_read(OUTPUT_OFF, result);

        if ($signed(result) !== approximate_golden)
            $fatal(1, "MAC mismatch mode=%0d L=%0d test=%0d count=%0d actual=%0d expected=%0d",
                   APPROX_MODE, APPROX_LSBS, test_count, n,
                   $signed(result), approximate_golden);

        if (APPROX_MODE == 0 && $signed(result) !== golden)
            $fatal(1, "Exact dot product mismatch");

        check_status(32'h0);

        if (read_count != n)
            $fatal(1, "Unexpected reads after DONE");

        monitor_on = 0;
        test_count++;
        total_operands += n;
    endtask

    task automatic protocol_tests;
        reg [31:0] value;
        integer reads_after_reset;

        // An address outside the 32-byte window must not alias CTRL.
        reg_write(32'h4000_0020, 32'h1);
        check_status(32'h0);

        // Reject zero/oversized counts without issuing memory requests.
        reg_write(COUNT_OFF, 0);
        reg_write(CTRL_OFF, 32'h1);
        check_status(32'h4);
        reg_write(CTRL_OFF, 32'h2);
        check_status(32'h0);

        reg_write(COUNT_OFF, 65536);
        reg_write(CTRL_OFF, 32'h1);
        check_status(32'h4);
        reg_write(CTRL_OFF, 32'h2);
        check_status(32'h0);

        // Abort and flush a running operation with CTRL.RESET.
        for (int i = 0; i < 72; i++) begin
            feature_mem[20+i] = 5;
            weight_mem[400+i] = -7;
        end

        reg_write(FEATURE_OFF, 20);
        reg_write(WEIGHT_OFF, 400);
        reg_write(COUNT_OFF, 72);

        set_monitor(20, 400, 72);
        reg_write(CTRL_OFF, 32'h1);
        check_status(32'h1);

        // Early OUTPUT read must not claim completion.
        reg_read(OUTPUT_OFF, value);
        if (value !== 0)
            $fatal(1, "OUTPUT was exposed before DONE");

        // Reconfiguration and START while BUSY must be rejected.
        reg_write(FEATURE_OFF, 100);
        reg_write(CTRL_OFF, 32'h1);
        check_status(32'h5);

        reg_read(FEATURE_OFF, value);
        if (value !== 20)
            $fatal(1, "Busy transaction pointer was modified");

        reg_write(CTRL_OFF, 32'h2);
        monitor_on = 0;
        reads_after_reset = read_count;

        repeat (10) @(negedge clk);

        check_status(32'h0);

        if (read_count != reads_after_reset)
            $fatal(1, "Memory requests continued after RESET");

        reg_read(COUNT_OFF, value);
        if (value !== NUM_MACS)
            $fatal(1, "Reset count default not restored");

        reg_read(OUTPUT_OFF, value);
        if (value !== 0)
            $fatal(1, "Stale result after RESET");

        $display("MMIO/RESET PROTOCOL: PASS mode=%0d L=%0d",
                 APPROX_MODE, APPROX_LSBS);
    endtask

    initial begin
        finished = 0;
        addr = 0;
        wdata = 0;
        wr_en = 0;
        rd_en = 0;

        if (DATA_WIDTH != 8 || ACC_WIDTH != 32 ||
            NUM_MACS < 1 || NUM_MACS > 65535)
            $fatal(1, "Unsupported test configuration");

        #12;
        rst_n = 1;

        protocol_tests();

        // Directed variable-length operations.
        run_test(0,    32,  1, 1);
        run_test(19,  150,  9, 2);
        run_test(40,  210, 16, 4);
        run_test(50,  330, 72, 0);
        run_test(200, 500, 128, 3);
        run_test(400, 900, 255, 1);

        // No reset between successful transactions.
        for (int t = 0; t < NUM_RAND_TESTS; t++) begin
            case (t % 5)
                0: run_test(128+(t*17)%1024, 512+(t*31)%1024,   1, 0);
                1: run_test(128+(t*17)%1024, 512+(t*31)%1024,   9, 0);
                2: run_test(128+(t*17)%1024, 512+(t*31)%1024,  16, 0);
                3: run_test(128+(t*17)%1024, 512+(t*31)%1024,  72, 0);
                4: run_test(128+(t*17)%1024, 512+(t*31)%1024, 128, 0);
            endcase
        end

        $display("==========================================");
        $display("SYNCHRONOUS BRAM ACCELERATOR VERIFICATION: PASS");
        $display("APPROX_MODE = %0d", APPROX_MODE);
        $display("APPROX_LSBS = %0d", APPROX_LSBS);
        $display("Completed dot products = %0d", test_count);
        $display("Verified operand pairs = %0d", total_operands);
        $display("==========================================");

        finished = 1;
        if (AUTO_FINISH)
            $finish;
    end

endmodule
