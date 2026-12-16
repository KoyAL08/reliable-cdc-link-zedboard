// =============================================================================
// File    : clk_gen.v
// Project : Data Integrity Checker using Asynchronous FIFO (ZedBoard)
// Purpose : CLOCK GENERATOR - makes 2 different clocks from the 100 MHz GCLK
//
// MMCM = Mixed-Mode Clock Manager (a clock block inside Xilinx 7-series FPGAs)
//   Input 100 MHz  x 10  -> VCO = 1000 MHz  (VCO must be 600-1200 MHz)
//   CLKOUT0 = 1000 / 10  = 100.000 MHz  -> write clock
//   CLKOUT1 = 1000 / 27  =  37.037 MHz  -> read clock
//
// 100 : 37.037 = 27 : 10 -> the clock edges keep sliding against each other,
// so they behave like two unrelated (asynchronous) clocks.
//
// BUFG = global clock buffer: drives a clock to all flops with low skew.
// We use the MMCME2_BASE primitive directly (no Clocking Wizard IP needed).
// (Clocking Wizard in the IP Catalog would generate the same thing.)
// =============================================================================
`timescale 1ns/1ps

module clk_gen (
    input  wire clk_in_100,     // 100 MHz from pin Y9
    input  wire rst,            // active-high reset of the MMCM
    output wire clk_wr,         // 100.000 MHz
    output wire clk_rd,         //  37.037 MHz
    output wire locked          // 1 = output clocks are stable
);

    wire clkfb;                 // feedback clock (MMCM output back to its input)
    wire clk0_unbuf, clk1_unbuf;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.000),   // input period in ns (100 MHz)
        .DIVCLK_DIVIDE    (1),        // input divider
        .CLKFBOUT_MULT_F  (10.000),   // multiplier -> VCO 1000 MHz
        .CLKOUT0_DIVIDE_F (10.000),   // 1000/10 = 100 MHz
        .CLKOUT1_DIVIDE   (27),       // 1000/27 = 37.037 MHz
        .STARTUP_WAIT     ("FALSE")
    ) u_mmcm (
        .CLKIN1   (clk_in_100),
        .CLKFBIN  (clkfb),
        .CLKFBOUT (clkfb),
        .CLKOUT0  (clk0_unbuf),
        .CLKOUT1  (clk1_unbuf),
        .CLKOUT0B (), .CLKOUT1B (), .CLKOUT2 (), .CLKOUT2B (),   // unused outputs
        .CLKOUT3  (), .CLKOUT3B (), .CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
        .CLKFBOUTB(),
        .LOCKED   (locked),
        .PWRDWN   (1'b0),
        .RST      (rst)
    );

    BUFG u_bufg_wr (.I(clk0_unbuf), .O(clk_wr));   // global buffer, write clock
    BUFG u_bufg_rd (.I(clk1_unbuf), .O(clk_rd));   // global buffer, read clock

endmodule
