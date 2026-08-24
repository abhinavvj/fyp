// ============================================================
// mac_accel_top.v
// Top-level wrapper: memory-mapped interface, per frozen contract
//   0x0 CTRL   (bit0 START, bit1 RESET)
//   0x4 STATUS (bit0 BUSY, bit1 DONE)
//   0x8 INPUT_PTR
//   0xC OUTPUT
// ============================================================
module mac_accel_top #(
    parameter DATA_WIDTH = 8,
    parameter ACC_WIDTH  = 32,
    parameter NUM_MACS   = 16
)(
    input  wire        clk,
    input  wire         rst_n,

    input  wire [31:0]  addr,
    input  wire [31:0]  wdata,
    input  wire         wr_en,
    input  wire         rd_en,
    output reg  [31:0]  rdata,

    // Simplified BRAM interface (feature/weight fetch)
    output wire [31:0]              bram_addr,
    input  wire signed [DATA_WIDTH-1:0] bram_a,   // activation
    input  wire signed [DATA_WIDTH-1:0] bram_b    // weight
);

    localparam CTRL_OFF   = 4'h0;
    localparam STATUS_OFF = 4'h4;
    localparam INPTR_OFF  = 4'h8;
    localparam OUT_OFF    = 4'hC;

    wire [3:0] reg_addr = addr[3:0];

    reg        start_reg;
    reg [31:0] input_ptr;
    reg        clear_done_pulse;

    wire busy, done, mac_valid_out, mac_valid_in, accum_clear;
    wire [31:0] fetch_addr;
    wire signed [ACC_WIDTH-1:0] acc_result;

    assign bram_addr = input_ptr + fetch_addr;

    // ---- register writes ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            start_reg <= 1'b0;
            input_ptr <= 32'h0;
            clear_done_pulse <= 1'b0;
        end else begin
            start_reg <= 1'b0;
            clear_done_pulse <= 1'b0;
            if (wr_en) begin
                case (reg_addr)
                    CTRL_OFF:  start_reg <= wdata[0];
                    INPTR_OFF: input_ptr <= wdata;
                    default: ;
                endcase
            end
            if (rd_en && reg_addr == OUT_OFF) begin
                clear_done_pulse <= 1'b1; // reading OUTPUT clears DONE
            end
        end
    end

    // ---- register reads ----
    always @(*) begin
        case (reg_addr)
            STATUS_OFF: rdata = {30'b0, done, busy};
            INPTR_OFF:  rdata = input_ptr;
            OUT_OFF:    rdata = acc_result[31:0];
            default:    rdata = 32'h0;
        endcase
    end

    ctrl_fsm #(.NUM_MACS(NUM_MACS)) u_fsm (
        .clk(clk), .rst_n(rst_n),
        .start(start_reg),
        .mac_valid_out(mac_valid_out),
        .busy(busy), .done(done),
        .mac_valid_in(mac_valid_in),
        .accum_clear(accum_clear),
        .fetch_addr(fetch_addr),
        .clear_done(clear_done_pulse)
    );

    wallace_mac #(.DATA_WIDTH(DATA_WIDTH), .ACC_WIDTH(ACC_WIDTH)) u_mac (
        .clk(clk), .rst_n(rst_n),
        .valid_in(mac_valid_in),
        .a(bram_a), .b(bram_b),
        .accum_clear(accum_clear),
        .acc_out(acc_result),
        .valid_out(mac_valid_out)
    );

endmodule
