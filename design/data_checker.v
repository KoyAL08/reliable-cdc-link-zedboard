// =============================================================================
// File    : data_checker.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : END-TO-END PRBS CHECKER (READ clock domain)
//           The independent "referee": it checks the data that comes OUT of
//           the whole system (after ECC and resend). If the protection works,
//           this checker must see ZERO errors, even while faults are injected.
//
// IDEA
//   The checker has its OWN copy of the same LFSR, started from the same SEED,
//   so it always knows the word that SHOULD come next ("expected").
//
// THREE POSSIBLE RESULTS FOR EACH DELIVERED WORD
//   1) data == expected            -> GOOD.        expected <= next(expected)
//   2) data == next(expected)      -> LOST WORD (one word missing). Re-align.
//   3) anything else               -> CORRUPTED WORD. expected <= next(expected)
//   After 4 corrupted words in a row the checker re-locks on the data.
//
// OUTPUTS
//   data_err / lost_err : sticky flags (stay 1 until reset)
//   err_words           : corrupted + lost words that reached the output
//   words_ok            : good words (counts up to 2^20, then stops)
//   pass                : >= 2^20 (about 1 million) good words AND no error
//
// LUT-SAVING CHOICES
//   * ONE LFSR next-state block. Re-aligning needs next(data): the checker
//     loads expected <= data and steps it in ONE extra clock ("relock"),
//     with ready = 0 so no word is missed.
//   * 21-bit good-word counter that stops at 2^20 (PASS needs no more).
//   * One error counter for bad + lost words.
// =============================================================================
`timescale 1ns/1ps

module data_checker #(
    parameter [15:0] SEED = 16'hACE1        // must be the same as the sender
)(
    input  wire        clk,                 // read clock (37.037 MHz)
    input  wire        rst_n,               // read-domain reset (active low)
    input  wire        vld,                 // a word is delivered this clock
    input  wire [15:0] data,                // ... the delivered word
    output wire        ready,               // 0 = busy re-aligning, hold the next word
    output reg         data_err,            // sticky: corrupted word seen
    output reg         lost_err,            // sticky: lost word seen
    output reg  [15:0] err_words,           // bad + lost words (stops at 65535)
    output wire [31:0] words_ok,            // good words (stops at 2^20)
    output wire        pass,                // >= 1M good words, no error
    output wire        heartbeat            // slow toggling bit for an LED
);

    reg [15:0] expected;                    // the word we expect next
    reg [1:0]  bad_run;                     // corrupted words in a row (0..3)
    reg        relock;                      // 1 = this clock: expected <= next(expected)
    reg [20:0] ok_cnt;                      // good words, stops at 2^20
    reg [24:0] hb;                          // counts checked words (LED blink)

    assign ready = ~relock;
    wire   fire  = vld & ~relock;

    // ---------------- reference LFSR (ONE copy) ----------------
    wire [15:0] exp_next;
    prbs16_next u_exp (.cur(expected), .nxt(exp_next));

    wire is_good = (data == expected);
    wire is_lost = (data == exp_next);      // the word after "expected"

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            expected  <= SEED;
            bad_run   <= 2'd0;
            relock    <= 1'b0;
            data_err  <= 1'b0;
            lost_err  <= 1'b0;
            err_words <= 16'd0;
            ok_cnt    <= 21'd0;
            hb        <= 25'd0;
        end else begin
            relock <= 1'b0;
            if (relock) begin
                expected <= exp_next;               // expected = next(received word)
            end else if (fire) begin
                hb <= hb + 1'b1;
                if (is_good) begin
                    // ---- 1) GOOD WORD ----
                    expected <= exp_next;
                    bad_run  <= 2'd0;
                    if (!ok_cnt[20]) ok_cnt <= ok_cnt + 1'b1;
                end else begin
                    if (err_words != 16'hFFFF) err_words <= err_words + 16'd1;
                    if (is_lost) begin
                        // ---- 2) ONE WORD LOST ----
                        lost_err <= 1'b1;
                        expected <= data;           // continue after the received word
                        relock   <= 1'b1;
                        bad_run  <= 2'd0;
                    end else begin
                        // ---- 3) CORRUPTED WORD ----
                        data_err <= 1'b1;
                        if (bad_run == 2'd3) begin  // 4th in a row: out of step, re-lock
                            expected <= data;
                            relock   <= 1'b1;
                            bad_run  <= 2'd0;
                        end else begin
                            expected <= exp_next;   // skip the bad word
                            bad_run  <= bad_run + 2'd1;
                        end
                    end
                end
            end
        end
    end

    assign words_ok  = {11'd0, ok_cnt};
    assign pass      = ok_cnt[20] & ~data_err & ~lost_err;
    assign heartbeat = hb[24];

endmodule
