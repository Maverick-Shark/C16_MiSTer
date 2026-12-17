# Chameleon96 HDMI startup check

The normal Quartus project is `C16_ch96.qpf`. The diagnostic project `C16_ch96_diag.qpf` builds the same control and cassette logic and enables six status LEDs and seven bits in the HPS input register. The extra logic can affect placement. Keep the known-working RBF available.

## Test on the board

Use Quartus Prime Lite 17.1 with Cyclone V support. From the repository root run

```sh
quartus_sh --flow compile C16_ch96_diag
```

Copy `output_files/C16_ch96_diag.rbf` to the SD card under a distinct filename. Select it from the OSD with no TAP mounted. Observe the LEDs for ten seconds. The diagnostic build overrides normal LED control.

| LED | Expected after startup | Meaning |
|---|---|---|
| D5 | Blinking | C16 system clock is running |
| D6 | On | At least one host acknowledgement was seen |
| D7 | On | Platform reset is released |
| D8 | On | Host enabled the scaler output |
| D9 yellow | Blinking | HDMI VSYNC edges are reaching the output |
| D10 blue | Blinking | HDMI pixel clock is running |

A lit D6 confirms an earlier acknowledgement. A later host transaction can still stall. D8 records a configuration write. It cannot confirm transmitter lock. If D9 and D10 blink and the monitor has no signal, inspect the TDA19988 setup and external signal timing. If D5 blinks with D8 off, check the HPS transaction and reset state. A short video of all six indicators is sufficient if SSH is unavailable.

If SSH is available, copy `ch96-status.sh` to the Chameleon96 and run `sh ch96-status.sh` while the problem is present. It samples three FPGA manager registers five times using read-only devmem calls. It requires permission to read these registers. Samples are taken sequentially so only repeated stable mismatches are diagnostic.

The Chameleon96 app uses GPI bit 17 for ACK and GPO bit 17 for STROBE. In the diagnostic build GPI bits 27 through 21 report FILE_WAIT, VS_WAIT, RACK, RESET, HOST_RESET, IO_CLK and VIDEO in that order. RACK is the sampled strobe before ACK. IO_CLK is the synchronized strobe level. VIDEO mirrors D8. When GPO bit 31 is low the normal core identifier is returned.

## Regression tests

From the repository root run the following commands with Icarus Verilog and GNU sed installed.

```sh
bash tests/ch96_hdmi/recover.sh .
bash tests/ch96_hdmi/recover.sh . -DC16_CH96_DIAG
```

To reproduce the earlier behavior, pass a separate checkout at 1577999 or fa415ef to the new script.

```sh
bash tests/ch96_hdmi/recover.sh /path/to/old-checkout -DLEGACY
```

The test drives the actual system wrapper and host interface with modelled clocks and a stalled DDR command port. It checks host reset, a transient platform reset, the full configuration string, VSYNC wait before setup, normal VSYNC, timeout and aborted waits. The test shortens the RAM initialization timer and skips the middle of the timeout counter. The diagnostic run additionally checks LED routing and status bits. The script adjusts procedural output declarations in a temporary copy of the Avalon terminator for Icarus.

Both older source trees exhibit the injected failure cases. These tests demonstrate what can block startup, without identifying which condition occurred on a specific board. A floating extension selector also causes unknown data in four-state simulation. Quartus may optimize a floating input away. Hardware confirmation is required.
