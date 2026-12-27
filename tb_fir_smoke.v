//-----------------------------------------------------------------------------
// Module : tb_fir_smoke
// Purpose: Quick check that both designs compile and compute correctly.
//          The full self-checking testbench belongs to milestone 3.
//
// Test 1: L = 4,  h = 0.5, 0.25, 0.125, 0.0625, impulse input of 16384 (0.5)
//         expected output: 8192, 4096, 2048, 1024, 0, 0
// Test 2: reload to L = 2, h = 0.5, 0.5, step input of 1000
//         expected output: 500, 1000, 1000
//
// Run from the project folder:
//   iverilog -g2005 -Wall -o smoke.vvp tb/tb_fir_smoke.v rtl/*.v
//   vvp smoke.vvp
//   gtkwave fir_smoke.vcd
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_fir_smoke;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         in_valid = 1'b0;
    reg  [15:0] in_data = 16'd0;
    reg         cfg_we = 1'b0;
    reg  [3:0]  cfg_addr = 4'd0;
    reg  [15:0] cfg_data = 16'd0;
    reg  [4:0]  cfg_taps = 5'd16;
    reg         cfg_commit = 1'b0;

    wire        p_ready, p_valid, p_busy;
    wire        s_ready, s_valid, s_busy;
    wire signed [15:0] p_data, s_data;

    integer expected [0:8];
    integer p_count = 0;
    integer s_count = 0;
    integer errors  = 0;

    always #5 clk = ~clk;                        // 100 MHz

    fir_pipelined dut_pipelined (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(p_ready), .in_data(in_data),
        .out_valid(p_valid), .out_data(p_data),
        .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
        .cfg_taps(cfg_taps), .cfg_commit(cfg_commit), .cfg_busy(p_busy)
    );

    fir_shared dut_shared (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(s_ready), .in_data(in_data),
        .out_valid(s_valid), .out_data(s_data),
        .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
        .cfg_taps(cfg_taps), .cfg_commit(cfg_commit), .cfg_busy(s_busy)
    );

    // Inputs change on the falling edge, away from the sampling edge.
    task write_coef(input [3:0] addr, input [15:0] value);
        begin
            @(negedge clk);
            cfg_we = 1'b1; cfg_addr = addr; cfg_data = value;
            @(negedge clk);
            cfg_we = 1'b0;
        end
    endtask

    task commit(input [4:0] taps);
        begin
            @(negedge clk);
            cfg_taps = taps; cfg_commit = 1'b1;
            @(negedge clk);
            cfg_commit = 1'b0;
        end
    endtask

    // Send one sample to both designs, then wait until both are finished.
    task send(input [15:0] value);
        begin
            @(negedge clk);
            in_valid = 1'b1; in_data = value;
            @(negedge clk);
            in_valid = 1'b0;
            repeat (24) @(negedge clk);
        end
    endtask

    always @(negedge clk) begin
        if (p_valid) begin
            if (p_data !== expected[p_count]) begin
                errors = errors + 1;
                $display("FAIL pipelined output %0d: got %0d, expected %0d",
                         p_count, p_data, expected[p_count]);
            end
            p_count = p_count + 1;
        end
        if (s_valid) begin
            if (s_data !== expected[s_count]) begin
                errors = errors + 1;
                $display("FAIL shared output %0d: got %0d, expected %0d",
                         s_count, s_data, expected[s_count]);
            end
            s_count = s_count + 1;
        end
    end

    initial begin
        expected[0] = 8192; expected[1] = 4096; expected[2] = 2048;
        expected[3] = 1024; expected[4] = 0;    expected[5] = 0;
        expected[6] = 500;  expected[7] = 1000; expected[8] = 1000;

        $dumpfile("fir_smoke.vcd");
        $dumpvars(0, tb_fir_smoke);

        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        // Test 1: impulse response
        write_coef(4'd0, 16'h4000);
        write_coef(4'd1, 16'h2000);
        write_coef(4'd2, 16'h1000);
        write_coef(4'd3, 16'h0800);
        commit(5'd4);
        send(16'd16384);
        repeat (5) send(16'd0);

        // Test 2: new coefficients and a new order, without a reset
        write_coef(4'd0, 16'h4000);
        write_coef(4'd1, 16'h4000);
        commit(5'd2);
        repeat (3) send(16'd1000);

        if (errors == 0 && p_count == 9 && s_count == 9)
            $display("PASS: both designs gave all 9 expected outputs");
        else
            $display("FAIL: %0d errors, %0d pipelined and %0d shared outputs",
                     errors, p_count, s_count);
        $finish;
    end

endmodule
