// =============================================================================
// File    : link_rx.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : RECEIVER side (READ clock domain, 37.037 MHz)
//           ECC decoder + sequence-number check + resend request (NAK)
//
// FOR EVERY WORD TAKEN FROM THE FIFO  (protection ON, SW5 up)
//   1) ECC decode
//        1 bit wrong  -> corrected here, counted in fix_cnt   (no resend)
//        2 bits wrong -> cannot be corrected                   -> resend
//   2) epoch check
//        old epoch    -> a word from before the last resend    -> throw away
//   3) sequence check
//        seq == expected -> GOOD: deliver the data to the checker
//        seq != expected -> a word is MISSING                  -> resend
//
// RESEND REQUEST (NAK)
//   The receiver flips its 'nak' bit (= its epoch). The sender sees the flip
//   (through synchronizers), rewinds to 'ack' (= the seq we expect) and sends
//   again from there. Until the first word of the new epoch arrives, a
//   2-bit error does not cause another NAK (no NAK storm).
//
// ACK (back to the sender, other clock domain)
//   ack = the next seq we expect, sent as GRAY code (only 1 bit changes per
//   step, same trick as the FIFO pointers). It moves by +1 per clock at most,
//   so the Gray rule always holds. The NAK flip is only done when ack is up
//   to date, so the sender always rewinds to the right word.
//
// PROTECTION OFF (SW5 down): no correction, no checks, no resend.
//   Every word is passed on as it is -> the checker shows the damage.
// =============================================================================
`timescale 1ns/1ps

module link_rx (
    input  wire        clk,                 // read clock
    input  wire        rst_n,
    input  wire        en,                  // SW1: 1 = receiver ON
    input  wire        slow,                // SW3: 1 = read only every 8th cycle
    input  wire        protect,             // SW5: 1 = ECC + resend ON
    input  wire        rempty,              // FIFO empty
    input  wire [28:0] rcode,               // codeword from the FIFO (first-word fall-through)
    input  wire        chk_ready,           // checker can take a word this clock
    output wire        rinc,                // FIFO read request
    output wire        dvld,                // a good word is delivered this clock
    output wire [15:0] ddata,               // ... and this is its data
    output reg  [5:0]  ack_gray,            // to sender: expected seq (Gray code)
    output reg         nak_tgl,             // to sender: flips = please resend
    output reg  [15:0] fix_cnt,             // words corrected by ECC
    output reg  [15:0] retry_cnt,           // resend requests
    output reg         fixed_flag,          // sticky: ECC corrected something
    output reg         retry_flag           // sticky: at least one resend
);

    // ---------------- ECC decoder ----------------
    // correction only when protection is ON (one AND gate, not a 23-bit mux)
    wire [22:0] p;
    wire        single, uncorr;
    secded_dec u_dec (.c(rcode), .fix_en(protect), .d(p),
                      .single(single), .uncorr(uncorr));

    wire        ep  = p[22];                // epoch
    wire [5:0]  seq = p[21:16];             // sequence number
    assign ddata    = p[15:0];              // data

    // ---------------- registers ----------------
    reg [5:0] exp_seq;                      // seq number we expect next
    reg [5:0] ack;                          // follows exp_seq, +1 per clock
    reg       nak_req;                      // a resend is wanted, flip nak when ack is ready
    reg       pend;                         // NAK sent, new epoch not seen yet
    reg [2:0] div;                          // slow-mode counter

    // ---------------- read request ----------------
    wire slot = ~slow | (div == 3'd0);
    assign rinc = en & slot & chk_ready & ~nak_req;
    wire pop    = rinc & ~rempty;           // a word is taken this clock

    // ---------------- decide what to do with the word ----------------
    wire stale    = (ep != nak_tgl);                     // from before the last resend
    wire in_order = (seq == exp_seq);
    wire good     = ~uncorr & ~stale & in_order;         // deliver it
    wire want_nak = uncorr ? ~pend                       // 2-bit error (unless already waiting)
                           : (~stale & ~in_order);       // missing word(s)

    assign dvld = pop & (protect ? good : 1'b1);

    // ---------------- sequential logic ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            exp_seq <= 6'd0;  ack <= 6'd0;  ack_gray <= 6'd0;
            nak_tgl <= 1'b0;  nak_req <= 1'b0;  pend <= 1'b0;  div <= 3'd0;
            fix_cnt <= 16'd0;  retry_cnt <= 16'd0;
            fixed_flag <= 1'b0;  retry_flag <= 1'b0;
        end else begin
            div <= div + 3'd1;

            // ---- ack follows exp_seq one step per clock (Gray safe) ----
            if (ack != exp_seq) begin
                ack      <= ack + 6'd1;
                ack_gray <= (ack + 6'd1) ^ ((ack + 6'd1) >> 1);   // binary -> Gray
            end

            // ---- send the NAK once ack is up to date ----
            if (nak_req && ack == exp_seq) begin
                nak_tgl   <= ~nak_tgl;
                nak_req   <= 1'b0;
                pend      <= 1'b1;
                if (retry_cnt != 16'hFFFF) retry_cnt <= retry_cnt + 16'd1;
                retry_flag <= 1'b1;
            end

            if (pop) begin
                if (!protect) begin
                    exp_seq <= seq + 6'd1;          // just follow the sender
                    pend    <= 1'b0;
                end else begin
                    if (single && !uncorr) begin    // ECC fixed a bit
                        if (fix_cnt != 16'hFFFF) fix_cnt <= fix_cnt + 16'd1;
                        fixed_flag <= 1'b1;
                    end
                    if (!uncorr && !stale) pend <= 1'b0;   // new epoch has arrived
                    if (good)
                        exp_seq <= exp_seq + 6'd1;
                    else if (want_nak)
                        nak_req <= 1'b1;            // ask for a resend
                end
            end
        end
    end

endmodule
