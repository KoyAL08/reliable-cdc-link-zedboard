# Reliable Clock-Domain-Crossing Link on ZedBoard

**Asynchronous FIFO + Hamming SECDED ECC + NAK/Replay Retransmission + PRBS-16 Data Integrity Checker**

![Verilog](https://img.shields.io/badge/HDL-Verilog-blue)
![FPGA](https://img.shields.io/badge/FPGA-Zynq--7000%20xc7z020-orange)
![Tool](https://img.shields.io/badge/Tool-Xilinx%20Vivado-red)
![Board](https://img.shields.io/badge/Board-ZedBoard-green)

A self-testing hardware link that moves data safely between two unrelated clock domains
(**100 MHz → 37.037 MHz**) on a Xilinx Zynq-7000 FPGA. It **prevents** clock-crossing errors,
**corrects** single-bit memory errors, **recovers** lost or badly corrupted words by retransmission,
and **verifies** the delivered data end-to-end with a built-in PRBS checker. Faults are injected live
from the board's switches, and the results are shown on a Pmod OLED display.

---

## Why this matters

Inside every System-on-Chip, blocks run on different clocks. Data crossing between them can suffer
**metastability**, **soft errors** (bits flipped in memory by radiation or noise) and **lost words**.
Safety-critical systems (automotive ISO 26262, aerospace, servers) must **repair** these errors, not just
detect them. This project combines the standard industry techniques for that into one working design.

| Layer | Technique | Handles |
|---|---|---|
| 1. Prevent | Asynchronous FIFO: Gray-code pointers, 2-FF synchronizers, full/empty flags | Metastability, overflow, underflow |
| 2. Correct | Hamming **SECDED** ECC (23-bit payload → 29-bit codeword) | Corrects every 1-bit error, detects 2-bit errors |
| 3. Recover | Sequence numbers + **NAK** + 32-word replay buffer (go-back-N, as in PCIe) | Lost words and uncorrectable words |
| 4. Verify | **PRBS-16** LFSR checker (x¹⁶+x¹⁴+x¹³+x¹¹+1) | Proves the delivered data is error-free |

---

## Architecture

![System pin-out diagram](docs/images/system_pinout.png)

Each word in the FIFO is **29 bits**: `epoch (1) | sequence number (6) | data (16) | ECC (6)`.

- **Sender (`link_tx.v`, 100 MHz):** a PRBS-16 LFSR makes the test data; a sequence number and epoch bit are
  added, a copy is saved in the replay buffer, and the SECDED encoder adds 6 check bits.
- **Asynchronous FIFO (16 × 29):** carries the words safely across the clock boundary.
- **Receiver (`link_rx.v`, 37.037 MHz):** the SECDED decoder fixes 1-bit errors; a sequence gap or an
  uncorrectable word triggers a **NAK**; the sender rewinds and replays from its buffer. ACK (Gray-coded)
  and NAK (toggle) travel back through 2-FF synchronizers.
- **Checker (`data_checker.v`):** an identical LFSR predicts every word and classifies the output as
  good, corrupted or lost. PASS is shown after 2²⁰ error-free words.

### Gate-level view

![Gate-level view](docs/images/gate_level.png)

---

## Results (Vivado, xc7z020clg484-1, post-implementation)

| Resource | Used | Available | Utilization |
|---|---|---|---|
| LUT | 500 | 53,200 | 0.94 % |
| LUTRAM | 32 | 17,400 | 0.18 % |
| Flip-flops | 487 | 106,400 | 0.46 % |
| Block RAM | 0.5 | 140 | 0.36 % |
| I/O | 26 | 200 | 13 % |
| MMCM | 1 | 4 | 25 % |

| Timing / power | Value |
|---|---|
| Worst negative slack (WNS) | **0.987 ns** (all constraints met) |
| Worst hold slack (WHS) | 0.098 ns |
| Total on-chip power | **0.224 W** (0.116 W dynamic, 0.108 W static) |

<p>
<img src="docs/images/utilization.png" width="48%"> <img src="docs/images/timing_summary.png" width="48%">
</p>
<img src="docs/images/power_report.png" width="60%">

### LUT optimization

Hardware sharing reduced the design from **968 LUTs to 448 LUTs** with identical behaviour; the saved area was
then used to add ECC and retransmission, giving a final design of **500 LUTs** (about 48 % below the original).
The original and intermediate figures are post-synthesis estimates; the final figure is from Vivado.

1. One **sequential** binary-to-BCD converter instead of three combinational ones (biggest saving)
2. 5-bit character codes instead of 8-bit ASCII
3. OLED font ROM moved into an unused **Block RAM**
4. One shared 1 ms timer for all OLED delays
5. Only one LFSR block in the sender (a lost word is made by holding the write, not by a second XOR network)
6. Only one LFSR block in the checker (re-aligns with one extra clock instead of a second XOR network)
7. One shared prescaler for both switch debouncers and the slow-mode timing

Details: [`docs/LUT_OPTIMIZATION.txt`](docs/LUT_OPTIMIZATION.txt)

---

## Verification

Six self-checking testbenches (each prints PASS/FAIL):

| Testbench | What it checks |
|---|---|
| `tb_prbs16` | LFSR is maximal length (65,535 states) |
| `tb_secded` | Every 1-bit error is corrected and every 2-bit error is detected |
| `tb_async_fifo` | Tens of thousands of words across both clocks at different speeds, 0 errors; full/empty never overflow |
| `tb_data_checker` | Good, corrupted and lost-word classification |
| `tb_oled_ctrl` | OLED power-on sequence and screen contents (screen redrawn in the console) |
| `tb_zedboard_top` | Whole board: protection ON/OFF, all faults at all speeds, burst of faults, reset |

A separate stress run with 6,000 random faults gave **0 output errors** and no deadlock.

![ECC testbench waveform](docs/images/ecc_waveform.png)

*`tb_secded` in Vivado: with a 2-bit error mask (`err = 00200008`) the decoder raises `uncorr`; 0 errors over all checks.*

### Vivado RTL schematic

![Vivado schematic](docs/images/vivado_schematic.png)

---

## Board demo

**Hardware:** Digilent ZedBoard + Digilent Pmod OLED (128×32, SSD1306) on connector **JA**.

| Input | Function |
|---|---|
| SW0 / SW1 | Sender ON / receiver ON |
| SW2 / SW3 | Slow sender / slow receiver (1 transfer in 8 clocks) |
| SW4 | LED view: status or FIFO fill bar |
| **SW5** | **Protection ON** (ECC correction + retransmission) |
| SW6 (flip) | Inject a lost word |
| SW7 (flip) | Inject a 1-bit error |
| BTNU | Inject a 2-bit error |
| BTNC | Reset |

The OLED shows the FIFO fill level, protection state, **ECC FIXED**, **RETRIES** and **OUT ERRORS**:

| Fault | Protection OFF | Protection ON |
|---|---|---|
| SW7 (1-bit) | OUT ERRORS +1, ERR! | ECC FIXED +1, output correct |
| BTNU (2-bit) | OUT ERRORS +1, ERR! | RETRIES +1, word re-sent |
| SW6 (lost word) | OUT ERRORS +1, ERR! | RETRIES +1, word re-sent |

With protection ON, OUT ERRORS stays at 0 and the status stays PASS while faults are injected.

---

## Repository structure

```
design/        15 Verilog source files (top module: zedboard_top.v)
sim/           6 self-checking testbenches
constraints/   zedboard.xdc (pins, LVCMOS33, clock and CDC timing constraints)
docs/          how-to-run guide, error-handling notes, LUT optimization notes, images
```

| File | Purpose |
|---|---|
| `zedboard_top.v` | Top level: pins, switch synchronizers, LED view |
| `clk_gen.v` | MMCM: 100 MHz and 37.037 MHz clocks |
| `rst_sync.v`, `sync_2ff.v`, `debounce.v` | Reset synchronizer, 2-FF synchronizer, switch debouncer |
| `prbs16_next.v` | PRBS-16 LFSR next-state logic (16 shifts per clock) |
| `link_tx.v` | Sender: LFSR data, sequence numbers, replay buffer, ECC encode, fault injection |
| `secded.v` | Hamming SECDED encoder and decoder |
| `async_fifo.v`, `fifo_mem.v`, `wptr_full.v`, `rptr_empty.v` | Asynchronous FIFO |
| `link_rx.v` | Receiver: ECC decode, sequence/epoch check, NAK and ACK |
| `data_checker.v` | End-to-end PRBS checker, PASS logic |
| `oled_ctrl.v` | Pmod OLED SPI driver, BCD converter, font ROM |

---

## How to run

1. **Vivado:** create an RTL project for part **xc7z020clg484-1**; add all files in `design/` as sources,
   `constraints/zedboard.xdc` as constraints and `sim/` as simulation sources. Use a folder path with no
   spaces or special characters.
2. **Simulate:** set `tb_zedboard_top` as the simulation top, run behavioral simulation and type `run all`.
   Expected: `*** BOARD TOP TEST PASSED ***`.
3. **Build:** run synthesis, implementation and generate bitstream.
4. **Program:** connect the board (JTAG mode: JP8–JP10 to GND), plug the Pmod OLED into JA, then
   Hardware Manager → Program Device.

Full step-by-step guide: [`docs/HOW_TO_RUN.txt`](docs/HOW_TO_RUN.txt) · Error-handling details: [`docs/ERROR_HANDLING.txt`](docs/ERROR_HANDLING.txt)

---

## Skills demonstrated

RTL design in Verilog · clock-domain crossing (Gray code, synchronizers) · error-correcting codes (Hamming SECDED) ·
link-level retransmission (ACK/NAK, replay buffer) · LFSR/PRBS-based built-in self-test · FPGA resource optimization ·
self-checking testbenches · timing constraints (XDC) · SPI peripheral driver · Vivado implementation and analysis

## About

Course mini-project for **CS G553 Reconfigurable Computing**, M.Tech, BITS Pilani, Hyderabad Campus (2026).
