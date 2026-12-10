# Chameleon96 C16 DDR3L / TAP review

## Physical vs logical memory

Chameleon96 has 512 MiB physical HPS DDR3L (0x00000000–0x1FFFFFFF).
The matching distribution device tree reserves 0x10000000–0x1FFFFFFF
(256 MiB, no-map) for MiSTer. C16 main RAM is internal FPGA dual-port RAM.
The 32 MiB here is **only the TAP allocation**, not the physical DDR capacity.
The C16 TAP path uses 25-bit byte offsets and the HPS 64-bit F2SDRAM port 1.

| Region | Physical byte address |
|---|---|
| Linux | 0x00000000–0x0FFFFFFF |
| Reserved C16 TAP window | 0x1A000000–0x1BFFFFFF |
| Host video starts | 0x1D000000 |
| FPGA scaler starts | 0x1E800000 |
| Boot flags page | 0x1FFFF000 |

64-bit word address: 0x03400000–0x037FFFFF.
The existing Ch96 mapping in rtl/ddram.sv is correct:
`{7'b0001101, ram_address[24:3]}`. The MiSTer build keeps its original base.
Do not expand TAP into all physical DDR or map it at address zero.

Sources:
- https://github.com/shaeon/Distribution_MiSTer_ch96/blob/main/ch96/socfpga_cyclone5_chameleon96_mister.dts
- https://github.com/Maverick-Shark/Main_MiSTer_ch96/blob/master/video.cpp
- sys/sys_top.v, sys/sysmem.sv, C16.sv, rtl/ddram.sv.

Check the live DTB and /proc/iomem before using this mapping. An older
distribution without the upper 256 MiB reservation is not safe for it.
The video/boot flags allocation itself is outside the TAP patch's scope.

## Recovery-first strategy

The full TAP refactor in 62aa3b3e produced a black screen/no OSD on the
physical board with Quartus 17.1. Recovery commit e1da43ca restored the
exact original port tree. Commit 14c6f244 changed only the DDR address
mapping. Keep that RTL as the first hardware test. Do not mix in other
cassette changes until video/OSD are verified.

Independent findings in the original bridge:
- The incoming rd/we pulse can be lost when DDRAM_BUSY is asserted.
- A valid read response may be missed when DDRAM_BUSY is asserted.
- The 25-bit top-level file size/offset can wrap at the 32 MiB limit;
  the old extra-byte EOF mechanism also reads beyond the image.
- The motor-stop/fewer-than-80-bytes heuristic can unload a short tape.
- Ch96 has no physical ADC, yet the analog override is instantiated.
  These last three items require separate, later changes after the
  memory bridge and video baseline are verified.

## HDL test

From repository root, with Icarus Verilog installed:

```sh
iverilog -g2012 -Wall -DMISTER_CHAMELEON96 -s tb_ddram -o tb_ddram.vvp rtl/ddram.sv tests/tb_ddram.sv
vvp tb_ddram.vvp
vvp tb_ddram.vvp +strict
```

The normal test exercises all eight byte enables, the first/last word
and cache reads. Strict mode additionally forces valid read data while
waitrequest is high and pulses a host write when the DDR slave is stalled.
The strict test is expected to expose the original bridge defects; it is
intended for the separately staged bridge repair as well. The bench is not
a physical HPS model, nor does it test VHDL FIFO or HDMI.

No HDL simulator or Quartus is available in the review environment; this
testbench is provided but has not been executed. Hardware verification is
required before adopting the staged controller repair.
