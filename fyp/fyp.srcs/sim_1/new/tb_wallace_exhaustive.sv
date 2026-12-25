//It verifies all 65,536 signed INT8 operand combinations simultaneously
//across exact mode and Config A/B for L=2–6.

`timescale 1ns/1ps

module tb_wallace_exhaustive;

    import mac_ref_pkg::*;

    localparam CONFIGS = 11;
    localparam TOTAL = 65536;

    reg clk = 0;
    reg rst_n = 0;
    reg valid_in = 0;
    reg accum_clear = 0;

    reg signed [7:0] a, b;

    wire signed [31:0] acc_out [0:CONFIGS-1];
    wire [CONFIGS-1:0] valid_out;

    real sum_signed [0:CONFIGS-1];
    real sum_abs    [0:CONFIGS-1];
    real sum_sq     [0:CONFIGS-1];
    real sum_rel    [0:CONFIGS-1];

    integer max_error [0:CONFIGS-1];
    integer err_count [0:CONFIGS-1];
    integer rel_count [0:CONFIGS-1];

    integer signed exact_product;
    integer signed model_product;
    integer signed diff;
    integer abs_err;

    integer mode, L;

    always #5 clk = ~clk;

    genvar g;

    generate

        for (g = 0; g < CONFIGS; g++) begin : cfg

            localparam MODE =
                (g == 0) ? 0 :
                (g <= 5) ? 1 : 2;

            localparam LSBS =
                (g == 0) ? 2 :
                ((g-1) % 5) + 2;

            wallace_mac #(
                .DATA_WIDTH(8),
                .ACC_WIDTH(32),
                .APPROX_MODE(MODE),
                .APPROX_LSBS(LSBS)
            ) dut (
                .clk(clk),
                .rst_n(rst_n),
                .valid_in(valid_in),
                .a(a),
                .b(b),
                .accum_clear(accum_clear),
                .acc_out(acc_out[g]),
                .valid_out(valid_out[g])
            );

        end

    endgenerate


    initial begin

        a = 0;
        b = 0;

        for (int k = 0; k < CONFIGS; k++) begin
            sum_signed[k] = 0.0;
            sum_abs[k]    = 0.0;
            sum_sq[k]     = 0.0;
            sum_rel[k]    = 0.0;
            max_error[k]  = 0;
            err_count[k]  = 0;
            rel_count[k]  = 0;
        end

        #12;
        rst_n = 1;

        for (int i = -128; i <= 127; i++) begin

            for (int j = -128; j <= 127; j++) begin

                // Clear accumulator for each operand pair.
                @(negedge clk);
                accum_clear = 1;
                valid_in = 0;
                a = i;
                b = j;

                @(negedge clk);
                accum_clear = 0;
                valid_in = 1;

                @(posedge clk);
                #1;

                exact_product = i * j;

                for (int k = 0; k < CONFIGS; k++) begin

                    mode = (k == 0) ? 0 :
                           (k <= 5) ? 1 : 2;

                    L = (k == 0) ? 2 :
                        ((k-1) % 5) + 2;

                    model_product = $signed(
                        product_ref(a, b, mode, L)
                    );

                    if (valid_out[k] !== 1'b1)
                        $fatal(1,
                            "Invalid MAC output");

                    if (acc_out[k] !== model_product)
                        $fatal(1,
                            "Mismatch mode=%0d L=%0d a=%0d b=%0d",
                            mode, L, i, j);

                    if (k == 0 &&
                        acc_out[k] !== exact_product)
                        $fatal(1,
                            "Exact multiplication failed");

                    diff = acc_out[k] -
                           exact_product;

                    abs_err = (diff < 0) ?
                              -diff : diff;

                    sum_signed[k] += diff;
                    sum_abs[k] += abs_err;

                    sum_sq[k] +=
                        1.0 * diff * diff;

                    if (diff != 0)
                        err_count[k]++;

                    if (abs_err > max_error[k])
                        max_error[k] = abs_err;

                    if (exact_product != 0) begin

                        sum_rel[k] +=
                            1.0 * abs_err /
                            ((exact_product < 0) ?
                            -exact_product :
                             exact_product);

                        rel_count[k]++;

                    end

                end

            end

        end

        $display("EXHAUSTIVE RTL VERIFICATION: PASS");
        $display("Operand combinations: %0d", TOTAL);

        for (int k = 0; k < CONFIGS; k++) begin

            mode = (k == 0) ? 0 :
                   (k <= 5) ? 1 : 2;

            L = (k == 0) ? 2 :
                ((k-1) % 5) + 2;

            $display("----------------------------");
            $display("MODE=%0d  L=%0d", mode, L);

            $display("ME    = %f",
                     sum_signed[k] / TOTAL);

            $display("MAE   = %f",
                     sum_abs[k] / TOTAL);

            $display("MSE   = %f",
                     sum_sq[k] / TOTAL);

            $display("NMED  = %f",
                     sum_abs[k] /
                     (TOTAL * 16384.0));

            $display("MRED  = %f",
                     sum_rel[k] / rel_count[k]);

            $display("ER    = %f%%",
                     100.0 * err_count[k] / TOTAL);

            $display("MAX ERROR = %0d",
                     max_error[k]);

        end

        $finish;

    end

endmodule