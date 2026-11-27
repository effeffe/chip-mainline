#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Build the NAND boot images for the CHIP from a U-Boot build directory,
# the way NTC's CHIP-tools did (chip-create-nand-images.sh: prepare_spl,
# prepare_uboot), for the Hynix 8 GiB MLC (4 MiB block, 16 KiB page, 1664 OOB).
#
#   mk-nand-boot-images.sh BUILD_DIR OUT_DIR
#
# OUT_DIR/spl-400000-4000-680.bin  one 4 MiB block (256 raw pages incl. OOB):
#     4 x [ SPL (16 pages) + random padding (48 pages) ], BootROM format
#     (64-bit/1 KiB ECC, 1 KiB used per page, fixed seed, scrambled), so a
#     copy starts at pages 0, 64, 128, 192: the pages the BootROM tries.
#     Write raw to 0x0 (spl) and 0x400000 (spl-backup): nand write.raw ... 0x100
# OUT_DIR/uboot-400000.bin  u-boot-dtb.img padded with 0xff to 4 MiB.
#     Write with ECC to 0x800000 (uboot): nand write ... 0x400000
set -euo pipefail

build=$1
out=$2
snib=$build/tools/sunxi-spl-image-builder
spl=$build/spl/sunxi-spl.bin
uboot=$build/u-boot-dtb.img

block=4194304 page=16384 oob=1664
raw_page=$((page + oob))
pages_per_copy=64
copies=$((block / page / pages_per_copy))

for f in "$snib" "$spl" "$uboot"; do
	[ -f "$f" ] || { echo "missing $f" >&2; exit 1; }
done
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

opts=(-c 64/1024 -p $page -o $oob -u 1024 -e $block -b -s)
"$snib" "${opts[@]}" "$spl" "$tmp/spl.raw"
spl_pages=$(( $(stat -c %s "$tmp/spl.raw") / raw_page ))
pad_pages=$((pages_per_copy - spl_pages))
echo "SPL: $(stat -c %s "$spl") bytes -> $spl_pages raw pages; padding $pad_pages pages per copy; $copies copies"

: > "$out/spl-400000-4000-680.bin"
for ((i = 0; i < copies; i++)); do
	head -c $((pad_pages * 1024)) /dev/urandom > "$tmp/pad"
	"$snib" "${opts[@]}" "$tmp/pad" "$tmp/pad.raw"
	cat "$tmp/spl.raw" "$tmp/pad.raw" >> "$out/spl-400000-4000-680.bin"
done

size=$(stat -c %s "$out/spl-400000-4000-680.bin")
[ "$size" -eq $((block / page * raw_page)) ] || { echo "SPL block image is $size bytes, expected $((block / page * raw_page))" >&2; exit 1; }

# U-Boot proper, padded with 0xff (erased-flash value) to one block.
[ "$(stat -c %s "$uboot")" -le $block ] || { echo "u-boot-dtb.img is larger than one block" >&2; exit 1; }
{ cat "$uboot"; head -c $((block - $(stat -c %s "$uboot"))) /dev/zero | tr '\0' '\377'; } > "$out/uboot-400000.bin"

cmp -n "$(stat -c %s "$tmp/spl.raw")" "$tmp/spl.raw" "$out/spl-400000-4000-680.bin"
(cd "$out" && sha256sum spl-400000-4000-680.bin uboot-400000.bin | tee SHA256SUMS)
ls -la "$out"
