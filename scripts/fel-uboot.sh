#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Load U-Boot into the CHIP over USB FEL. Nothing is written to the NAND.
#
# Board: FEL pin (U14 pin 7) to GND at power-up, micro-USB to this host.
# Console: UART1 on U14 pins 3 (TX) / 5 (RX), 115200 8N1.
#
#   scripts/fel-uboot.sh                 start U-Boot (it stops at the prompt or runs bootcmd)
#   scripts/fel-uboot.sh boot.scr        also load a U-Boot script, which U-Boot runs
#                                        automatically when it was booted over FEL
#   BIN=other.bin scripts/fel-uboot.sh   use another image
#
# A plain-text script can be passed too (*.cmd); it is wrapped with mkimage first.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
U_BOOT=${U_BOOT:-$ROOT/../u-boot}   # U-Boot tree with patches/u-boot applied
BIN=${BIN:-$U_BOOT/build-chip/u-boot-sunxi-with-spl.bin}
MKIMAGE=${MKIMAGE:-$U_BOOT/build-chip/tools/mkimage}
SCRIPT_ADDR=0x43100000   # sun5i ${scriptaddr}; sunxi-fel records it in the SPL header

[ -f "$BIN" ] || { echo "missing $BIN (run scripts/build-uboot.sh)" >&2; exit 1; }
sunxi-fel ver

if [ $# -ge 1 ]; then
	scr=$1
	if [[ $scr == *.cmd ]]; then
		tmp=$(mktemp --suffix=.scr)
		trap 'rm -f "$tmp"' EXIT
		"$MKIMAGE" -q -A arm -T script -C none -n "$(basename "$scr")" -d "$scr" "$tmp"
		scr=$tmp
	fi
	sunxi-fel -p uboot "$BIN" write "$SCRIPT_ADDR" "$scr"
else
	sunxi-fel -p uboot "$BIN"
fi
echo "U-Boot started; watch the UART1 console."
