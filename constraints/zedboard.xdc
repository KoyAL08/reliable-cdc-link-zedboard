## =============================================================================
## zedboard.xdc -- pins + timing constraints
## Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
## Board   : Digilent ZedBoard, part xc7z020clg484-1
##
## WHAT AN XDC FILE DOES
##   PACKAGE_PIN : which physical FPGA pin each top-level port uses
##   IOSTANDARD  : the voltage standard of that pin (here LVCMOS33 = 3.3 V)
##   timing      : clock frequency + rules for paths between the two clocks
## =============================================================================

## ---------------- 100 MHz clock (oscillator on the board) --------------------
set_property -dict { PACKAGE_PIN Y9   IOSTANDARD LVCMOS33 } [get_ports GCLK]
create_clock -name sys_clk -period 10.000 [get_ports GCLK]

## ---------------- Push buttons ------------------------------------------------
## BTNC (centre) = reset          BTNU (up) = inject a 2-bit error
set_property -dict { PACKAGE_PIN P16  IOSTANDARD LVCMOS33 } [get_ports BTNC]
set_property -dict { PACKAGE_PIN T18  IOSTANDARD LVCMOS33 } [get_ports BTNU]

## ---------------- Slide switches ---------------------------------------------
## SW0 sender ON  SW1 receiver ON  SW2 slow sender  SW3 slow receiver
## SW4 LED view  SW5 PROTECTION ON  SW6 lose one word  SW7 flip one bit
set_property -dict { PACKAGE_PIN F22  IOSTANDARD LVCMOS33 } [get_ports {SW[0]}]
set_property -dict { PACKAGE_PIN G22  IOSTANDARD LVCMOS33 } [get_ports {SW[1]}]
set_property -dict { PACKAGE_PIN H22  IOSTANDARD LVCMOS33 } [get_ports {SW[2]}]
set_property -dict { PACKAGE_PIN F21  IOSTANDARD LVCMOS33 } [get_ports {SW[3]}]
set_property -dict { PACKAGE_PIN H19  IOSTANDARD LVCMOS33 } [get_ports {SW[4]}]
set_property -dict { PACKAGE_PIN H18  IOSTANDARD LVCMOS33 } [get_ports {SW[5]}]
set_property -dict { PACKAGE_PIN H17  IOSTANDARD LVCMOS33 } [get_ports {SW[6]}]
set_property -dict { PACKAGE_PIN M15  IOSTANDARD LVCMOS33 } [get_ports {SW[7]}]

## ---------------- User LEDs ---------------------------------------------------
## LD0 full  LD1 empty  LD2 ECC fixed  LD3 word re-sent
## LD4 write blink  LD5 read blink  LD6 ERROR at output  LD7 PASS
set_property -dict { PACKAGE_PIN T22  IOSTANDARD LVCMOS33 } [get_ports {LD[0]}]
set_property -dict { PACKAGE_PIN T21  IOSTANDARD LVCMOS33 } [get_ports {LD[1]}]
set_property -dict { PACKAGE_PIN U22  IOSTANDARD LVCMOS33 } [get_ports {LD[2]}]
set_property -dict { PACKAGE_PIN U21  IOSTANDARD LVCMOS33 } [get_ports {LD[3]}]
set_property -dict { PACKAGE_PIN V22  IOSTANDARD LVCMOS33 } [get_ports {LD[4]}]
set_property -dict { PACKAGE_PIN W22  IOSTANDARD LVCMOS33 } [get_ports {LD[5]}]
set_property -dict { PACKAGE_PIN U19  IOSTANDARD LVCMOS33 } [get_ports {LD[6]}]
set_property -dict { PACKAGE_PIN U14  IOSTANDARD LVCMOS33 } [get_ports {LD[7]}]

## ---------------- Pmod OLED (128x32 display) on connector JA ---------------
## Plug the Pmod into JA (top-right) with its pin 1 on JA1; GND/VCC must match.
## Pmod pin: 1=CS  2=SDIN  3=NC  4=SCLK  7=D/C  8=RES  9=VBATC  10=VDDC
set_property -dict { PACKAGE_PIN Y11  IOSTANDARD LVCMOS33 } [get_ports OLED_CS]
set_property -dict { PACKAGE_PIN AA11 IOSTANDARD LVCMOS33 } [get_ports OLED_SDIN]
set_property -dict { PACKAGE_PIN AA9  IOSTANDARD LVCMOS33 } [get_ports OLED_SCLK]
set_property -dict { PACKAGE_PIN AB11 IOSTANDARD LVCMOS33 } [get_ports OLED_DC]
set_property -dict { PACKAGE_PIN AB10 IOSTANDARD LVCMOS33 } [get_ports OLED_RES]
set_property -dict { PACKAGE_PIN AB9  IOSTANDARD LVCMOS33 } [get_ports OLED_VBATC]
set_property -dict { PACKAGE_PIN AA8  IOSTANDARD LVCMOS33 } [get_ports OLED_VDDC]

## ---------------- Clock domain crossing (CDC) timing --------------------------
## Vivado makes the two MMCM clocks (100 MHz and 37.037 MHz) by itself.
## Paths between them: keep delay under 10 ns (one fast-clock period) so all
## bits of a Gray pointer arrive together. -datapath_only = ignore clock skew.
## This covers both directions: FIFO pointers AND the ack / nak signals that
## the receiver sends back to the sender.
set clk_wr [get_clocks -of_objects [get_pins u_clk/u_mmcm/CLKOUT0]]
set clk_rd [get_clocks -of_objects [get_pins u_clk/u_mmcm/CLKOUT1]]
set_max_delay -datapath_only -from $clk_wr -to $clk_rd 10.000
set_max_delay -datapath_only -from $clk_rd -to $clk_wr 10.000

## Switches/button are slow human inputs, synchronized in the Verilog.
set_false_path -from [get_ports {SW[*] BTNC BTNU}]
## LEDs and OLED pins: nanosecond timing does not matter (OLED SPI is slow).
set_false_path -to   [get_ports {LD[*] OLED_*}]
