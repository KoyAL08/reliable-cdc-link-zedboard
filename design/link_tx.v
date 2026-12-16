// =============================================================================
// File    : link_tx.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : SENDER side (WRITE clock domain, 100 MHz)
//           test data (PRBS-16) + sequence numbers + replay buffer
//           + ECC encoder + fault injection
//
// WHAT EVERY WORD IN THE FIFO CARRIES (29 bits)
//      { epoch(1), seq(6), data(16) }  + 6 ECC check bits
//   data  : the test data, a PRBS-16 LFSR word
//   seq   : sequence number 0,1,2,...,63,0,1,... -> the receiver can see if
//           a word is MISSING (seq jumps) - like a page number in a book
//   epoch : 1 bit that flips on every retransmission (explained below)
//
// RETRANSMISSION ("NAK + replay", the same idea as PCIe / Ethernet ARQ)
//   * Every new word is also saved in a 32-entry REPLAY BUFFER (LUT-RAM),
//     at address seq[4:0].
//   * The receiver keeps sending back (through 2-FF synchronizers):
//       ack   = "next seq number I expect"  (Gray-coded, like FIFO pointers)
//       nak   = a toggle bit; it changes when the receiver wants a resend
//   * When nak changes, the sender REWINDS: it re-sends from seq = ack,
//     reading the old words from the replay buffer, then continues with
//     new words. It also takes the new epoch value.
//   * Words still in the FIFO from before the rewind carry the OLD epoch,
//     so the receiver can simply throw them away.
//   * WINDOW: at most 31 words may be "not yet acknowledged", so a word is
//     never overwritten in the replay buffer before the receiver has it.
//
// FAULT INJECTION (to show the protection really works)
//   SW7 flip   -> the next word gets 1 bit flipped     (ECC corrects it)
//   BTNU press -> the next word gets 2 bits flipped    (ECC detects -> resend)
//   SW6 flip   -> the next word is not written at all  (seq gap   -> resend)
//   The bits are flipped in the CODEWORD, i.e. as if the FIFO memory itself
//   had a fault, exactly what ECC is meant for.
//
// LUT-SAVING CHOICES (kept from the optimized version)
//   one LFSR next-state block, one shared debounce prescaler,
//   replay buffer in LUT-RAM (4 LUTs per 6 bits, not 32 flip-flops per bit)
// =============================================================================
`timescale 1ns/1ps

module link_tx #(
    parameter [15:0] SEED = 16'hACE1,       // LFSR start value (not 0)
    parameter        DEBOUNCE_N = 20        // switch steady time ~2^N clocks (N >= 4)
)(
    input  wire        clk,                 // write clock (100 MHz)
    input  wire        rst_n,               // write-domain reset (active low)
    input  wire        en,                  // SW0: 1 = sender ON
    input  wire        slow,                // SW2: 1 = send only every 8th cycle
    input  wire        sw_flip,             // SW7 (synchronized): flip -> 1-bit error
    input  wire        sw_drop,             // SW6 (synchronized): flip -> lost word
    input  wire        btn_dbl,             // BTNU (synchronized): press -> 2-bit error
    input  wire        wfull,               // FIFO full
    input  wire [5:0]  ack_gray,            // from receiver (other clock!): expected seq, Gray
    input  wire        nak_tgl,             // from receiver (other clock!): toggles = resend
    output wire        winc,                // FIFO write request
    output wire [28:0] wcode,               // codeword to write (after fault injection)
    output wire        heartbeat            // slow toggling bit for an LED
);

    // =========================================================================
    // 1) Bring ack / nak safely into this clock domain
    //    ack is Gray-coded (only 1 bit changes per step) -> 2-FF sync is safe.
    //    nak gets one EXTRA flip-flop, so a new nak is always seen AFTER the
    //    ack value that belongs to it.
    // =========================================================================
    wire [5:0] ack_g_s;
    wire       nak_s;
    reg        nak_s2;
    sync_2ff #(.WIDTH(7)) u_sync_back (.clk(clk), .rst_n(rst_n),
                                       .d({nak_tgl, ack_gray}), .q({nak_s, ack_g_s}));

    // Gray -> binary: b[i] = XOR of all Gray bits from i upward
    wire [5:0] acked = {ack_g_s[5],
                        ^ack_g_s[5:4], ^ack_g_s[5:3], ^ack_g_s[5:2],
                        ^ack_g_s[5:1], ^ack_g_s[5:0]};

    // =========================================================================
    // 2) Registers
    // =========================================================================
    reg [15:0]           lfsr;              // next NEW data word
    reg [5:0]            head;              // seq number of the next NEW word
    reg [5:0]            tx;                // seq number of the next word to SEND
    reg                  epoch;             // current epoch (= last nak seen)
    reg [DEBOUNCE_N-2:0] pre;               // free-running: slow slot + debounce tick
    reg                  vld_d;             // debouncers valid, one clock ago
    reg                  flip_d, drop_d, dbl_d;
    reg                  flip_p, drop_p, dbl_p;   // pending fault injections
    reg [24:0]           hb;                // counts written words (LED blink)

    // ---- replay buffer: 32 words, LUT-RAM ----
    reg [15:0] rbuf [0:31];

    // ---- LFSR next state (only ONE copy) ----
    wire [15:0] lfsr_n;
    prbs16_next u_n (.cur(lfsr), .nxt(lfsr_n));

    // =========================================================================
    // 3) Debounce the 3 fault inputs (one shared prescaler 'pre')
    // =========================================================================
    wire tick = &pre;
    wire flip_db, drop_db, dbl_db, flip_v, drop_v, dbl_v;
    debounce u_db_flip (.clk(clk), .rst_n(rst_n), .tick(tick), .in(sw_flip), .out(flip_db), .valid(flip_v));
    debounce u_db_drop (.clk(clk), .rst_n(rst_n), .tick(tick), .in(sw_drop), .out(drop_db), .valid(drop_v));
    debounce u_db_dbl  (.clk(clk), .rst_n(rst_n), .tick(tick), .in(btn_dbl), .out(dbl_db),  .valid(dbl_v));

    wire flip_edge = vld_d & (flip_db != flip_d);       // SW7: any flip
    wire drop_edge = vld_d & (drop_db != drop_d);       // SW6: any flip
    wire dbl_edge  = vld_d & dbl_db & ~dbl_d;           // BTNU: press only

    // =========================================================================
    // 4) What to send in this clock
    // =========================================================================
    wire nak_evt   = (nak_s2 != epoch);                 // receiver asked for a resend
    wire replaying = (tx != head);                      // re-sending old words
    wire [5:0] unacked = head - acked;
    wire win_ok    = ~unacked[5];                       // < 32 words not acknowledged
    wire slot      = ~slow | (pre[2:0] == 3'd0);
    wire send      = en & slot & ~wfull & ~nak_evt & (replaying | win_ok);

    wire [15:0] data = replaying ? rbuf[tx[4:0]] : lfsr;

    // ---- ECC encode {epoch, seq, data} ----
    wire [28:0] code;
    secded_enc u_enc (.d({epoch, tx, data}), .c(code));

    // ---- fault injection: flip codeword bits 3 / 5 (= data bits 0 / 1) ----
    wire inj1 = flip_p & ~drop_p;
    wire inj2 = dbl_p  & ~drop_p;
    assign wcode = code ^ {23'd0, inj2, 1'b0, (inj1 | inj2), 3'b000};

    assign winc = send & ~drop_p;           // a "lost" word is sent but never written

    // =========================================================================
    // 5) Sequential logic
    // =========================================================================
    always @(posedge clk) begin
        if (send && !replaying) rbuf[head[4:0]] <= lfsr;   // save every NEW word
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lfsr <= SEED;  head <= 6'd0;  tx <= 6'd0;  epoch <= 1'b0;  nak_s2 <= 1'b0;
            pre <= {(DEBOUNCE_N-1){1'b0}};
            vld_d <= 1'b0;  flip_d <= 1'b0;  drop_d <= 1'b0;  dbl_d <= 1'b0;
            flip_p <= 1'b0;  drop_p <= 1'b0;  dbl_p <= 1'b0;
            hb <= 25'd0;
        end else begin
            pre    <= pre + 1'b1;
            nak_s2 <= nak_s;                // the extra flip-flop for nak
            vld_d  <= flip_v & drop_v & dbl_v;
            flip_d <= flip_db;  drop_d <= drop_db;  dbl_d <= dbl_db;

            if (nak_evt) begin
                // ---- RESEND: go back to the word the receiver expects ----
                epoch <= nak_s2;
                tx    <= acked;
            end else if (send) begin
                tx <= tx + 6'd1;
                if (!replaying) begin       // a NEW word: advance the data source
                    head <= head + 6'd1;
                    lfsr <= lfsr_n;
                end
                if (drop_p) drop_p <= 1'b0; // this word was the lost one
                else begin
                    flip_p <= 1'b0;         // injection used up
                    dbl_p  <= 1'b0;
                end
                if (winc) hb <= hb + 1'b1;
            end

            // after the code above: a new request waits for the next word
            if (flip_edge) flip_p <= 1'b1;
            if (drop_edge) drop_p <= 1'b1;
            if (dbl_edge)  dbl_p  <= 1'b1;
        end
    end

    assign heartbeat = hb[24];

endmodule
