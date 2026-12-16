// =============================================================================
// File    : tb_data_checker.v
// Purpose : Unit test of the LFSR checker alone (no FIFO).
//           We feed it a word stream directly and create every error type:
//             - multi-bit corruption in one word  -> error counter +1
//             - one lost word                      -> error counter +1
//             - three lost words at once           -> checker is out of step,
//                                                     must RE-SYNC by itself
//           After each case the stream must be checked as GOOD again.
// =============================================================================
`timescale 1ns/1ps

module tb_data_checker;

    reg         clk = 0, rst_n = 0;
    reg         vld   = 0;
    reg  [15:0] rdata = 0;
    wire        ready, data_err, lost_err, pass, hb;
    wire [15:0] err_words;
    wire [31:0] words_ok;
    integer     errors = 0;

    always #10 clk = ~clk;

    data_checker #(.SEED(16'hACE1)) dut (
        .clk(clk), .rst_n(rst_n), .vld(vld), .data(rdata), .ready(ready),
        .data_err(data_err), .lost_err(lost_err), .err_words(err_words),
        .words_ok(words_ok), .pass(pass), .heartbeat(hb)
    );

    // our own model of the generator LFSR
    reg  [15:0] gen;
    wire [15:0] gen_next;
    prbs16_next u_ref (.cur(gen), .nxt(gen_next));

    // send one word: xor_mask = bits to corrupt (0 = clean)
    // The word is only given when the checker is ready (ready = 1). After a
    // lost word or a re-sync the checker pauses for one clock (relock).
    reg taken;
    task send(input [15:0] xor_mask);
        begin
            taken = 0;
            while (!taken) begin
                @(negedge clk);
                rdata = gen ^ xor_mask;
                vld   = ready;                 // offer it only when ready
                taken = ready;
                @(posedge clk); #1;            // checker takes it here
                vld   = 0;
            end
            gen = gen_next;
        end
    endtask

    task skip(input integer n);                // generator advances, nothing sent
        integer j;
        begin
            for (j = 0; j < n; j = j + 1) begin #1 gen = gen_next; end
        end
    endtask

    task send_good(input integer n);
        integer j;
        begin
            for (j = 0; j < n; j = j + 1) send(16'h0000);
        end
    endtask

    task expect_eq(input integer got, input integer want, input [8*40-1:0] msg);
        begin
            if (got != want) begin
                $display("FAIL: %0s = %0d, expected %0d", msg, got, want);
                errors = errors + 1;
            end else
                $display("ok  : %0s = %0d", msg, got);
        end
    endtask

    integer ok_before;
    initial begin
        gen = 16'hACE1;
        #55 rst_n = 1;

        send_good(100);
        expect_eq(words_ok, 100, "good words");
        expect_eq(err_words, 0,  "error words");

        // ---- 3 bits wrong in ONE word ----
        send(16'h8101);
        send_good(50);
        expect_eq(err_words, 1, "error words after 3-bit hit");
        expect_eq(words_ok, 150, "good words (stream recovered)");

        // ---- ONE lost word ----
        skip(1);
        send_good(50);
        expect_eq(err_words, 2, "error words after 1 dropped");
        expect_eq(lost_err, 1, "lost_err set");
        expect_eq(words_ok, 199, "good words (re-aligned)");

        // ---- THREE lost words at once -> out of step -> re-sync ----
        skip(3);
        ok_before = words_ok;
        send_good(50);
        expect_eq(words_ok - ok_before, 46, "good after re-sync (50 sent - 4 bad)");
        expect_eq(err_words, 6, "error words (+4 before re-sync)");

        expect_eq(data_err, 1, "data_err sticky");
        expect_eq(lost_err, 1, "lost_err sticky");
        expect_eq(pass, 0, "pass is 0 with errors");

        if (errors == 0) $display("\n*** CHECKER TEST PASSED ***\n");
        else             $display("\n*** CHECKER TEST FAILED: %0d ***\n", errors);
        $finish;
    end

endmodule
