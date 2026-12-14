# HDMI startup diagnostic — ch96-port-hdmi-debug

Parent: 7124d113700d22c0f16f62a4e78ff8c53b040d1b (reported no HDMI signal).
This build is a diagnostic only, not a claimed repair. It keeps the failing
TAP transport and DDR allocation unchanged and replaces the normal LED
display with six independent hardware indicators. No new pin assignments,
PLL settings, HPS bus logic, memory commands, reset signals, or video output
logic are modified. Adding instrumentation can still change Quartus fitting.

Load from a full cold power cycle, without selecting a TAP. Observe all six
LEDs for about 10 seconds. Compare with the known-working RBF on a separate
cold boot. The LED meanings in this diagnostic build differ from stock.

| LED | Indicator | Expected before loading TAP |
|---|---|---|
| D5 | C16 clk_sys heartbeat | Blinks (~1.2 s period at PAL) |
| D6 | HPS acknowledgement observed while gp_out[31] is set | On after host communicates |
| D7 | Platform reset deasserted | On |
| D8 | RAM1 read/write command observed since configuration | Off |
| D9 | HDMI VSYNC heartbeat (counts rising edges) | Blinks (~1.1 s at 60 Hz) |
| D10 | HDMI pixel clock heartbeat | Blinks (~0.45 s at 148.5 MHz) |

D6 and D8 are sticky until FPGA reconfiguration. D8 records a command
attempt, not necessarily acceptance. LED clock indicators are divided
clock activity only; they do not prove PLL lock, correct frequency,
valid timing or HDMI transmission.

D5 dark: core PLL/clock or HPS reference clock investigation.
D7 dark: platform reset sequencing.
D5 blinks, D6 dark: inspect HPS handshake, io_wait, vs_wait and Main log.
D8 on before TAP: inspect spurious core DDR command/address and bridge.
D10 blinks, D9 dark: inspect scaler, video sync and configuration.
D9 and D10 blink but no signal: check LCD pin timing and TDA19988 I2C setup.

If a fresh compile of fa415ef also has no signal, compare local working
source and Quartus reports first. A prebuilt RBF working does not establish
that the checked-in source can reproduce it.

No HDL simulation or Quartus compilation was performed in the review
environment. The original ch96 and failing ch96-port branches are untouched.
