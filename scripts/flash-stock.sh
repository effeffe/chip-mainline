#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Re-flash the stock NTC image (gui b149, Hynix 8 GiB MLC) the way CHIP-tools does
# (flash_images() in Flash-CHIP/CHIP-tools/common.sh), from the local copy and
# without Flash.sh: no sudo, no udev/group changes, no git pull, no downloads.
#
#   scripts/flash-stock.sh --erase-nand
#
# DESTRUCTIVE: NTC's uboot.scr starts with 'nand erase.chip', then writes the stock
# SPL (raw, BootROM format) to blocks 0 and 1 and U-Boot to block 2, saves the env
# to block 3, and enters fastboot; this script then sends the UBI image.
# Everything here runs NTC's own 2016 SPL/U-Boot, not ours.
# Board: FEL pin to GND at power-up, micro-USB to this host.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
IMG=${IMG:-$ROOT/../Flash-CHIP/CHIP-tools/Downloads/stable-gui-b149}   # unpacked NTC stock image
UBI=chip-400000-4000-680.ubi.sparse

if [ "${1:-}" != "--erase-nand" ]; then
	sed -n '3,14p' "$0"
	exit 1
fi
for f in sunxi-spl.bin uboot-400000.bin spl-400000-4000-680.bin uboot.scr "$UBI"; do
	[ -f "$IMG/$f" ] || { echo "missing $IMG/$f" >&2; exit 1; }
done

sunxi-fel ver
sunxi-fel spl "$IMG/sunxi-spl.bin"
sleep 1   # DRAM init, as CHIP-tools does
sunxi-fel -p write 0x4a000000 "$IMG/uboot-400000.bin"
sunxi-fel -p write 0x43000000 "$IMG/spl-400000-4000-680.bin"
sunxi-fel write 0x43100000 "$IMG/uboot.scr"
sunxi-fel exe 0x4a000000

echo "NTC U-Boot is erasing the NAND and writing SPL + U-Boot; waiting for fastboot (up to 5 min)..."
timeout 300 fastboot getvar product
sleep 10  # as CHIP-tools
fastboot flash UBI "$IMG/$UBI"
fastboot continue
echo "Stock image flashed. The board now idles in NTC U-Boot; power-cycle it."
