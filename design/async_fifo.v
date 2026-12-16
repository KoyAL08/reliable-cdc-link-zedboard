// =============================================================================
// File    : async_fifo.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : TOP of the asynchronous (dual-clock) FIFO. Only connects blocks.
//
//   WRITE SIDE (wclk)                               READ SIDE (rclk)
//   +-------------+   wptr (Gray)    +--------+   +-------------+
//   |  wptr_full  |----------------->| sync   |-->| rptr_empty  |
//   |  (wfull)    |                  | 2-FF   |   |  (rempty)   |
//   |             |    +--------+    +--------+   |             |
//   |             |<---| sync   |<----------------|             |
//   +-------------+    | 2-FF   |   rptr (Gray)   +-------------+
//         | waddr      +--------+                        | raddr
//         v                                              v
//   +------------------------------------------------------------+
//   |               fifo_mem  (dual-port RAM 16 x W)             |
//   +------------------------------------------------------------+
//
// HOW TO USE
//   Write : put data on wdata, make winc=1 for one wclk cycle, only if !wfull
//   Read  : if !rempty, rdata ALREADY shows the oldest word (first-word
//           fall-through). Make rinc=1 for one rclk cycle to remove it.
//   Safety: winc while full, or rinc while empty, is simply ignored.
//
// Reference: C. E. Cummings, "Simulation and Synthesis Techniques for
//            Asynchronous FIFO Design", SNUG 2002.
// =============================================================================
`timescale 1ns/1ps

module async_fifo #(
    parameter DATA_WIDTH = 8,                 // bits per word
    parameter ADDR_WIDTH = 4                  // depth = 2^ADDR_WIDTH (16)
)(
    // ---------------- write clock domain ----------------
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  winc,        // write request
    input  wire [DATA_WIDTH-1:0] wdata,       // data to write
    output wire                  wfull,       // FIFO full
    output wire [ADDR_WIDTH:0]   wcount,      // fill level (writer's view)
    // ---------------- read clock domain -----------------
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rinc,        // read (pop) request
    output wire [DATA_WIDTH-1:0] rdata,       // oldest word
    output wire                  rempty,      // FIFO empty
    output wire [ADDR_WIDTH:0]   rcount       // fill level (reader's view)
);

    // Internal wires
    wire [ADDR_WIDTH-1:0] waddr, raddr;       // RAM addresses
    wire [ADDR_WIDTH:0]   wptr,  rptr;        // Gray pointers (lap bit + address)
    wire [ADDR_WIDTH:0]   wq2_rptr;           // read pointer synced into wclk
    wire [ADDR_WIDTH:0]   rq2_wptr;           // write pointer synced into rclk

    // 1) Read pointer -> write domain (needed for FULL)
    sync_2ff #(.WIDTH(ADDR_WIDTH+1)) u_sync_r2w (
        .clk(wclk), .rst_n(wrst_n), .d(rptr), .q(wq2_rptr)
    );

    // 2) Write pointer -> read domain (needed for EMPTY)
    sync_2ff #(.WIDTH(ADDR_WIDTH+1)) u_sync_w2r (
        .clk(rclk), .rst_n(rrst_n), .d(wptr), .q(rq2_wptr)
    );

    // 3) Memory. Write only when requested AND not full.
    fifo_mem #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) u_mem (
        .wclk (wclk),
        .wen  (winc & ~wfull),
        .waddr(waddr),
        .wdata(wdata),
        .raddr(raddr),
        .rdata(rdata)
    );

    // 4) Write pointer and full flag
    wptr_full #(.ADDR_WIDTH(ADDR_WIDTH)) u_wptr_full (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wq2_rptr(wq2_rptr),
        .wfull(wfull), .waddr(waddr), .wptr(wptr), .wcount(wcount)
    );

    // 5) Read pointer and empty flag
    rptr_empty #(.ADDR_WIDTH(ADDR_WIDTH)) u_rptr_empty (
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rq2_wptr(rq2_wptr),
        .rempty(rempty), .raddr(raddr), .rptr(rptr), .rcount(rcount)
    );

endmodule
