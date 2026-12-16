// =============================================================================
// File    : rptr_empty.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : READ POINTER + EMPTY FLAG  (everything here runs on rclk)
//
// This is the mirror image of wptr_full.v.
//
// EMPTY CHECK
//   The FIFO is empty when the read pointer has caught up with the write
//   pointer: ALL bits equal (same address AND same lap).
//      empty = (rgray_next == wptr_sync)
//
// WHY THE FLAG IS SAFE
//   The write pointer we see is a few rclk cycles OLD. The writer has
//   actually written MORE than we think. So we may say "empty" a little
//   longer than needed, but NEVER "not empty" when it really is empty.
//   => underflow (reading garbage) is impossible.
//
// After reset rempty = 1 (nothing to read).
// =============================================================================
`timescale 1ns/1ps

module rptr_empty #(
    parameter ADDR_WIDTH = 4
)(
    input  wire                  rclk,            // read clock
    input  wire                  rrst_n,          // read-domain reset, active low
    input  wire                  rinc,            // read (pop) request from user
    input  wire [ADDR_WIDTH:0]   rq2_wptr,        // write pointer (Gray) after 2-FF sync
    output reg                   rempty,          // 1 = FIFO empty, nothing to read
    output wire [ADDR_WIDTH-1:0] raddr,           // RAM read address
    output reg  [ADDR_WIDTH:0]   rptr,            // Gray read pointer -> write side
    output wire [ADDR_WIDTH:0]   rcount           // how many words inside (reader's view)
);

    reg  [ADDR_WIDTH:0] rbin;                     // binary read pointer
    wire [ADDR_WIDTH:0] rbin_next;
    wire [ADDR_WIDTH:0] rgray_next;
    wire                rempty_next;

    // Advance only if user wants to read AND FIFO is not empty
    assign rbin_next   = rbin + {{ADDR_WIDTH{1'b0}}, (rinc & ~rempty)};

    // Binary -> Gray
    assign rgray_next  = (rbin_next >> 1) ^ rbin_next;

    // RAM read address (lower bits, no lap bit)
    assign raddr       = rbin[ADDR_WIDTH-1:0];

    // EMPTY: every bit equal
    assign rempty_next = (rgray_next == rq2_wptr);

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rbin   <= {(ADDR_WIDTH+1){1'b0}};
            rptr   <= {(ADDR_WIDTH+1){1'b0}};
            rempty <= 1'b1;                       // empty after reset
        end else begin
            rbin   <= rbin_next;
            rptr   <= rgray_next;                 // registered Gray -> glitch free
            rempty <= rempty_next;
        end
    end

    // ---------------- Optional: word count (reader's view) ----------------
    reg [ADDR_WIDTH:0] wbin_sync;                 // synced write pointer in binary
    integer i;
    always @(*) begin
        wbin_sync[ADDR_WIDTH] = rq2_wptr[ADDR_WIDTH];
        for (i = ADDR_WIDTH-1; i >= 0; i = i - 1)
            wbin_sync[i] = wbin_sync[i+1] ^ rq2_wptr[i];
    end
    assign rcount = wbin_sync - rbin;

endmodule
