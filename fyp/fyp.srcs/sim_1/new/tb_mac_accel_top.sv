// ============================================================
// tb_mac_accel_top.sv
// Full-system testbench for mac_accel_top: behavioral BRAM model +
// register-interface driver (mimics RISC-V core) + golden-reference
// check over NUM_MACS accumulated MAC operations.
// ============================================================
`timescale 1ns/1ps

module tb_mac_accel_top;

    parameter DATA_WIDTH = 8;
    parameter ACC_WIDTH  = 32;
    parameter NUM_MACS   = 16;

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

    integer errors = 0;
    integer test_num = 0;

    // ---- behavioral BRAM model ----
    // Two parallel INT8 memories (features, weights), addressed by
    // bram_addr = input_ptr + fetch_addr. Populated per test case
    // before each run; combinational read, matching mac_accel_top's
    // assumption of same-cycle bram_a/bram_b validity for a given
    // bram_addr.
    reg signed [DATA_WIDTH-1:0] feature_mem [0:255];
    reg signed [DATA_WIDTH-1:0] weight_mem  [0:255];

    always @(*) begin
        bram_a = feature_mem[bram_addr[7:0]];
        bram_b = weight_mem[bram_addr[7:0]];
    end

    mac_accel_top #(
        .DATA_WIDTH(DATA_WIDTH),
        .ACC_WIDTH(ACC_WIDTH),
        .NUM_MACS(NUM_MACS)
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
    task run_inference(input [31:0] base_ptr, input signed [ACC_WIDTH-1:0] golden);
        reg [31:0] result;
        begin
            test_num = test_num + 1;

            reg_write(INPTR_OFF, base_ptr);
            reg_write(CTRL_OFF, 32'h1);      // CTRL.START = 1

            poll_done;
            reg_read(OUT_OFF, result);

            if ($signed(result) !== golden) begin
                $display("MISMATCH test %0d: base_ptr=%0d dut_out=%0d golden=%0d",
                          test_num, base_ptr, $signed(result), golden);
                errors = errors + 1;
            end else begin
                $display("PASS test %0d: base_ptr=%0d result=%0d", test_num, base_ptr, $signed(result));
            end
        end
    endtask

    // ---- test sequence ----
    integer i;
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
        run_inference(32'd0, golden_acc);

        // ---- Test 2: randomized vectors at base_ptr = 32 ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[32+i] = $random;
            weight_mem[32+i]  = $random;
            golden_acc = golden_acc + (feature_mem[32+i] * weight_mem[32+i]);
        end
        run_inference(32'd32, golden_acc);

        // ---- Test 3: back-to-back inference, no reset in between,
        //              base_ptr = 64, checks FSM/fetch_addr reset on
        //              new START rather than only on rst_n ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[64+i] = 8'sd127;    // max positive, stress accumulation
            weight_mem[64+i]  = 8'sd127;
            golden_acc = golden_acc + (feature_mem[64+i] * weight_mem[64+i]);
        end
        run_inference(32'd64, golden_acc);

        // ---- Test 4: all-zero operands (degenerate case) ----
        golden_acc = 0;
        for (i = 0; i < NUM_MACS; i = i + 1) begin
            feature_mem[96+i] = 8'sd0;
            weight_mem[96+i]  = 8'sd0;
        end
        run_inference(32'd96, golden_acc);

        if (errors == 0)
            $display("FULL-SYSTEM TB: PASS, all %0d tests matched golden reference", test_num);
        else
            $display("FULL-SYSTEM TB: FAIL, %0d/%0d tests mismatched", errors, test_num);

        $finish;
    end

endmodule