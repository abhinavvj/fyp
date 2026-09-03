// ============================================================
// tb_mac_accel_top.sv
// Full-system testbench for mac_accel_top: behavioral BRAM model +
// register-interface driver (mimics RISC-V core) + golden-reference
// check over NUM_MACS accumulated MAC operations.
//
// APPROX_MODE = 0 (exact): mismatches are functional bugs -> counted
//   as errors, PASS/FAIL asserted.
// APPROX_MODE = 1/2 (Config A/B): mismatches are expected approximation
//   error, not bugs -> NOT counted as errors; instead accumulated into
//   MAE/MRED/max-error statistics for the report.
// ============================================================
`timescale 1ns/1ps

module tb_mac_accel_top;

    parameter DATA_WIDTH  = 8;
    parameter ACC_WIDTH   = 32;
    parameter NUM_MACS    = 16;
    parameter APPROX_MODE = 0;
    parameter NUM_RAND_TESTS = 20;   // Test 5: error-characterization sweep
    parameter APPROX_LSBS = 4;

    // register offsets, per frozen contract
    localparam CTRL_OFF   = 32'h4000_0000;
    localparam STATUS_OFF = 32'h4000_0004;
    localparam INPTR_OFF  = 32'h4000_0008;
    localparam OUT_OFF    = 32'h4000_000C;

    reg clk, rst_n;
    reg [31:0] addr, wdata;
    reg wr_en, rd_en;
    wire [31:0] rdata;

    wire [31:0] bram_addr;
    reg signed [DATA_WIDTH-1:0] bram_a, bram_b;

    integer errors   = 0;   // functional bugs only (mismatches in EXACT mode)
    integer test_num = 0;

    // ---- error-characterization accumulators (used for APPROX_MODE != 0) ----
    real total_abs_err   = 0.0;
    real total_sq_err    = 0.0;
    real total_rel_err   = 0.0;
    integer rel_err_count = 0;   // excludes golden==0 cases from MRED denom
    integer max_abs_err   = 0;

    // ---- behavioral BRAM model ----
    // Two parallel INT8 memories (features, weights), addressed by
    // bram_addr = input_ptr + fetch_addr. Populated per test case
    // before each run; combinational read, matching mac_accel_top's
    // assumption of same-cycle bram_a/bram_b validity for a given
    // bram_addr.
    reg signed [DATA_WIDTH-1:0] feature_mem [0:511];
    reg signed [DATA_WIDTH-1:0] weight_mem  [0:511];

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
        .clk(clk), .rst_n(rst_n),
        .addr(addr), .wdata(wdata), .wr_en(wr_en), .rd_en(rd_en), .rdata(rdata),
        .bram_addr(bram_addr), .bram_a(bram_a), .bram_b(bram_b)
    );

    always #5 clk = ~clk;

    // ---- register-interface helper tasks (mimic RISC-V core) ----
    task reg_write(input [31:0] a, input [31:0] d);
        begin
            @(negedge clk);
            addr = a; wdata = d; wr_en = 1'b1; rd_en = 1'b0;
            @(negedge clk);
            wr_en = 1'b0;
        end
    endtask

    task reg_read(input [31:0] a, output [31:0] d);
        begin
            @(negedge clk);
            addr = a; rd_en = 1'b1; wr_en = 1'b0;
            #1;                 // allow combinational rdata to settle
            d = rdata;
            @(negedge clk);
            rd_en = 1'b0;
        end
    endtask

    task poll_done;
        reg [31:0] status;
        integer timeout;
        begin
            status = 0;
            timeout = 0;
            while (!status[1] && timeout < 1000) begin  // STATUS.DONE = bit1
                reg_read(STATUS_OFF, status);
                timeout = timeout + 1;
            end
            if (timeout >= 1000) begin
                $display("TIMEOUT: STATUS.DONE never asserted (test %0d)", test_num);
                errors = errors + 1;
            end
        end
    endtask

    // ---- one full inference run ----
    // verbose: print PASS/MISMATCH per test (suppress for the large
    // NUM_RAND_TESTS sweep to keep the transcript readable; stats are
    // still accumulated either way)
    task run_inference(input [31:0] base_ptr, input signed [ACC_WIDTH-1:0] golden,
                        input verbose);
        reg [31:0] result;
        integer diff;
        real rel;
        begin
            test_num = test_num + 1;

            reg_write(INPTR_OFF, base_ptr);
            reg_write(CTRL_OFF, 32'h1);      // CTRL.START = 1

            poll_done;
            reg_read(OUT_OFF, result);

            diff = $signed(result) - golden;

            // ---- functional check: only meaningful in exact mode ----
            if (APPROX_MODE == 0) begin
                if ($signed(result) !== golden) begin
                    if (verbose)
                        $display("MISMATCH test %0d: base_ptr=%0d dut_out=%0d golden=%0d",
                                  test_num, base_ptr, $signed(result), golden);
                    errors = errors + 1;
                end else if (verbose) begin
                    $display("PASS test %0d: base_ptr=%0d result=%0d", test_num, base_ptr, $signed(result));
                end
            end else if (verbose) begin
                $display("test %0d: base_ptr=%0d dut_out=%0d golden=%0d diff=%0d",
                          test_num, base_ptr, $signed(result), golden, diff);
            end

            // ---- error-statistics accumulation (all modes; trivially 0 for exact) ----
            total_abs_err = total_abs_err + (diff < 0 ? -diff : diff);
            total_sq_err  = total_sq_err + (diff * diff);
            if ((diff < 0 ? -diff : diff) > max_abs_err)
                max_abs_err = (diff < 0 ? -diff : diff);
            if ((golden < 0 ? -golden : golden) > 100) begin
                rel = (diff < 0 ? -diff : diff) / $itor(golden < 0 ? -golden : golden);
                total_rel_err = total_rel_err + rel;
                rel_err_count = rel_err_count + 1;
            end
        end
    endtask

    // ---- test sequence ----
    integer i, t;
    reg signed [ACC_WIDTH-1:0] golden_acc;

    initial begin
        clk = 0; rst_n = 0; addr = 0; wdata = 0; wr_en = 0; rd_en = 0;
        #12 rst_n = 1;

        // ---- Test 1: fixed known vectors at base_ptr = 0 ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[i] = i - 8;         // -8..7
            weight_mem[i]  = (i % 2) ? 8'sd3 : -8'sd2;
            golden_acc = golden_acc + (feature_mem[i] * weight_mem[i]);
        end
        run_inference(32'd0, golden_acc, 1);

        // ---- Test 2: randomized vectors at base_ptr = 32 ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[32+i] = $random;
            weight_mem[32+i]  = $random;
            golden_acc = golden_acc + (feature_mem[32+i] * weight_mem[32+i]);
        end
        run_inference(32'd32, golden_acc, 1);

        // ---- Test 3: back-to-back inference, no reset in between,
        //              base_ptr = 64, checks FSM/fetch_addr reset on
        //              new START rather than only on rst_n ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[64+i] = 8'sd127;    // max positive, stress accumulation
            weight_mem[64+i]  = 8'sd127;
            golden_acc = golden_acc + (feature_mem[64+i] * weight_mem[64+i]);
        end
        run_inference(32'd64, golden_acc, 1);

        // ---- Test 4: all-zero operands (degenerate case) ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[96+i] = 8'sd0;
            weight_mem[96+i]  = 8'sd0;
        end
        run_inference(32'd96, golden_acc, 1);

        // ---- Test 5: randomized sweep for error characterization ----
        // Not a pass/fail check (irrelevant for exact mode; expected to
        // deviate for approx modes). Purely feeds MAE/MRED/max-error
        // stats below. Uses a rolling base_ptr into feature_mem/weight_mem
        // (128 + t*NUM_MACS), bounded by the 512-entry BRAM model.
        for (t = 0; t < NUM_RAND_TESTS; t = t + 1) begin
            golden_acc = 0;
            for (i = 0; i < NUM_MACS; i = i + 1) begin
                feature_mem[128 + t*NUM_MACS + i] = $random;
                weight_mem [128 + t*NUM_MACS + i] = $random;
                golden_acc = golden_acc +
                    (feature_mem[128 + t*NUM_MACS + i] * weight_mem[128 + t*NUM_MACS + i]);
            end
            run_inference(128 + t*NUM_MACS, golden_acc, 0);
        end

        // ---- summary ----
        if (APPROX_MODE == 0) begin
            if (errors == 0)
                $display("FULL-SYSTEM TB (EXACT): PASS, all %0d tests matched golden reference", test_num);
            else
                $display("FULL-SYSTEM TB (EXACT): FAIL, %0d/%0d tests mismatched", errors, test_num);
        end else begin
            $display("FULL-SYSTEM TB (APPROX_MODE=%0d): %0d tests run, %0d functional errors (STATUS.DONE timeouts only)",
                       APPROX_MODE, test_num, errors);
        end

        $display("---- Error statistics (over %0d inferences) ----", test_num);
        $display("MAE            = %f", total_abs_err / test_num);
        $display("MSE            = %f", total_sq_err  / test_num);
        $display("Max |error|    = %0d", max_abs_err);
        if (rel_err_count > 0)
            $display("MRED           = %f  (over %0d non-zero-golden cases)", total_rel_err / rel_err_count, rel_err_count);
        else
            $display("MRED           = N/A (no non-zero-golden cases)");
        $display("MRED           = %f  (over %0d cases with |golden|>100)", total_rel_err / rel_err_count, rel_err_count);

        $finish;
    end

endmodule