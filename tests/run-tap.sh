#!/usr/bin/env bash
# Run from any directory with Icarus Verilog and GHDL on PATH.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
sim_dir=$(mktemp -d)
trap 'rm -rf -- "$sim_dir"' EXIT
cd "$sim_dir"

# The player and the Intel FIFO wrapper share a source file. Analyze the
# wrapper first to satisfy GHDL's direct entity instantiation rules.
awk 'tail; /^end struct;/{tail=1}' "$repo/rtl/c1530.vhd" > fifo.vhd
awk '!tail; /^end struct;/{tail=1}' "$repo/rtl/c1530.vhd" > player.vhd
ghdl -a --std=08 --work=altera_mf "$repo/tests/scfifo_model.vhd"
ghdl -a --std=08 -fsynopsys fifo.vhd player.vhd "$repo/tests/tb_c1530.vhd"
ghdl -r --std=08 -fsynopsys tb_c1530 --assert-level=error
ghdl --synth --std=08 -fsynopsys --out=verilog c1530 > c1530.v

# Quartus normally generates build_id.v before compilation.
printf '%s\n' '`define BUILD_DATE "SIM"' > build_id.v
cd "$repo"
core=(C16.sv rtl/c16.v rtl/ddram.sv sys/hps_io.sv sys/ltc2308.sv "$sim_dir/c1530.v")
shell=(sys/sys_top.v sys/sysmem.sv sys/f2sdram_safe_terminator.sv)

for board in ch96 de10; do
    flags=()
    top=sys_top
    top_file=()
    if [[ $board == ch96 ]]; then
        flags=(-DMISTER_CHAMELEON96 -DMISTER_DISABLE_ALSA -DPWM_CHAMELEON96)
        top=ch96_top
        top_file=(sys/ch96_top.sv)
    fi
    echo "$board"
    iverilog -g2012 "${flags[@]}" -s tb_ddram -o "$sim_dir/ddram" rtl/ddram.sv tests/tb_ddram.sv
    vvp "$sim_dir/ddram"

    # Black-box unrelated logic and hard IP. The file protocol, cassette
    # feeder, DDR bridge, FIFO model and cassette decoder are instantiated.
    iverilog -g2012 -i "${flags[@]}" -I "$sim_dir" -s tb_tap_io -o "$sim_dir/io" \
        "${core[@]}" tests/tb_tap_io.sv
    vvp "$sim_dir/io"
    iverilog -g2012 -i "${flags[@]}" -I "$sim_dir" -s "$top" -o "$sim_dir/board" \
        "${top_file[@]}" "${shell[@]}" "${core[@]}"
    echo "PASS: $top port elaboration"
done
