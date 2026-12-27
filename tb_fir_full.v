//---------------------------------------------------------------------
// Full self-checking testbench for both FIR designs
//
// The testbench calculates the correct answer for every sample and
// compares it with the output of both designs. It also checks how many
// clocks each design takes.
//
//   Test 1: Impulse          Test 5: Largest values
//   Test 2: Moving average   Test 6: New filter while running
//   Test 3: Low-pass filter  Test 7: Random data with gaps
//   Test 4: 1 to 16 taps
//
// In the waveform, use the signal test_no to find each test.
//---------------------------------------------------------------------
`timescale 1ns/1ps

module tb_fir_full;

    localparam MAX = 4096;                   // most samples we can store

    // signals going to the designs
    reg               clk;
    reg               rst_n;
    reg               p_in_valid, s_in_valid;
    reg signed [15:0] p_in_data,  s_in_data;
    reg               cfg_we, cfg_commit;
    reg        [3:0]  cfg_addr;
    reg signed [15:0] cfg_data;
    reg        [4:0]  cfg_taps;

    // signals coming from the designs (p = pipelined, s = shared)
    wire               p_ready, p_valid, p_busy;
    wire               s_ready, s_valid, s_busy;
    wire signed [15:0] p_data, s_data;

    fir_pipelined dut_pipelined (
        .clk(clk), .rst_n(rst_n),
        .in_valid(p_in_valid), .in_ready(p_ready), .in_data(p_in_data),
        .out_valid(p_valid), .out_data(p_data),
        .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
        .cfg_taps(cfg_taps), .cfg_commit(cfg_commit), .cfg_busy(p_busy)
    );

    fir_shared dut_shared (
        .clk(clk), .rst_n(rst_n),
        .in_valid(s_in_valid), .in_ready(s_ready), .in_data(s_in_data),
        .out_valid(s_valid), .out_data(s_data),
        .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
        .cfg_taps(cfg_taps), .cfg_commit(cfg_commit), .cfg_busy(s_busy)
    );

    // samples, correct answers and number of taps for each sample
    reg signed [15:0] x_in      [0:MAX-1];
    reg signed [15:0] expected  [0:MAX-1];
    reg        [4:0]  taps_used [0:MAX-1];
    integer           p_time    [0:MAX-1];   // clock when the sample went in
    integer           s_time    [0:MAX-1];

    integer total;                           // samples prepared so far
    integer p_sent, s_sent;                  // samples sent to each design
    integer p_got,  s_got;                   // outputs received
    integer clock_no;
    integer test_no;
    integer errors;
    reg     use_gaps;                        // 1 = leave random gaps

    // filter used for the correct answer
    reg signed [15:0] new_h [0:15];          // next coefficients to load
    reg signed [15:0] ref_h [0:15];          // coefficients in use
    integer           ref_taps;

    // coverage: which situations were really tested
    reg [16:0] seen_taps;                    // bit L is 1 if L taps were used
    integer    count_max, count_min;         // outputs limited to max / min
    integer    count_busy;                   // new filter had to wait
    integer    count_gap;                    // clocks with no input
    integer    covered;

    integer i, j, n, start_errors, start_total;
    reg signed [39:0] acc;                   // wide enough for the full sum

    //-----------------------------------------------------------------
    // Clock: 100 MHz
    //-----------------------------------------------------------------
    initial clk = 1'b0;
    always #5 clk = ~clk;

    //-----------------------------------------------------------------
    // On every falling edge: check the outputs, then send new samples.
    // The designs work on the rising edge, so there is no clash.
    //-----------------------------------------------------------------
    always @(negedge clk) begin
        clock_no = clock_no + 1;

        // check the pipelined design
        if (p_valid) begin
            if (p_got >= total || p_data !== expected[p_got]) begin
                errors = errors + 1;
                $display("  ERROR pipelined: sample %0d gave %0d, expected %0d",
                         p_got, p_data, expected[p_got]);
            end else if (clock_no - p_time[p_got] != 7) begin
                errors = errors + 1;
                $display("  ERROR pipelined: sample %0d took %0d clocks",
                         p_got, clock_no - p_time[p_got]);
            end
            if (p_data == 32767)  count_max = count_max + 1;
            if (p_data == -32768) count_min = count_min + 1;
            p_got = p_got + 1;
        end

        // check the shared design
        if (s_valid) begin
            if (s_got >= total || s_data !== expected[s_got]) begin
                errors = errors + 1;
                $display("  ERROR shared: sample %0d gave %0d, expected %0d",
                         s_got, s_data, expected[s_got]);
            end else if (clock_no - s_time[s_got] != taps_used[s_got] + 3) begin
                errors = errors + 1;
                $display("  ERROR shared: sample %0d took %0d clocks",
                         s_got, clock_no - s_time[s_got]);
            end
            s_got = s_got + 1;
        end

        if (s_busy) count_busy = count_busy + 1;

        // send the next sample to the pipelined design
        p_in_valid = 1'b0;
        if (rst_n && p_ready && p_sent < total) begin
            if (use_gaps && ($random & 3) == 0)
                count_gap = count_gap + 1;
            else begin
                p_in_valid     = 1'b1;
                p_in_data      = x_in[p_sent];
                p_time[p_sent] = clock_no;
                p_sent         = p_sent + 1;
            end
        end

        // send the next sample to the shared design when it is ready
        s_in_valid = 1'b0;
        if (rst_n && s_ready && s_sent < total) begin
            if (use_gaps && ($random & 3) == 0)
                count_gap = count_gap + 1;
            else begin
                s_in_valid     = 1'b1;
                s_in_data      = x_in[s_sent];
                s_time[s_sent] = clock_no;
                s_sent         = s_sent + 1;
            end
        end
    end

    //-----------------------------------------------------------------
    // Store one sample and calculate its correct answer
    //-----------------------------------------------------------------
    task add_sample;
        input signed [15:0] value;
        begin
            x_in[total] = value;
            acc = 0;
            for (j = 0; j < ref_taps; j = j + 1)
                if (total >= j)
                    acc = acc + ref_h[j] * x_in[total-j];

            acc = (acc + 16384) >>> 15;              // round
            if (acc > 32767)  acc = 32767;           // limit
            if (acc < -32768) acc = -32768;

            expected[total]     = acc[15:0];
            taps_used[total]    = ref_taps;
            seen_taps[ref_taps] = 1'b1;
            total = total + 1;
        end
    endtask

    // Write new_h into both designs. The running filter does not change yet.
    task write_coefs;
        begin
            for (i = 0; i < 16; i = i + 1) begin
                cfg_we   = 1'b1;
                cfg_addr = i;
                cfg_data = new_h[i];
                @(negedge clk);
            end
            cfg_we = 1'b0;
        end
    endtask

    // Start using the new coefficients and number of taps.
    task use_new_filter;
        input integer taps;
        begin
            cfg_taps   = taps;
            cfg_commit = 1'b1;
            @(negedge clk);
            cfg_commit = 1'b0;
            ref_taps   = taps;
            for (i = 0; i < 16; i = i + 1)
                ref_h[i] = new_h[i];
        end
    endtask

    // Wait until both designs have given all their outputs.
    task wait_done;
        while (p_got < total || s_got < total)
            @(negedge clk);
    endtask

    task start_test;
        begin
            test_no      = test_no + 1;
            start_errors = errors;
            start_total  = total;
        end
    endtask

    task end_test;
        begin
            wait_done;
            if (errors == start_errors)
                $display("  PASS: %0d samples correct in both designs",
                         total - start_total);
            else
                $display("  FAIL: %0d errors", errors - start_errors);
        end
    endtask

    task random_coefs;
        for (i = 0; i < 16; i = i + 1)
            new_h[i] = $random;
    endtask

    //-----------------------------------------------------------------
    // The tests
    //-----------------------------------------------------------------
    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(1, tb_fir_full);

        rst_n = 1'b0;
        p_in_valid = 1'b0;  s_in_valid = 1'b0;
        p_in_data = 0;      s_in_data = 0;
        cfg_we = 1'b0;      cfg_commit = 1'b0;
        cfg_addr = 0;       cfg_data = 0;      cfg_taps = 16;
        total = 0;          clock_no = 0;      test_no = 0;    errors = 0;
        p_sent = 0;         s_sent = 0;        p_got = 0;      s_got = 0;
        use_gaps = 1'b0;    seen_taps = 0;
        count_max = 0;      count_min = 0;     count_busy = 0; count_gap = 0;
        ref_taps = 16;
        for (i = 0; i < 16; i = i + 1) ref_h[i] = 0;

        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        // Test 1: one non-zero sample of 0.5. The outputs must be half of
        // each coefficient, in order: 500, 1000, 1500, ... 8000.
        start_test;
        $display("Test 1: Impulse, 16 taps");
        for (i = 0; i < 16; i = i + 1) new_h[i] = (i + 1) * 1000;
        write_coefs;
        use_new_filter(16);
        add_sample(16384);
        for (n = 0; n < 20; n = n + 1) add_sample(0);
        end_test;

        // Test 2: 8 equal coefficients of 1/8 give the average of 8 samples.
        // The output rises in steps to 8000 and stays there.
        start_test;
        $display("Test 2: Moving average, 8 taps");
        for (i = 0; i < 16; i = i + 1) new_h[i] = 4096;
        write_coefs;
        use_new_filter(8);
        for (n = 0; n < 20; n = n + 1) add_sample(8000);
        end_test;

        // Test 3: a slow wave plus fast noise (+6000, -6000, ...).
        // The filter must keep the slow wave and remove the noise.
        start_test;
        $display("Test 3: Low-pass filter, 16 taps");
        new_h[0] = -42;    new_h[1] = -177;   new_h[2] = -406;   new_h[3] = -352;
        new_h[4] = 669;    new_h[5] = 2961;   new_h[6] = 5846;   new_h[7] = 7885;
        for (i = 8; i < 16; i = i + 1) new_h[i] = new_h[15-i];
        write_coefs;
        use_new_filter(16);
        for (n = 0; n < 128; n = n + 1) begin
            // slow wave: goes up for 32 samples, then down for 32
            j = n & 63;
            if (j < 32) j = -8000 + 500 * j;
            else        j =  8000 - 500 * (j - 32);
            if (n & 1) add_sample(j - 6000);
            else       add_sample(j + 6000);
        end
        end_test;

        // Test 4: every number of taps from 1 to 16.
        start_test;
        $display("Test 4: Every filter size from 1 to 16 taps");
        for (n = 1; n <= 16; n = n + 1) begin
            random_coefs;
            write_coefs;
            use_new_filter(n);
            repeat (30) add_sample($random);
            wait_done;
            $display("  %0d taps: pipelined %0d clocks for 30 samples, shared %0d",
                     n, p_time[total-1] - p_time[total-30] + 1,
                     s_time[total-1] - s_time[total-30] + n + 3);
        end
        end_test;

        // Test 5: only the largest and smallest values. The output must stop
        // at 32767 or -32768 and must not wrap around.
        start_test;
        $display("Test 5: Largest and smallest values");
        for (i = 0; i < 16; i = i + 1) new_h[i] = 32767;
        write_coefs;
        use_new_filter(16);
        repeat (20) add_sample(32767);
        repeat (20) add_sample(-32768);
        wait_done;
        for (i = 0; i < 16; i = i + 1) new_h[i] = -32768;
        write_coefs;
        use_new_filter(16);
        repeat (20) add_sample(-32768);
        repeat (20) add_sample(32767);
        end_test;

        // Test 6: change the filter while the shared design is still busy.
        // The old sample must use the old filter, the next one the new filter.
        start_test;
        $display("Test 6: New filter while running");
        for (n = 0; n < 40; n = n + 1) begin
            random_coefs;
            write_coefs;
            add_sample($random);                     // old filter
            while (s_sent < total || p_sent < total)
                @(negedge clk);
            @(negedge clk);                          // shared is now busy
            use_new_filter(($random & 15) + 1);
            repeat (3) add_sample($random);          // new filter
            wait_done;
        end
        end_test;

        // Test 7: random samples, coefficients and taps, with random gaps.
        start_test;
        $display("Test 7: Random data with gaps");
        use_gaps = 1'b1;
        for (n = 0; n < 20; n = n + 1) begin
            random_coefs;
            write_coefs;
            use_new_filter(($random & 15) + 1);
            repeat (50) add_sample($random);
            wait_done;
        end
        end_test;

        // Coverage: count how many of the planned situations happened
        covered = 0;
        for (i = 1; i <= 16; i = i + 1)
            if (seen_taps[i]) covered = covered + 1;

        $display("--------------------------------------------------");
        $display("Coverage");
        $display("  Tap counts tested          : %0d of 16", covered);
        $display("  Outputs limited to maximum : %0d", count_max);
        $display("  Outputs limited to minimum : %0d", count_min);
        $display("  Clocks a new filter waited : %0d", count_busy);
        $display("  Input gaps                 : %0d", count_gap);
        $display("--------------------------------------------------");

        if (errors == 0 && covered == 16 && count_max > 0 && count_min > 0
            && count_busy > 0 && count_gap > 0 && p_got == total && s_got == total)
            $display("ALL TESTS PASSED: %0d samples, 0 errors", total);
        else
            $display("TESTS FAILED: %0d errors", errors);
        $finish;
    end

    // Stop if a design hangs
    initial begin
        repeat (100000) @(negedge clk);
        $display("TESTS FAILED: the simulation took too long");
        $finish;
    end

endmodule
