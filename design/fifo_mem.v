// =============================================================================
// File    : fifo_mem.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : The storage of the FIFO - a small DUAL-PORT RAM
//
// WHAT IT DOES
//   * Write port works on wclk  : if wen=1, store wdata at address waddr.
//   * Read  port is combinational: rdata always shows mem[raddr].
//
// WHY THE DATA ITSELF NEEDS NO SYNCHRONIZER
//   The writer only writes into a location that the reader is NOT using
//   (the FIFO is not full). The reader only reads a location AFTER the
//   write pointer (synchronized) says the data is there. By that time the
//   data in the RAM has been stable for many clock cycles.
//   So only the POINTERS cross clock domains, not the data.
//
// WHAT VIVADO BUILDS
//   Asynchronous read + small size => DISTRIBUTED RAM (built from LUTs,
//   "LUTRAM"). For 16 x 16 bits this is only a few LUTs.
//
// FIRST-WORD FALL-THROUGH (FWFT)
//   Because the read is combinational, as soon as the FIFO is not empty the
//   oldest word is already visible on rdata. rinc just "pops" it.
// =============================================================================
`timescale 1ns/1ps

module fifo_mem #(
    parameter DATA_WIDTH = 8,                     // bits per word
    parameter ADDR_WIDTH = 4                      // address bits -> 2^4 = 16 words
)(
    // ---------------- write port (write clock domain) ----------------
    input  wire                  wclk,            // write clock
    input  wire                  wen,             // write enable (1 = store this cycle)
    input  wire [ADDR_WIDTH-1:0] waddr,           // where to write
    input  wire [DATA_WIDTH-1:0] wdata,           // what to write
    // ---------------- read port (address from read clock domain) -----
    input  wire [ADDR_WIDTH-1:0] raddr,           // where to read
    output wire [DATA_WIDTH-1:0] rdata            // the word stored at raddr
);

    localparam DEPTH = 1 << ADDR_WIDTH;           // number of words = 2^ADDR_WIDTH

    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];         // the memory array itself

    // Write: synchronous to wclk
    always @(posedge wclk) begin
        if (wen)                                  // only when a real write happens
            mem[waddr] <= wdata;
    end

    // Read: asynchronous (no clock) -> first-word fall-through
    assign rdata = mem[raddr];

endmodule
