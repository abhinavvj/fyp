`timescale 1ns/1ps

module tb_mac_accel_all_configs;

    wire [10:0] finished;

    genvar g;

    generate
        for (g = 0; g < 11; g = g + 1) begin : cfg

            localparam MODE =
                (g == 0) ? 0 :
                (g <= 5) ? 1 : 2;

            localparam LSBS =
                (g == 0) ? 2 :
                ((g-1) % 5) + 2;

            tb_mac_accel_top #(
                .APPROX_MODE(MODE),
                .APPROX_LSBS(LSBS),
                .AUTO_FINISH(0)
            ) u_tb (
                .finished(finished[g])
            );

        end
    endgenerate

    initial begin
        wait (&finished);
        #1;
        $display("ALL 11 CONFIGURATIONS COMPLETED");
        $finish;
    end

endmodule