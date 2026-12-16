// -----------------------------------------------------------------------------
// tb_async_fifo.v -- self-checking testbench for async_fifo
//
// How it checks:
//   * A "scoreboard" (simple array) stores every word that was really written.
//   * Every word that is really read is compared with the scoreboard, in order.
//   * Protocol checks: no write accepted when the FIFO is truly full, no read
//     accepted when it is truly empty, and the flags must actually reach
//     full / empty during the directed tests.
//
// Test plan:
//   T1  Reset values: rempty=1, wfull=0
//   T2  Fill to full with reads off  -> exactly DEPTH words accepted, wfull=1
//   T3  Drain to empty with writes off -> data matches, rempty=1
//   T4  Random traffic, fast writer / slow reader   (wclk 100 MHz, rclk ~37 MHz)
//   T5  Random traffic, slow writer / fast reader   (wclk ~33 MHz, rclk 125 MHz)
//   T6  Random traffic, nearly equal clocks          (100 MHz vs 99.3 MHz)
//
// Run in Vivado: set this file as simulation top, Run Behavioral Simulation,
// then type  run all  in the Tcl Console. Look for "TEST PASSED".
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_async_fifo;

    parameter DATA_WIDTH = 8;
    parameter ADDR_WIDTH = 4;
    localparam DEPTH     = 1 << ADDR_WIDTH;
    localparam SB_SIZE   = 1 << 20;            // scoreboard size
    localparam N_RANDOM  = 20000;              // words per random test

    // ---------------- clocks (periods can change between tests) -------------
    reg  wclk = 0, rclk = 0;
    real wper = 10.0;                          // ns
    real rper = 27.0;                          // ns
    always #(wper/2.0) wclk = ~wclk;
    initial #3.3 forever #(rper/2.0) rclk = ~rclk;   // start out of phase

    // ---------------- DUT ---------------------------------------------------
    reg                   wrst_n = 0, rrst_n = 0;
    reg                   winc = 0, rinc = 0;
    reg  [DATA_WIDTH-1:0] wdata = 0;
    wire [DATA_WIDTH-1:0] rdata;
    wire                  wfull, rempty;
    wire [ADDR_WIDTH:0]   wcount, rcount;

    async_fifo #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) dut (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata),
        .wfull(wfull), .wcount(wcount),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata),
        .rempty(rempty), .rcount(rcount)
    );

    // ---------------- scoreboard ---------------------------------------------
    reg [DATA_WIDTH-1:0] sb [0:SB_SIZE-1];
    integer wr_cnt  = 0;        // words accepted by FIFO
    integer rd_cnt  = 0;        // words popped from FIFO
    integer errors  = 0;
    integer full_hits  = 0;     // cycles where a write was blocked by wfull
    integer empty_hits = 0;     // cycles where a read was blocked by rempty

    // Write side monitor: sample on posedge, inputs are driven on negedge
    always @(posedge wclk) if (wrst_n) begin
        if (winc && !wfull) begin
            if (wr_cnt - rd_cnt >= DEPTH) begin
                $display("[%0t] ERROR overflow: write accepted with %0d words inside",
                         $time, wr_cnt - rd_cnt);
                errors = errors + 1;
            end
            sb[wr_cnt % SB_SIZE] = wdata;
            wr_cnt = wr_cnt + 1;
        end
        if (winc && wfull) full_hits = full_hits + 1;
    end

    // Read side monitor
    always @(posedge rclk) if (rrst_n) begin
        if (rinc && !rempty) begin
            if (wr_cnt - rd_cnt <= 0) begin
                $display("[%0t] ERROR underflow: read accepted from empty FIFO", $time);
                errors = errors + 1;
            end else if (rdata !== sb[rd_cnt % SB_SIZE]) begin
                $display("[%0t] ERROR data mismatch #%0d: got %h expected %h",
                         $time, rd_cnt, rdata, sb[rd_cnt % SB_SIZE]);
                errors = errors + 1;
            end
            rd_cnt = rd_cnt + 1;
        end
        if (rinc && rempty) empty_hits = empty_hits + 1;
    end

    // ---------------- stimulus helpers --------------------------------------
    integer wr_prob = 100;      // % chance to request a write each cycle
    integer rd_prob = 100;      // % chance to request a read  each cycle
    reg     wr_on   = 0;
    reg     rd_on   = 0;
    integer seed    = 32'h1234_5678;

    // Drive on negedge so the DUT sees stable inputs at posedge
    always @(negedge wclk) begin
        winc  <= wr_on && (($random(seed) & 32'h7fffffff) % 100 < wr_prob);
        wdata <= $random(seed);
    end
    always @(negedge rclk) begin
        rinc  <= rd_on && (($random(seed) & 32'h7fffffff) % 100 < rd_prob);
    end

    task check(input cond, input [8*64-1:0] msg);
        begin
            if (!cond) begin
                $display("[%0t] ERROR: %0s", $time, msg);
                errors = errors + 1;
            end
        end
    endtask

    task wait_idle;  // let pointers cross both synchronizers
        begin
            repeat (8) @(posedge wclk);
            repeat (8) @(posedge rclk);
        end
    endtask

    task random_test(input real wp, input real rp, input integer wprob,
                     input integer rprob, input [8*40-1:0] name);
        integer target;
        begin
            wper = wp; rper = rp; wr_prob = wprob; rd_prob = rprob;
            full_hits = 0; empty_hits = 0;
            target = wr_cnt + N_RANDOM;
            $display("[%0t] %0s : wclk %.1f ns, rclk %.1f ns", $time, name, wp, rp);
            wr_on = 1; rd_on = 1;
            wait (wr_cnt >= target);
            wr_on = 0;
            wait (rd_cnt == wr_cnt);           // drain everything
            rd_on = 0;
            wait_idle;
            check(rempty, "FIFO not empty after drain");
            $display("          done: total %0d words, write-blocked-by-full %0d, read-blocked-by-empty %0d",
                     wr_cnt, full_hits, empty_hits);
        end
    endtask

    // ---------------- main sequence -----------------------------------------
    integer start;
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("async_fifo.vcd");
            $dumpvars(0, tb_async_fifo);
        end
        $display("==== async_fifo test: DATA_WIDTH=%0d DEPTH=%0d ====", DATA_WIDTH, DEPTH);

        // T1: reset
        wrst_n = 0; rrst_n = 0;
        repeat (3) @(posedge rclk);
        #1; check(rempty == 1'b1, "T1 rempty not 1 in reset");
        check(wfull  == 1'b0, "T1 wfull not 0 in reset");
        @(negedge wclk) wrst_n = 1;
        @(negedge rclk) rrst_n = 1;
        wait_idle;
        $display("[%0t] T1 reset values checked", $time);

        // T2: fill to full
        start = wr_cnt;
        wr_prob = 100; wr_on = 1;
        wait (wfull);
        @(negedge wclk) wr_on = 0;
        wait_idle;   // allow wptr to cross the synchronizer into rclk domain
        check(wr_cnt - start == DEPTH, "T2 did not accept exactly DEPTH words");
        check(wfull, "T2 wfull dropped without reads");
        check(rempty == 1'b0, "T2 rempty still 1 with data inside");
        $display("[%0t] T2 filled: %0d words accepted, wfull=%b", $time, wr_cnt - start, wfull);

        // T3: drain to empty
        rd_prob = 100; rd_on = 1;
        wait (rd_cnt == wr_cnt);
        @(negedge rclk) rd_on = 0;
        wait_idle;
        check(rempty, "T3 rempty not set after drain");
        check(!wfull, "T3 wfull still set after drain");
        $display("[%0t] T3 drained: rempty=%b wfull=%b", $time, rempty, wfull);

        // T4 - T6: random traffic with different clock ratios
        random_test(10.0, 27.0, 90, 60, "T4 fast write / slow read");
        random_test(30.0,  8.0, 70, 90, "T5 slow write / fast read");
        random_test(10.0, 10.07, 50, 50, "T6 near-equal clocks");

        if (errors == 0)
            $display("\n*** TEST PASSED: %0d words transferred, 0 errors ***\n", wr_cnt);
        else
            $display("\n*** TEST FAILED: %0d errors ***\n", errors);
        $finish;
    end

    // watchdog
    initial begin
        #50_000_000;
        $display("ERROR: timeout");
        $finish;
    end
endmodule
