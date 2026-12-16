// =============================================================================
// File    : prbs16_next.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : "NEXT STATE" of a 16-bit LFSR (pure combinational logic, no clock)
//
// WHAT IS AN LFSR? (Linear Feedback Shift Register)
//   A shift register whose new input bit is the XOR of a few of its own bits
//   (the "taps"). With the right taps it walks through ALL 2^16 - 1 = 65535
//   non-zero values before repeating. The values look random, but they are
//   100% predictable if you know the starting value (the "seed").
//   That is why it is called PRBS = Pseudo-Random Binary Sequence.
//
// POLYNOMIAL USED:  x^16 + x^14 + x^13 + x^11 + 1   (a "maximal-length" one)
//   taps = bit 16, 14, 13, 11  ->  in Verilog index (0..15): 15, 13, 12, 10
//
//   one shift step:
//        new_bit = s[15] ^ s[13] ^ s[12] ^ s[10]
//        s       = { s[14:0], new_bit }            // shift left, put new bit in
//
//      bit: 15  14  13  12  11  10   9 ...  1   0
//          [  ][  ][  ][  ][  ][  ][  ]...[  ][  ]  <-- every bit moves 1 left
//           |       |   |       |                ^
//           +-------XOR-XOR-----XOR--------------+  new bit enters at bit 0
//
// WHY 16 STEPS PER WORD? (parameter STEPS)
//   If we shift only 1 step per word, the next word is just the old word
//   shifted by one place -- 15 of 16 bits are the same. Not a good test.
//   So we do 16 shift steps per clock: every word gets 16 FRESH random bits.
//   The "for" loop below is NOT a loop in hardware: synthesis unrolls it into
//   a small network of XOR gates, so it still takes just 1 clock cycle.
//   (16 and 65535 have no common factor, so the period is still 65535 words.)
//
// THE ALL-ZERO TRAP
//   If the register is ever 0000, XOR of zeros = 0 -> it stays 0 forever.
//   So the seed must NEVER be zero.
// =============================================================================
`timescale 1ns/1ps

module prbs16_next #(
    parameter STEPS = 16                // shift steps done in one clock
)(
    input  wire [15:0] cur,             // present value
    output reg  [15:0] nxt              // value after STEPS shifts
);

    reg [15:0] s;                       // temporary variable (not a flip-flop)
    integer    k;

    always @(*) begin
        s = cur;
        for (k = 0; k < STEPS; k = k + 1)
            s = { s[14:0], (s[15] ^ s[13] ^ s[12] ^ s[10]) };
        nxt = s;
    end

endmodule
