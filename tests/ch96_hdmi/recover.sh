#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "${1:?pass C16 checkout}" && pwd)
suite=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
# Use the same six-byte build string as the packaged RBF in this test.
printf '%s\n' '`define BUILD_DATE "261217"' > build_id.v
sed -E '/output.*(burstcount|address|read|byteenable|write)_master,/s/output /output logic /;s/^wire next_state_write;/logic next_state_write;/' "$repo/sys/f2sdram_safe_terminator.sv" > terminator.sv
cd "$repo"
if ! iverilog -g2012 -i -I "$tmp" -DMISTER_CHAMELEON96 -DPWM_CHAMELEON96 -DMISTER_DISABLE_ALSA "${@:2}" \
  -s tb_recover -o "$tmp/recover" "$suite/tb_recover.sv" \
  sys/{sys_top.v,ch96_top.sv,sysmem.sv,hps_io.sv} "$tmp/terminator.sv" C16.sv rtl/{c16.v,ddram.sv} 2>"$tmp/errors"; then
  grep -Ei 'error|syntax' "$tmp/errors" | head -n 18
  exit 1
fi
vvp "$tmp/recover"
