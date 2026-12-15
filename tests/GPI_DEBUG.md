# SSH GPI diagnostic (Chameleon96)

Parent: 4f90319a88b56f54fe2717f1c16bee0f5f6ba0f8 (reported no HDMI). The observed register values were STATUS 0x00000014, GPO 0x80120000, GPI 0x00040000. This shows user mode and a strobe/ACK mismatch on system UIO in that sample. It does not by itself prove a persistent stall.

Only sys/sys_top.v changes functionally: previously zero GPI bits 27:21 now expose live internal signals. Main_MiSTer_ch96 fpga_io.cpp reads the ACK at bit 17, data at 15:0, width/version at 16/19:18, HDMI interrupt at 20, and other status at 28:31. Those fields and the core identification mux remain unchanged. No wait/reset/PLL/DDR behavior is changed. The LED instrumentation from the parent is retained. The diagnostic can alter fitter results and has not been compiled or simulated.

| Bit | Signal | Mask |
|---|---|---|
| 27 | io_wait | 0x08000000 |
| 26 | vs_wait | 0x04000000 |
| 25 | rack | 0x02000000 |
| 24 | reset | 0x01000000 |
| 23 | reset_req | 0x00800000 |
| 22 | io_clk | 0x00400000 |
| 21 | io_strobe | 0x00200000 |

Read as root via SSH after the failure, without selecting a TAP. All commands are read-only:

```sh
for i in 1 2 3 4 5; do
  echo "STATUS: $(devmem 0xFF706000 32) GPO: $(devmem 0xFF706010 32) GPI: $(devmem 0xFF706014 32)"
  sleep 1
done
top -b -n 1 | head -20
```

Decode the added fields only when GPO[31] is 1 (otherwise GPI is core magic). Repeated stable samples are preferable; GPI is live and not an atomic capture across clock domains. io_strobe is a short pulse; zero in a sample is normal. Reset signals are active high. If GPO strobe is 1 and internal io_clk is 0 persistently, suspect the clock or GPO synchronizer. If rack and io_clk are 1 while ACK is 0 and either wait is high, that wait is holding the ACK. If neither wait is high and the mismatch persists, investigate clk_sys and actual synthesized logic. If reset is asserted with reset_req clear, inspect sysmem init_reset_n and hps_h2f_reset_n. Do not write to FPGA manager registers or bypass wait signals to force acknowledgement.
