// =============================================================================
// File    : wptr_full.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : WRITE POINTER + FULL FLAG  (everything here runs on wclk)
//
// TWO FORMS OF THE SAME POINTER
//   wbin : normal binary counter -> lower bits used as RAM write address
//   wptr : Gray-code copy        -> sent to the read side (1 bit changes/step)
//
// WHY ONE EXTRA BIT (ADDR_WIDTH+1 bits)
//   16 locations need 4 address bits. We use 5 bits.
//   The extra top bit flips every time the pointer goes once around the RAM
//   ("one lap"). Then:
//     same address, same lap      -> FIFO is EMPTY
//     same address, different lap -> FIFO is FULL (writer is 1 lap ahead)
//
// FULL CHECK IN GRAY CODE
//   In Gray code, "one lap ahead" means: the TOP TWO bits are opposite and
//   all other bits are equal. So:
//      full = (wgray_next == { ~rptr_sync[4:3], rptr_sync[2:0] })
//   (A common mistake is to invert only the top bit -- that is WRONG for Gray.)
//
// WHY THE FLAG IS SAFE EVEN THOUGH IT IS "LATE"
//   The read pointer we see is 2-3 wclk cycles OLD (it went through a
//   synchronizer). An old read pointer means the reader has actually read
//   MORE than we think. So we may say "full" a little early, but NEVER
//   "not full" when it is really full. => overflow is impossible.
// =============================================================================
`timescale 1ns/1ps

module wptr_full #(
    parameter ADDR_WIDTH = 4
)(
    input  wire                  wclk,            // write clock
    input  wire                  wrst_n,          // write-domain reset, active low
    input  wire                  winc,            // write request from user
    input  wire [ADDR_WIDTH:0]   wq2_rptr,        // read pointer (Gray) after 2-FF sync
    output reg                   wfull,           // 1 = FIFO full, do not write
    output wire [ADDR_WIDTH-1:0] waddr,           // RAM write address
    output reg  [ADDR_WIDTH:0]   wptr,            // Gray write pointer -> read side
    output wire [ADDR_WIDTH:0]   wcount           // how many words inside (writer's view)
);

    reg  [ADDR_WIDTH:0] wbin;                     // binary write pointer (register)
    wire [ADDR_WIDTH:0] wbin_next;                // binary pointer for next cycle
    wire [ADDR_WIDTH:0] wgray_next;               // Gray pointer for next cycle
    wire                wfull_next;               // full flag for next cycle

    // Move forward by 1 only if user wants to write AND FIFO is not full.
    // (winc & ~wfull) is 1 or 0, padded with zeros to the pointer width.
    assign wbin_next  = wbin + {{ADDR_WIDTH{1'b0}}, (winc & ~wfull)};

    // Binary -> Gray conversion: gray = bin XOR (bin shifted right by 1)
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    // RAM address = lower ADDR_WIDTH bits of the binary pointer (no lap bit)
    assign waddr      = wbin[ADDR_WIDTH-1:0];

    // FULL: top two bits opposite, rest equal (see header)
    assign wfull_next = (wgray_next == {~wq2_rptr[ADDR_WIDTH:ADDR_WIDTH-1],
                                         wq2_rptr[ADDR_WIDTH-2:0]});

    // Registers
    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin  <= {(ADDR_WIDTH+1){1'b0}};      // start at 0
            wptr  <= {(ADDR_WIDTH+1){1'b0}};
            wfull <= 1'b0;                        // empty FIFO is not full
        end else begin
            wbin  <= wbin_next;
            wptr  <= wgray_next;                  // REGISTERED Gray output -> glitch free
            wfull <= wfull_next;
        end
    end

    // ---------------- Optional: word count (writer's view) ----------------
    // Convert the synced Gray read pointer back to binary, then subtract.
    // Gray -> binary: top bit same; each lower bit = (binary bit above) XOR (gray bit)
    reg [ADDR_WIDTH:0] rbin_sync;
    integer i;
    always @(*) begin
        rbin_sync[ADDR_WIDTH] = wq2_rptr[ADDR_WIDTH];
        for (i = ADDR_WIDTH-1; i >= 0; i = i - 1)
            rbin_sync[i] = rbin_sync[i+1] ^ wq2_rptr[i];
    end
    assign wcount = wbin - rbin_sync;             // words written - words read

endmodule
