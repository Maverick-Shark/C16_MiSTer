# C16 Chameleon96 TAP DDR transport

Base commit: fa415efe2a958f794ec75006b52110a8eb0527e2.

The supplied DDR_MAP.md (Nov 2026) identifies 512 MiB HPS DDR3L, Linux below
0x10000000, the reserved free C16 window below 0x1B800000, and video above
0x1C000000. C16 TAP uses physical 0x14000000..0x15FFFFFF (32 MiB),
Avalon ram1 word addresses 0x02800000..0x02BFFFFF. This does not overlap
Linux, GCR shadow, core FB, HPS LFB, or ascal. The standard MiSTer build
retains base 0x30000000. No board, PLL, video, OSD, QSF, QIP or c1530 changes.

References reviewed:
- https://github.com/Maverick-Shark/VIC20_MiSTer/tree/ch96-gpt
- https://github.com/shaeon/TS2068_MiSTer_ch96/commit/9796475cc0c478f411af54738a5b3d1fd90b6640
  (the example 0x1F000000 is not safe with the supplied current map).

## Regression bench

From repository root, extract the standalone tape transport from C16.sv
(the unrelated emu module requires Quartus-generated includes and mixed HDL):
```sh
sed -n '/^module c16_tap_buffer /,$p' C16.sv > /tmp/c16_tap_buffer.sv
iverilog -g2012 -Wall -DMISTER_CHAMELEON96 -s tb_tap_ddr -o /tmp/tb_tap_ddr.vvp \
  /tmp/c16_tap_buffer.sv rtl/ddram.sv tests/tb_tap_ddr.sv
vvp /tmp/tb_tap_ddr.vvp
```
The behavioral DDR slave deliberately asserts waitrequest during readvalid,
checks byte order, cache, command stability, exact capacity and oversize,
FIFO look-ahead padding, restart, no-autoplay, and final-write draining.
The small synthetic buffer capacity exercises end boundaries without
transferring 32 MiB in simulation. It does not simulate VHDL c1530,
the Cyclone V HPS, HDMI, or physical tape loading.

Three pre-commit static review passes: memory map/bounds; HPS handshakes
and Avalon/FIFO sequencing; startup/reset and isolation from other RTL.
Actual HDL simulator and Quartus unavailable in this review environment.
A clean Quartus 17.1 build and hardware HDMI/OSD and TAP tests are mandatory.
