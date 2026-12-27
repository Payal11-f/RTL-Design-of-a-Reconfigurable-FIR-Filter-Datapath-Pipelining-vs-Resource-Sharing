//---------------------------------------------------------------------
// Design 1: Pipelined FIR filter (fast, large area)
//
//   y[n] = h[0]*x[n] + h[1]*x[n-1] + ... + h[taps-1]*x[n-taps+1]
//
// Every tap has its own multiplier, and all of them work together.
// Speed  : one sample every clock
// Latency: ADDR_W + 3 clocks (7 clocks for 16 taps)
//
//   Stage 1      : store the new sample
//   Stage 2      : multiply all taps
//   Stages 3 to 6: add the products in pairs until one sum is left
//   Stage 7      : round and give the output
//---------------------------------------------------------------------
module fir_pipelined #(
    parameter N_TAPS = 16,      // number of taps: 4, 8, 16 or 32
    parameter ADDR_W = 4,       // log2 of N_TAPS: 2, 3, 4 or 5
    parameter DATA_W = 16,      // sample width
    parameter COEF_W = 16       // coefficient width
) (
    input  wire                     clk,
    input  wire                     rst_n,       // reset, active low

    // input samples
    input  wire                     in_valid,
    output wire                     in_ready,
    input  wire signed [DATA_W-1:0] in_data,

    // filter output
    output wire                     out_valid,
    output reg  signed [DATA_W-1:0] out_data,

    // loading new coefficients
    input  wire                     cfg_we,      // write one coefficient
    input  wire [ADDR_W-1:0]        cfg_addr,    // which coefficient
    input  wire signed [COEF_W-1:0] cfg_data,    // its value
    input  wire [ADDR_W:0]          cfg_taps,    // new number of taps
    input  wire                     cfg_commit,  // start using the new filter
    output wire                     cfg_busy
);

    localparam PROD_W  = DATA_W + COEF_W;        // width of one product
    localparam SUM_W   = PROD_W + ADDR_W;        // width of the full sum
    localparam LATENCY = ADDR_W + 3;

    reg signed [COEF_W-1:0] h_new   [0:N_TAPS-1];    // new coefficients wait here
    reg signed [COEF_W-1:0] h       [0:N_TAPS-1];    // coefficients in use
    reg        [ADDR_W:0]   taps;                    // number of taps in use

    reg signed [DATA_W-1:0] x       [0:N_TAPS-1];    // x[0] is the newest sample
    reg signed [PROD_W-1:0] product [0:N_TAPS-1];
    reg signed [SUM_W-1:0]  sum     [1:N_TAPS-1];    // adder tree, sum[1] is the total
    reg        [LATENCY-1:0] valid_shift;

    integer i, j;

    assign in_ready = 1'b1;                      // can always take a sample
    assign cfg_busy = 1'b0;                      // new filter is used at once

    //-----------------------------------------------------------------
    // Coefficients: write into h_new one by one, then copy all of them
    // to h in one clock, so old and new values are never mixed.
    //-----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            taps <= N_TAPS;
            for (i = 0; i < N_TAPS; i = i + 1) begin
                h_new[i] <= 0;
                h[i]     <= 0;
            end
        end else begin
            for (i = 0; i < N_TAPS; i = i + 1) begin
                if (cfg_we && cfg_addr == i)
                    h_new[i] <= cfg_data;
                if (cfg_commit)
                    h[i] <= h_new[i];
            end
            if (cfg_commit)
                taps <= cfg_taps;
        end
    end

    //-----------------------------------------------------------------
    // Rounding: add half, remove the fraction bits, then limit the
    // value so that it fits in the output.
    //-----------------------------------------------------------------
    localparam HALF    = 1 << (COEF_W-2);
    localparam MAX_OUT = (1 << (DATA_W-1)) - 1;  //  32767 for 16 bits
    localparam MIN_OUT = -(1 << (DATA_W-1));     // -32768 for 16 bits

    wire signed [SUM_W-1:0] rounded;
    assign rounded = (sum[1] + HALF) >>> (COEF_W-1);

    //-----------------------------------------------------------------
    // Data path: every line below is a register, so all stages work at
    // the same time on different samples. This is the pipeline.
    //-----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (j = 0; j < N_TAPS; j = j + 1) begin
                x[j]       <= 0;
                product[j] <= 0;
            end
            for (j = 1; j < N_TAPS; j = j + 1)
                sum[j] <= 0;
            out_data    <= 0;
            valid_shift <= 0;
        end else begin
            // Stage 1: shift in the new sample
            if (in_valid) begin
                x[0] <= in_data;
                for (j = 1; j < N_TAPS; j = j + 1)
                    x[j] <= x[j-1];
            end

            // Stage 2: N_TAPS multipliers, unused taps give 0
            for (j = 0; j < N_TAPS; j = j + 1) begin
                if (j < taps)
                    product[j] <= x[j] * h[j];
                else
                    product[j] <= 0;
            end

            // Stage 3: add the products in pairs (16 products -> 8 sums)
            for (j = 0; j < N_TAPS/2; j = j + 1)
                sum[N_TAPS/2 + j] <= product[2*j] + product[2*j+1];

            // Next stages: add the sums in pairs (8 -> 4 -> 2 -> 1)
            // sum[1] = sum[2] + sum[3],  sum[2] = sum[4] + sum[5], ...
            for (j = 1; j < N_TAPS/2; j = j + 1)
                sum[j] <= sum[2*j] + sum[2*j+1];

            // Last stage: rounded output
            if (rounded > MAX_OUT)
                out_data <= MAX_OUT;
            else if (rounded < MIN_OUT)
                out_data <= MIN_OUT;
            else
                out_data <= rounded[DATA_W-1:0];

            // in_valid moves along with its sample
            valid_shift <= {valid_shift[LATENCY-2:0], in_valid};
        end
    end

    assign out_valid = valid_shift[LATENCY-1];

endmodule
