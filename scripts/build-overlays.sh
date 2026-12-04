#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Build the DIP overlays in dts/overlays/ and check them against the board DTB.
#
#   scripts/build-overlays.sh [OUTDIR]          -> OUTDIR/dip-*.dtbo (default build/overlays)
#
# LINUX is a Linux source tree for the dt-bindings headers (default ../linux),
# BASE_DTB the CHIP DTB built with symbols (make dtbs DTC_FLAGS=-@; default
# $LINUX/build-chip/arch/arm/boot/dts/allwinner/sun5i-r8-chip.dtb). Every
# overlay is applied to BASE_DTB with fdtoverlay, which fails if a label it
# uses doesn't exist there.
#
# On the CHIP the files go to /boot/dtbs/overlays/, where boot.cmd has U-Boot
# look for them: U-Boot reads the DIP's 1-wire EEPROM and applies
# dip-<vendor>-<product>.dtbo.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LINUX=${LINUX:-$ROOT/../linux}
OUT=${1:-$ROOT/build/overlays}
BASE_DTB=${BASE_DTB:-$LINUX/build-chip/arch/arm/boot/dts/allwinner/sun5i-r8-chip.dtb}
DTC=${DTC:-dtc}

mkdir -p "$OUT"
for src in "$ROOT"/dts/overlays/*.dtso; do
	name=$(basename "$src" .dtso)
	cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
		-I "$ROOT/dts/overlays" -I "$LINUX/include" \
		-I "$LINUX/scripts/dtc/include-prefixes" "$src" |
		"$DTC" -@ -I dts -O dtb -o "$OUT/$name.dtbo" -
	if [ -f "$BASE_DTB" ]; then
		fdtoverlay -i "$BASE_DTB" -o "$OUT/.check.dtb" "$OUT/$name.dtbo"
		rm -f "$OUT/.check.dtb"
		check="applies to $(basename "$BASE_DTB")"
	else
		check="not checked: $BASE_DTB missing"
	fi
	printf '%-24s %5d bytes, %s\n' "$name.dtbo" "$(stat -c %s "$OUT/$name.dtbo")" "$check"
done
