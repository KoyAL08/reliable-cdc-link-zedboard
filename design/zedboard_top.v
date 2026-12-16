// =============================================================================
// File    : zedboard_top.v      (TOP MODULE for Vivado)
// Project : Reliable Clock-Domain-Crossing Link:
//           Asynchronous FIFO + SECDED ECC + Retransmission,
//           verified by a built-in PRBS-16 (LFSR) data integrity checker
// Board   : Digilent ZedBoard, Zynq-7000 xc7z020clg484-1 (PL side only)
//
// THE REAL-LIFE PROBLEM
//   Inside every SoC, data moves between blocks that run on DIFFERENT clocks.
//   On the way it can be damaged: metastability at the clock crossing,
//   bit flips in the buffer memory (radiation / noise "soft errors"),
//   or words lost (overflow, dropped transfers). Safety-critical chips
//   (cars, aircraft, servers, space) must not just SEE these errors - they
//   must REPAIR them. This design does that, in 4 layers:
//
//   1) PREVENT : async FIFO, Gray-code pointers, 2-FF synchronizers,
//                full/empty flags              -> no CDC errors, no overflow
//   2) CORRECT : Hamming SECDED ECC on every stored word
//                                              -> 1-bit errors fixed on the spot
//   3) RECOVER : sequence numbers + NAK + replay buffer (like PCIe / ARQ)
//                                              -> lost words and 2-bit errors
//                                                 are re-sent automatically
//   4) VERIFY  : end-to-end PRBS-16 checker    -> proves the output is perfect
//
// BLOCK DIAGRAM
//
//   GCLK 100 MHz --> [ clk_gen (MMCM) ] --+--> clk_wr = 100.000 MHz
//      (pin Y9)                           +--> clk_rd =  37.037 MHz
//
//        clk_wr domain                                     clk_rd domain
//   +-------------------+  29 bit  +--------------+ 29 bit +-------------+ 16 bit +---------+
//   | link_tx           |--------->|  async FIFO  |------->| link_rx     |------->|  data_  |
//   | PRBS-16 data      |          |  16 x 29 bit |        | ECC decode  |        | checker |
//   | + seq number      |          |  Gray ptrs   |        | seq check   |        | PRBS-16 |
//   | + replay buffer   |          |  2-FF sync   |        | NAK request |        +---------+
//   | + ECC encode      |          +--------------+        +-------------+             |
//   | + fault injection |<========= ack (Gray) + nak (toggle) ========|                 |
//   +-------------------+          (back through 2-FF synchronizers)                    v
//                                                                         OLED (Pmod, JA) + LEDs
//
// SWITCHES / BUTTONS
//   SW0 sender ON            SW1 receiver ON
//   SW2 slow sender (1/8)    SW3 slow receiver (1/8)
//   SW4 LED view: down = status, up = FIFO fill bar
//   SW5 PROTECTION ON (ECC correction + resend). Down = OFF (errors pass through)
//   SW6 flip  -> lose one word          SW7 flip  -> flip 1 bit in one word
//   BTNU push -> flip 2 bits in one word
//   BTNC push -> reset
//
// LEDS (SW4 down = status view)
//   LD0 FIFO full      LD1 FIFO empty     LD2 ECC fixed a bit   LD3 a word was re-sent
//   LD4 write activity LD5 read activity  LD6 ERROR at output   LD7 PASS
// =============================================================================
`timescale 1ns/1ps

module zedboard_top #(
    parameter DEBOUNCE_N = 20,      // switch debounce: ~2^20 clocks = ~10 ms
    parameter OLED_MS    = 37037    // OLED: read-clock cycles in 1 ms (37.037 MHz)
)(
    input  wire       GCLK,         // 100 MHz oscillator, pin Y9
    input  wire       BTNC,         // centre push button = reset
    input  wire       BTNU,         // up push button = inject a 2-bit error
    input  wire [7:0] SW,           // 8 slide switches
    output wire [7:0] LD,           // 8 user LEDs
    output wire       OLED_CS,      // JA1  chip select (active low)
    output wire       OLED_SDIN,    // JA2  serial data
    output wire       OLED_SCLK,    // JA4  serial clock
    output wire       OLED_DC,      // JA7  0 = command, 1 = pixel data
    output wire       OLED_RES,     // JA8  reset (active low)
    output wire       OLED_VBATC,   // JA9  display power (0 = on)
    output wire       OLED_VDDC     // JA10 logic power   (0 = on)
);

    localparam AW   = 4;            // FIFO depth = 2^4 = 16 words
    localparam CW   = 29;           // codeword: 16 data + 6 seq + 1 epoch + 6 ECC
    localparam SEED = 16'hACE1;     // same seed for sender and checker

    // ---------------- clocks ----------------
    wire clk_wr, clk_rd, locked;
    clk_gen u_clk (
        .clk_in_100(GCLK),
        .rst       (1'b0),          // MMCM keeps running (BTNC resets only the logic)
        .clk_wr    (clk_wr),        // 100.000 MHz
        .clk_rd    (clk_rd),        //  37.037 MHz
        .locked    (locked)
    );

    // ---------------- resets: async assert, sync release ----------------
    wire arst_n = locked & ~BTNC;
    wire wrst_n, rrst_n;
    rst_sync u_rst_w (.clk(clk_wr), .arst_n(arst_n), .rst_n(wrst_n));
    rst_sync u_rst_r (.clk(clk_rd), .arst_n(arst_n), .rst_n(rrst_n));

    // ---------------- switches into the clock domain that uses them ----------------
    wire [4:0] sw_w;                // write domain: {BTNU, SW7, SW6, SW2, SW0}
    wire [2:0] sw_r;                // read domain : {SW5, SW3, SW1}
    sync_2ff #(.WIDTH(5)) u_sw_w (.clk(clk_wr), .rst_n(wrst_n),
                                  .d({BTNU, SW[7], SW[6], SW[2], SW[0]}), .q(sw_w));
    sync_2ff #(.WIDTH(3)) u_sw_r (.clk(clk_rd), .rst_n(rrst_n),
                                  .d({SW[5], SW[3], SW[1]}),             .q(sw_r));
    wire protect = sw_r[2];         // SW5

    // ---------------- sender ----------------
    wire          winc, rinc, wfull, rempty, wr_hb;
    wire [CW-1:0] wcode, rcode;
    wire [AW:0]   rcount;
    wire [5:0]    ack_gray;         // receiver -> sender (crosses clocks)
    wire          nak_tgl;          // receiver -> sender (crosses clocks)

    link_tx #(.SEED(SEED), .DEBOUNCE_N(DEBOUNCE_N)) u_tx (
        .clk      (clk_wr),
        .rst_n    (wrst_n),
        .en       (sw_w[0]),        // SW0
        .slow     (sw_w[1]),        // SW2
        .sw_drop  (sw_w[2]),        // SW6
        .sw_flip  (sw_w[3]),        // SW7
        .btn_dbl  (sw_w[4]),        // BTNU
        .wfull    (wfull),
        .ack_gray (ack_gray),
        .nak_tgl  (nak_tgl),
        .winc     (winc),
        .wcode    (wcode),
        .heartbeat(wr_hb)
    );

    // ---------------- asynchronous FIFO ----------------
    async_fifo #(.DATA_WIDTH(CW), .ADDR_WIDTH(AW)) u_fifo (
        .wclk(clk_wr), .wrst_n(wrst_n), .winc(winc), .wdata(wcode),
        .wfull(wfull), .wcount(),
        .rclk(clk_rd), .rrst_n(rrst_n), .rinc(rinc), .rdata(rcode),
        .rempty(rempty), .rcount(rcount)
    );

    // ---------------- receiver ----------------
    wire        dvld, chk_ready, fixed_flag, retry_flag;
    wire [15:0] ddata, fix_cnt, retry_cnt;

    link_rx u_rx (
        .clk       (clk_rd),
        .rst_n     (rrst_n),
        .en        (sw_r[0]),       // SW1
        .slow      (sw_r[1]),       // SW3
        .protect   (protect),       // SW5
        .rempty    (rempty),
        .rcode     (rcode),
        .chk_ready (chk_ready),
        .rinc      (rinc),
        .dvld      (dvld),
        .ddata     (ddata),
        .ack_gray  (ack_gray),
        .nak_tgl   (nak_tgl),
        .fix_cnt   (fix_cnt),
        .retry_cnt (retry_cnt),
        .fixed_flag(fixed_flag),
        .retry_flag(retry_flag)
    );

    // ---------------- end-to-end checker ----------------
    wire        data_err, lost_err, pass, rd_hb;
    wire [15:0] err_words;

    data_checker #(.SEED(SEED)) u_chk (
        .clk      (clk_rd),
        .rst_n    (rrst_n),
        .vld      (dvld),
        .data     (ddata),
        .ready    (chk_ready),
        .data_err (data_err),
        .lost_err (lost_err),
        .err_words(err_words),
        .words_ok (),
        .pass     (pass),
        .heartbeat(rd_hb)
    );

    // ---------------- Pmod OLED on JA ----------------
    // The OLED has its own reset (only clocks-locked), so BTNC does not
    // restart the display - it keeps showing the new (zeroed) numbers.
    wire orst_n;
    rst_sync u_rst_o (.clk(clk_rd), .arst_n(locked), .rst_n(orst_n));

    oled_ctrl #(.MS_CYCLES(OLED_MS)) u_oled (
        .clk       (clk_rd),
        .rst_n     (orst_n),
        .fill      (rcount),
        .prot      (protect),
        .fix_cnt   (fix_cnt),
        .retry_cnt (retry_cnt),
        .err_cnt   (err_words),
        .any_err   (data_err | lost_err),
        .pass      (pass),
        .oled_cs   (OLED_CS),
        .oled_sdin (OLED_SDIN),
        .oled_sclk (OLED_SCLK),
        .oled_dc   (OLED_DC),
        .oled_res  (OLED_RES),
        .oled_vbatc(OLED_VBATC),
        .oled_vddc (OLED_VDDC)
    );

    // ---------------- LEDs ----------------
    // These signals come from two clock domains; LEDs are slow, so no
    // synchronizing is needed for a human to look at them.
    wire [7:0] view_status = { pass, data_err | lost_err, rd_hb, wr_hb,
                               retry_flag, fixed_flag, rempty, wfull };
    wire [7:0] view_fill;           // bar graph: one LED per 2 words
    genvar g;
    generate
        for (g = 0; g < 8; g = g + 1) begin : g_bar
            assign view_fill[g] = (rcount > 2*g);
        end
    endgenerate

    assign LD = SW[4] ? view_fill : view_status;

endmodule
