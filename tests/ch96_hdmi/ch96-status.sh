#!/bin/sh
# Read-only diagnostic for the C16_ch96_diag bitstream on Chameleon96.
# The seven extra status bits have no meaning in the normal C16_ch96 build.
set -eu
if ! command -v devmem >/dev/null 2>&1; then
    echo "devmem is unavailable. Use the six LEDs on the diagnostic build." >&2
    exit 1
fi
for i in 1 2 3 4 5; do
    status=$(devmem 0xFF706000 32)
    gpo=$(devmem 0xFF706010 32)
    gpi=$(devmem 0xFF706014 32)
    printf 'sample=%s STATUS=%s GPO=%s GPI=%s' "$i" "$status" "$gpo" "$gpi"
    if [ "$(((status & 7)))" -eq 4 ] && [ "$(((gpo >> 31) & 1))" -eq 1 ] && [ "$(((gpi >> 31) & 1))" -eq 0 ]; then
        printf ' UIO=%d FILE=%d STROBE=%d ACK=%d' \
            "$(((gpo >> 20) & 1 & ~(gpo >> 19)))" "$(((gpo >> 18) & 1 & ~(gpo >> 19)))" \
            "$(((gpo >> 17) & 1))" "$(((gpi >> 17) & 1))"
        printf ' FILE_WAIT=%d VS_WAIT=%d RACK=%d RESET=%d HOST_RESET=%d IO_CLK=%d VIDEO=%d' \
            "$(((gpi >> 27) & 1))" "$(((gpi >> 26) & 1))" "$(((gpi >> 25) & 1))" \
            "$(((gpi >> 24) & 1))" "$(((gpi >> 23) & 1))" "$(((gpi >> 22) & 1))" "$(((gpi >> 21) & 1))"
    fi
    printf '\n'
    if [ "$i" -lt 5 ]; then sleep 1; fi
done
