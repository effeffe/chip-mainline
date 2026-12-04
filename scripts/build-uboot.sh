#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Build mainline U-Boot for the CHIP, out of tree.
#
#   scripts/build-uboot.sh             -> $U_BOOT/build-chip/u-boot-sunxi-with-spl.bin
#   scripts/build-uboot.sh nand-boot   -> $U_BOOT/build-chip-nand-boot/, CHIP_defconfig
#                                         plus configs/u-boot/nand-boot.config
#   OUT=/some/dir scripts/build-uboot.sh [fragment]
#
# U_BOOT is a U-Boot tree, next at 592f30997f6c, with patches/u-boot applied
# (default: ../u-boot next to this repository). CROSS_COMPILE defaults to
# arm-linux-gnueabihf-, JOBS to the number of CPUs minus 2.
#
# configs/CHIP_defconfig is the source of truth: it is re-applied on every run
# (Kbuild only rebuilds what changed). Fragments are local options merged on
# top of it, never committed to the U-Boot tree.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=${U_BOOT:-$ROOT/../u-boot}
FRAG=${1:-}
if [ -n "$FRAG" ]; then
	FRAGFILE=$ROOT/configs/u-boot/$FRAG.config
	[ -f "$FRAGFILE" ] || { echo "missing $FRAGFILE" >&2; exit 1; }
	OUT=${OUT:-$SRC/build-chip-$FRAG}
else
	OUT=${OUT:-$SRC/build-chip}
fi
export CROSS_COMPILE=${CROSS_COMPILE:-arm-linux-gnueabihf-}
JOBS=${JOBS:-$(( $(nproc) > 2 ? $(nproc) - 2 : 1 ))}

make -C "$SRC" O="$OUT" -s CHIP_defconfig

# Host workaround, not a board setting: OpenSSL >= 4 removed the ENGINE API
# that U-Boot's signing code links against. We don't use signed FIT images
# (the BootROM verifies nothing anyway), so build the host tools without it.
"$SRC/scripts/config" --file "$OUT/.config" -d TOOLS_KWBIMAGE -d TOOLS_LIBCRYPTO
if [ -n "$FRAG" ]; then
	cat "$FRAGFILE" >>"$OUT/.config"
fi
make -C "$SRC" O="$OUT" -s olddefconfig
if [ -n "$FRAG" ]; then
	# Every option the fragment sets must have survived olddefconfig.
	grep -E '^(CONFIG_|# CONFIG_)' "$FRAGFILE" | while read -r line; do
		grep -qxF -- "$line" "$OUT/.config" || { echo "fragment option not applied: $line" >&2; exit 1; }
	done
fi

make -C "$SRC" O="$OUT" -s -j"$JOBS"

spl=$(stat -c %s "$OUT/spl/u-boot-spl.bin")
max=$(sed -n 's/^CONFIG_SPL_MAX_SIZE=//p' "$OUT/.config")
printf 'SPL      %6d bytes (limit %d = %s)\n' "$spl" "$((max))" "$max"
printf 'U-Boot   %6d bytes  %s\n' "$(stat -c %s "$OUT/u-boot-sunxi-with-spl.bin")" "$OUT/u-boot-sunxi-with-spl.bin"
printf 'NAND SPL %6d bytes  %s (BootROM format, one copy)\n' \
	"$(stat -c %s "$OUT/spl/sunxi-spl-with-ecc.bin")" "$OUT/spl/sunxi-spl-with-ecc.bin"
git -C "$SRC" log -1 --format='source   %h %s' 2>/dev/null || true
