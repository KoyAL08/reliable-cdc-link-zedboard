// =============================================================================
// File    : secded.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : ECC = Error Correcting Code, type "Hamming SECDED"
//           SEC = Single Error Correct, DED = Double Error Detect
//           Two modules: secded_enc (sender side), secded_dec (receiver side)
//
// REAL-LIFE PROBLEM
//   Bits stored in memories (SRAM, FIFOs, DRAM) can flip by themselves:
//   alpha particles, cosmic-ray neutrons, voltage noise ("soft errors").
//   Servers (ECC RAM), cars (ISO 26262), aircraft and satellites therefore
//   store extra check bits with every word, so a flipped bit can be FIXED.
//
// WHAT IS STORED  (payload 23 bits -> codeword 29 bits)
//   payload = {epoch(1), seq(6), data(16)}  (seq/epoch: see link_tx.v)
//   codeword bit 0      = overall parity of everything
//   codeword bits 1..28 = "Hamming positions" 1..28:
//        positions 1, 2, 4, 8, 16 (powers of 2) = 5 check bits
//        the other 23 positions                 = payload bits, in order
//
// HOW HAMMING WORKS (the idea)
//   Check bit at position 2^i = XOR of all positions whose number has bit i
//   set. At the receiver, recompute the 5 XORs -> 5-bit "syndrome".
//      syndrome = 0      -> no error in positions 1..28
//      syndrome = k      -> the bit at POSITION k is wrong -> flip it back!
//   The extra overall parity bit tells 1 error (odd) from 2 errors (even):
//      overall parity OK  and syndrome = 0  -> no error
//      overall parity BAD                    -> 1 error  -> corrected
//      overall parity OK  and syndrome != 0 -> 2 errors -> detected (cannot fix)
// =============================================================================
`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// ENCODER: payload (23 bits) -> codeword (29 bits)
// -----------------------------------------------------------------------------
module secded_enc (
    input  wire [22:0] d,                   // payload
    output reg  [28:0] c                    // codeword
);
    integer j, i, k;
    reg p;
    always @(*) begin
        c = 29'd0;
        k = 0;
        // 1) put payload bits into the non-power-of-2 positions 3,5,6,7,9,...
        for (j = 1; j <= 28; j = j + 1)
            if ((j & (j - 1)) != 0) begin   // j is NOT a power of 2
                c[j] = d[k];
                k = k + 1;
            end
        // 2) check bit at position 2^i = XOR of positions with bit i set
        for (i = 0; i < 5; i = i + 1) begin
            p = 1'b0;
            for (j = 1; j <= 28; j = j + 1)
                if ((j >> i) & 1) p = p ^ c[j];
            c[1 << i] = p;
        end
        // 3) overall parity: makes the XOR of all 29 bits = 0
        c[0] = ^c[28:1];
    end
endmodule

// -----------------------------------------------------------------------------
// DECODER: codeword (29 bits) -> corrected payload + error flags
// -----------------------------------------------------------------------------
module secded_dec (
    input  wire [28:0] c,                   // codeword read from the FIFO
    input  wire        fix_en,              // 1 = correct the bit, 0 = pass as received
    output reg  [22:0] d,                   // payload (corrected if fix_en = 1)
    output wire        single,              // 1 bit was wrong -> corrected
    output wire        uncorr               // 2 (or more) bits wrong -> NOT correctable
);
    integer j, i, k;
    reg [4:0]  syn;                         // syndrome = position of the wrong bit
    reg [28:0] cf;                          // corrected codeword
    wire       par = ^c;                    // 1 = odd number of bit errors

    always @(*) begin
        // 1) syndrome: recompute the 5 check XORs (including the check bits)
        for (i = 0; i < 5; i = i + 1) begin
            syn[i] = 1'b0;
            for (j = 1; j <= 28; j = j + 1)
                if ((j >> i) & 1) syn[i] = syn[i] ^ c[j];
        end
        // 2) flip the bit the syndrome points at (only for a single error)
        cf = c;
        for (j = 1; j <= 28; j = j + 1)
            if (par && syn == j) cf[j] = ~c[j];
        // 3) take the payload bits back out of their positions
        k = 0;
        d = 23'd0;
        for (j = 1; j <= 28; j = j + 1)
            if ((j & (j - 1)) != 0) begin
                d[k] = fix_en ? cf[j] : c[j];   // corrected, or as received
                k = k + 1;
            end
    end

    // odd errors with a syndrome that points outside the word = 3+ errors
    assign single = par & (syn <= 5'd28);
    assign uncorr = (~par & (syn != 5'd0)) | (par & (syn > 5'd28));
endmodule
