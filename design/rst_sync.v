// =============================================================================
// File    : rst_sync.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : RESET SYNCHRONIZER - "asynchronous assert, synchronous release"
//
// WHY
//   Reset going ON  : can happen any time (no clock needed) -> safe.
//   Reset going OFF : if it is released close to a clock edge, some flops
//                     may leave reset in this cycle and some in the next
//                     (reset recovery/removal violation) -> bad start state.
//   So reset turns ON immediately, but turns OFF only after passing through
//   2 flops clocked by THIS domain's clock. One copy per clock domain.
//
//   arst_n --+--------------+
//            |              |(async clear)
//   1'b1 --> [FF0] --> [FF1] --> rst_n
//             clk       clk
// =============================================================================
`timescale 1ns/1ps

module rst_sync (
    input  wire clk,            // clock of the domain that uses this reset
    input  wire arst_n,         // raw asynchronous reset, active low
    output wire rst_n           // clean reset for this domain, active low
);

    (* ASYNC_REG = "TRUE" *) reg [1:0] sr;    // 2-stage shift register

    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) sr <= 2'b00;             // reset ON: immediately
        else         sr <= {sr[0], 1'b1};     // reset OFF: a '1' shifts in over 2 clocks
    end

    assign rst_n = sr[1];

endmodule
