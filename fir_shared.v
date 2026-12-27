//---------------------------------------------------------------------
// Design 2: Resource-shared FIR filter (slow, small area)
//
//   y[n] = h[0]*x[n] + h[1]*x[n-1] + ... + h[taps-1]*x[n-taps+1]
//
// There is only one multiplier. A state machine uses it for one tap
// after another and adds each product to a running sum.
// Speed  : one sample every taps + 3 clocks
// Latency: taps + 3 clocks (19 clocks for 16 taps)
//
//   IDLE  : wait for a sample and store it
//   RUN   : multiply one tap per clock
//   DRAIN : add the last product
//   ROUND : round and give the output
//---------------------------------------------------------------------
module fir_shared #(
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
    output reg                      out_valid,
    output reg  signed [DATA_W-1:0] out_data,

    // loading new coefficients
    input  wire                     cfg_we,      // write one coefficient
    input  wire [ADDR_W-1:0]        cfg_addr,    // which coefficient
    input  wire signed [COEF_W-1:0] cfg_data,    // its value
    input  wire [ADDR_W:0]          cfg_taps,    // new number of taps
    input  wire                     cfg_commit,  // start using the new filter
    output wire                     cfg_busy     // new filter is waiting
);

    localparam PROD_W = DATA_W + COEF_W;         // width of one product
    localparam SUM_W  = PROD_W + ADDR_W;         // width of the full sum

    // States
    localparam IDLE  = 2'd0;
    localparam RUN   = 2'd1;
    localparam DRAIN = 2'd2;
    localparam ROUND = 2'd3;

    reg [1:0]        state;
    reg [ADDR_W-1:0] k;                              // tap being multiplied

    reg signed [COEF_W-1:0] h_new [0:N_TAPS-1];      // new coefficients wait here
    reg signed [COEF_W-1:0] h     [0:N_TAPS-1];      // coefficients in use
    reg        [ADDR_W:0]   taps_new;
    reg        [ADDR_W:0]   taps;                    // number of taps in use
    reg                     commit_waiting;

    reg signed [DATA_W-1:0] x     [0:N_TAPS-1];      // x[0] is the newest sample
    reg signed [PROD_W-1:0] product;                 // only one product register
    reg signed [SUM_W-1:0]  sum;                     // running sum

    integer i, j;

    assign in_ready = (state == IDLE);           // busy in all other states
    assign cfg_busy = commit_waiting;

    //-----------------------------------------------------------------
    // Coefficients: write into h_new one by one, then copy all of them
    // to h in one clock. The copy is done only in IDLE, so one output
    // never uses both old and new values.
    //-----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            taps           <= N_TAPS;
            taps_new       <= N_TAPS;
            commit_waiting <= 1'b0;
            for (i = 0; i < N_TAPS; i = i + 1) begin
                h_new[i] <= 0;
                h[i]     <= 0;
            end
        end else begin
            for (i = 0; i < N_TAPS; i = i + 1) begin
                if (cfg_we && cfg_addr == i)
                    h_new[i] <= cfg_data;
            end

            if (state == IDLE && (cfg_commit || commit_waiting)) begin
                // filter is free: use the new values now
                for (i = 0; i < N_TAPS; i = i + 1)
                    h[i] <= h_new[i];
                if (commit_waiting)
                    taps <= taps_new;
                else
                    taps <= cfg_taps;
                commit_waiting <= 1'b0;
            end else if (cfg_commit) begin
                // filter is busy: remember the request
                taps_new       <= cfg_taps;
                commit_waiting <= 1'b1;
            end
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
    assign rounded = (sum + HALF) >>> (COEF_W-1);

    //-----------------------------------------------------------------
    // State machine and data path
    //-----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= IDLE;
            k         <= 0;
            product   <= 0;
            sum       <= 0;
            out_valid <= 1'b0;
            out_data  <= 0;
            for (j = 0; j < N_TAPS; j = j + 1)
                x[j] <= 0;
        end else begin
            out_valid <= 1'b0;                   // high only after ROUND

            case (state)
                IDLE: begin
                    if (in_valid) begin
                        x[0] <= in_data;         // shift in the new sample
                        for (j = 1; j < N_TAPS; j = j + 1)
                            x[j] <= x[j-1];
                        k       <= 0;
                        product <= 0;
                        sum     <= 0;
                        state   <= RUN;
                    end
                end

                RUN: begin
                    product <= x[k] * h[k];      // the only multiplier
                    sum     <= sum + product;    // add the previous product
                    k       <= k + 1'b1;
                    if (k == taps - 1)
                        state <= DRAIN;
                end

                DRAIN: begin
                    sum   <= sum + product;      // add the last product
                    state <= ROUND;
                end

                ROUND: begin
                    if (rounded > MAX_OUT)
                        out_data <= MAX_OUT;
                    else if (rounded < MIN_OUT)
                        out_data <= MIN_OUT;
                    else
                        out_data <= rounded[DATA_W-1:0];
                    out_valid <= 1'b1;
                    state     <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
