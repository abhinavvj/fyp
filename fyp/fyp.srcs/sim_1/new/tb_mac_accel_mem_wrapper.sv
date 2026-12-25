`timescale 1ns/1ps

module tb_mac_accel_mem_wrapper;

    import mac_ref_pkg::*;

    localparam AW = 11;
    localparam DEPTH = 2**AW;
    localparam NC = 11;

    localparam CTRL    = 32'h40000000;
    localparam STATUS  = 32'h40000004;
    localparam FEATURE = 32'h40000008;
    localparam OUTPUT  = 32'h4000000C;
    localparam WEIGHT  = 32'h40000010;
    localparam COUNT   = 32'h40000014;

    reg clk = 0;
    reg rst_n = 0;

    reg [31:0] addr = 0, wdata = 0;
    reg wr_en = 0, rd_en = 0;

    reg feature_we = 0, weight_we = 0;
    reg [AW-1:0] feature_wr_addr, weight_wr_addr;
    reg signed [7:0] feature_wr_data, weight_wr_data;

    wire [31:0] rdata [0:NC-1];
    wire [NC-1:0] load_ready;

    reg signed [7:0] feature_model [0:DEPTH-1];
    reg signed [7:0] weight_model [0:DEPTH-1];

    integer seed = 123456;
    integer tests = 0;

    always #5 clk = ~clk;

    genvar g;

    generate
        for (g = 0; g < NC; g++) begin : cfg

            localparam MODE =
                (g == 0) ? 0 : ((g <= 5) ? 1 : 2);

            localparam L =
                (g == 0) ? 2 : ((g-1)%5)+2;

            mac_accel_mem_wrapper #(
                .FEATURE_AW(AW),
                .WEIGHT_AW(AW),
                .APPROX_MODE(MODE),
                .APPROX_LSBS(L)
            ) dut (
                .clk(clk),
                .rst_n(rst_n),
                .addr(addr),
                .wdata(wdata),
                .wr_en(wr_en),
                .rd_en(rd_en),
                .rdata(rdata[g]),
                .feature_we(feature_we),
                .feature_wr_addr(feature_wr_addr),
                .feature_wr_data(feature_wr_data),
                .weight_we(weight_we),
                .weight_wr_addr(weight_wr_addr),
                .weight_wr_data(weight_wr_data),
                .load_ready(load_ready[g])
            );

        end
    endgenerate

    task automatic reg_write(
        input [31:0] a, d
    );
        @(negedge clk);
        addr = a;
        wdata = d;
        wr_en = 1;
        rd_en = 0;

        @(negedge clk);
        wr_en = 0;
    endtask

    task automatic read_status(
        output reg [31:0] s
    );
        @(negedge clk);
        addr = STATUS;
        rd_en = 1;
        #1;

        s = rdata[0];

        for (int c = 1; c < NC; c++)
            if (rdata[c] !== s)
                $fatal(1, "STATUS disagreement");

        @(negedge clk);
        rd_en = 0;
    endtask

    task automatic check_status(
        input [31:0] expected
    );
        reg [31:0] s;

        read_status(s);

        if (s !== expected)
            $fatal(1, "STATUS=%h expected=%h",
                   s, expected);
    endtask

    task automatic poll_done;
        reg [31:0] s;
        integer timeout;

        s = 0;
        timeout = 0;

        while (s !== 32'h2 && timeout < DEPTH+20) begin
            read_status(s);

            if (s[2] !== 1'b0)
                $fatal(1, "Unexpected accelerator error");

            timeout++;
        end

        if (s !== 32'h2)
            $fatal(1, "DONE timeout");
    endtask

    task automatic load_operands(
        input int fb, wb, n,
        input bit directed
    );

        for (int i = 0; i < n; i++) begin
            @(negedge clk);

            if (load_ready !== {NC{1'b1}})
                $fatal(1, "Memory not ready");

            feature_we = 1;
            weight_we = 1;

            feature_wr_addr = fb+i;
            weight_wr_addr = wb+i;

            if (directed) begin
                feature_wr_data = -128;
                weight_wr_data = -128;
            end else begin
                feature_wr_data = $random(seed);
                weight_wr_data = $random(seed);
            end

            feature_model[fb+i] = feature_wr_data;
            weight_model[wb+i] = weight_wr_data;
        end

        @(negedge clk);
        feature_we = 0;
        weight_we = 0;

    endtask

    task automatic run_job(
        input int fb, wb, n,
        input bit test_busy_write
    );

        int signed expected;
        int mode, L;

        reg_write(FEATURE, fb);
        reg_write(WEIGHT, wb);
        reg_write(COUNT, n);
        reg_write(CTRL, 1);

        // Attempt to corrupt unread operands while BUSY.
        if (test_busy_write) begin
            @(negedge clk);

            if (load_ready !== {NC{1'b0}})
                $fatal(1, "Writes enabled while BUSY");

            feature_we = 1;
            weight_we = 1;

            feature_wr_addr = fb+n-1;
            weight_wr_addr = wb+n-1;

            feature_wr_data = 0;
            weight_wr_data = 0;

            @(negedge clk);
            feature_we = 0;
            weight_we = 0;
        end

        poll_done();

        @(negedge clk);
        addr = OUTPUT;
        rd_en = 1;
        #1;

        for (int c = 0; c < NC; c++) begin

            mode = (c == 0) ? 0 : ((c <= 5) ? 1 : 2);
            L = (c == 0) ? 2 : ((c-1)%5)+2;

            expected = 0;

            for (int i = 0; i < n; i++) begin

                if (mode == 0)
                    expected +=
                        int'(feature_model[fb+i]) *
                        int'(weight_model[wb+i]);
                else
                    expected += $signed(product_ref(
                        feature_model[fb+i],
                        weight_model[wb+i],
                        mode, L
                    ));

            end

            if ($signed(rdata[c]) !== expected)
                $fatal(1,
                    "FAIL mode=%0d L=%0d count=%0d RTL=%0d expected=%0d",
                    mode, L, n, $signed(rdata[c]), expected);
        end

        @(negedge clk);
        rd_en = 0;

        check_status(0);

        tests++;

    endtask

    task automatic invalid_job(
        input [31:0] fb, wb, n
    );
        reg_write(FEATURE, fb);
        reg_write(WEIGHT, wb);
        reg_write(COUNT, n);
        reg_write(CTRL, 1);

        check_status(4);

        repeat (5) @(negedge clk);
        check_status(4);

        reg_write(CTRL, 2);
        check_status(0);
    endtask

    initial begin
        #12;
        rst_n = 1;

        // Single operand at final physical address.
        load_operands(DEPTH-1, 11, 1, 1);
        run_job(DEPTH-1, 11, 1, 0);

        // Independent pointers near memory boundary.
        load_operands(DEPTH-7, 20, 7, 0);
        run_job(DEPTH-7, 20, 7, 0);

        // Full capacity and BUSY write protection.
        load_operands(0, 0, DEPTH, 1);
        run_job(0, 0, DEPTH, 1);

        // Reuse stored operands without rewriting.
        run_job(0, 0, DEPTH, 0);

        // Reset must not erase BRAM contents.
        reg_write(CTRL, 2);
        run_job(0, 0, DEPTH, 0);

        // Randomized memory rewrites.
        for (int t = 0; t < 20; t++) begin
            load_operands(t*3, t*5, t+1, 0);
            run_job(t*3, t*5, t+1, 0);
        end

        // Invalid ranges and overflow.
        invalid_job(DEPTH-1, 0, 2);
        invalid_job(0, DEPTH-1, 2);
        invalid_job(32'hFFFFFFFF, 0, 2);
        invalid_job(0, 0, DEPTH+1);
        invalid_job(0, 0, 0);

        $display("====================================");
        $display("PHYSICAL BRAM RTL VERIFICATION: PASS");
        $display("Configurations: %0d", NC);
        $display("Dot products verified: %0d", tests*NC);
        $display("====================================");

        $finish;
    end

endmodule