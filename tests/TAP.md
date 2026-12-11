# C16 TAP storage and playback

The C16 uses a 64 KiB FPGA dual-port RAM for CPU and TED memory. PRG downloads write to its other port. The BASIC, KERNAL and cartridge ROM banks also use on-chip memory. Cassette images use HPS DDR through the core's 64-bit F2SDRAM port 1. The dedicated SDRAM pins are idle. Disk images use the HPS sector interface.

| Physical byte addresses | Use |
| --- | --- |
| `0x30000000–0x31FFFFFF` | Original DE10-Nano C16 TAP window |
| `0x00000000–0x0FFFFFFF` | Linux RAM on the Ch96 MiSTer device trees below |
| `0x10000000–0x1FFFFFFF` | Ch96 MiSTer reserved DDR3L, within 512 MiB of physical RAM |
| `0x1A000000–0x1BFFFFFF` | C16 TAP allocation within that reservation, 32 MiB including the file header |
| `0x1D000000` | Ch96 host framebuffer base |
| `0x1E800000` | Ch96 FPGA scaler framebuffer base |
| `0x1FFFF000` | Boot flags page in the MiSTer distribution |

The C16 sends 64-bit **word** addresses `0x03400000–0x037FFFFF` on Ch96. The three low bits of the file offset select the byte lane. The original `0x30000000` byte address exceeds physical memory on Ch96. The selected window assumes the running kernel reserves the upper 256 MiB. On the board, inspect the live `/proc/device-tree/reserved-memory/*/reg` and `/proc/iomem` before using this build. A distribution that gives this range to Linux needs a matching reservation.

[Workbench kernel device tree](https://github.com/teiram/linux-socfpga/blob/076ddc652db46271202f60f3f2067b5c2cb69a85/arch/arm/boot/dts/intel/socfpga/socfpga_cyclone5_chameleon96.dts) · [Distribution device tree](https://github.com/shaeon/Distribution_MiSTer_ch96/blob/a71b93e293191ecfb19023a64ed539b8297e1874/ch96/socfpga_cyclone5_chameleon96_mister.dts) · [Host framebuffer](https://github.com/Maverick-Shark/Main_MiSTer_ch96/blob/fdfef05800a6df7e244274a3fb6623f5c980c84b/video.cpp)

## Three review passes

| Pass | Baseline observation | Regression check |
| --- | --- | --- |
| DDR mapping and bus protocol | Icarus saw word address `0x06000000` on Ch96. On the original address map, asserting `waitrequest` during the read response lost the data. A host request could also arrive while the Avalon port was stalled. | Check both maps, eight byte lanes, cached reads, stable stalled commands, same-cycle and delayed returns, and reset during an outstanding read. |
| HPS upload and FIFO | All 24 bytes of a short image reached DDR, then the motor-stop heuristic ejected it before PLAY. The original 25-bit exclusive end could wrap, and the extra FIFO look-ahead read past the file. | Drive actual HPS file commands. Check byte order, backpressure, mounting a replacement during a stalled read, reset, invalid offsets, oversized files, the final legal byte and a locally generated guard byte. The 32 MiB test advances the file and playback counters near the limit. |
| Cassette and board integration | The player had undefined startup state in VHDL simulation. After initializing that state, a leading 308-tick extended pulse lasted four ticks. Long-pulse duty cycle and pause crossed byte-decoding phases incorrectly. | GHDL measures v0 overflow, v1 extended pulses and v2 half waves, including pause/resume, FIFO starvation, truncated input and EOF. A mixed-language test uploads a v2 image and measures all 80 half waves at the 8501 cassette input with variable DDR latency. Both board wrappers also undergo port elaboration. |

The FIFO uses registered output. The decoder pops the 20-byte header and primes the first payload byte. Prefetch supplies one local look-ahead byte so the final real pulse completes. Playback starts with a full FIFO or a complete short image. A temporary shortage holds the decoder at the next byte boundary. A sustained physical DDR stall can still lengthen a pulse.

Run `tests/run-tap.sh` with Icarus Verilog and GHDL on PATH. The suite uses a behavioral model for Intel's 64-byte FIFO and a single-beat Avalon memory model. Board-wrapper elaboration leaves unrelated IP as black boxes. The TAP timing expectations follow the [VICE format description](https://vice-emu.sourceforge.io/vice_17.html).

## Physical validation

The branch history records HDMI loss even after an address-only change. Build baseline `fa415ef` and this branch in separate clean directories with Quartus Prime Lite 17.1 and the `C16_ch96` revision. Check the fit and timing reports, boot HDMI and OSD, then run BASIC's `LOAD` with a known-good C16 TAP. Check that the program loads and runs, and repeat with manual PLAY and a replacement tape. The repository's existing RBFs predate these changes. [Previous board report](https://github.com/Maverick-Shark/C16_MiSTer/commit/762be6133efed661c51cb8734a0658c73db9e7d7)
