// =============================================================================
// File    : sync_2ff.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : 2 flip-flop SYNCHRONIZER
//
// WHAT IT DOES (simple words)
//   A signal comes from ANOTHER clock domain. We do not know when it changes.
//   If it changes exactly at our clock edge, flip-flop #1 can go METASTABLE
//   (output stuck between 0 and 1 for a short time).
//   Flip-flop #2 waits one full clock period. By then flip-flop #1 has almost
//   surely settled to a clean 0 or 1. So the output of flip-flop #2 is safe.
//
//         d (from other clock) --> [FF1 "meta"] --> [FF2 "sync"] --> q (safe)
//                                      ^                ^
//                                     clk              clk
//
// WHY IT IS OK FOR A MULTI-BIT BUS HERE
//   We only send GRAY-CODED pointers through this. In Gray code only ONE bit
//   changes at a time, so we either get the old value or the new value.
//   Never a wrong mixed value.
//   (Do NOT use this for a normal binary bus!)
//
// ASYNC_REG = "TRUE"
//   Tells Vivado: (1) these are synchronizer flops, place them next to each
//   other to give the most settling time, (2) report_cdc should treat them
//   as a synchronizer.
// =============================================================================
`timescale 1ns/1ps                        // time unit 1 ns, precision 1 ps (for simulation)

module sync_2ff #(
    parameter WIDTH = 5                   // number of bits to synchronize
)(
    input  wire             clk,          // clock of the RECEIVING (destination) domain
    input  wire             rst_n,        // active-low reset of the destination domain
    input  wire [WIDTH-1:0] d,            // input coming from the other clock domain
    output wire [WIDTH-1:0] q             // synchronized output, safe to use here
);

    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] meta;   // stage 1: may go metastable
    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] sync;   // stage 2: clean, settled value

    // Asynchronous reset (reacts to rst_n immediately), else shift on clk edge
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            meta <= {WIDTH{1'b0}};        // clear both stages in reset
            sync <= {WIDTH{1'b0}};
        end else begin
            meta <= d;                    // 1st flop samples the outside signal
            sync <= meta;                 // 2nd flop samples the 1st flop
        end
    end

    assign q = sync;                      // only the 2nd stage is used outside

endmodule
