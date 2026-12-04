#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Flash a UBI image to the CHIP's NAND, NTC-style: load the fel-flash U-Boot
# over FEL, which starts fastboot, then erase and flash the UBI partition in
# SLC mode. Only that partition is written: the SPL, U-Boot and the bad block
# table in the last blocks of the NAND stay as they are.
#
#   scripts/fel-flash-ubi.sh [--check] [--reboot] [--reuse-fastboot] IMAGE
#
#   --check    only check the image and that the board is in FEL; write nothing
#   --reuse-fastboot  the board isn't in FEL but already runs the fel-flash
#              U-Boot in fastboot mode (from an earlier run): use it as it is
#   --reboot   'fastboot reboot' at the end (remove the FEL jumper first);
#              without it the board is left at the U-Boot prompt
#
# IMAGE is a UBI image for the SLC partition (2 MiB eraseblocks, VID header at
# 16384: ubinize -p 2MiB -m 16384 -O 16384), raw (.ubi) or sparse. A sparse
# image must use a multiple of the 16 KiB NAND page as its block size
# (img2simg IMAGE.ubi IMAGE.ubi.sparse 2097152); a raw one is converted to such
# a sparse image in a temporary file next to it.
#
# BIN is the fel-flash U-Boot (default $U_BOOT/build-chip-fel-flash/
# u-boot-sunxi-with-spl.bin, from 'scripts/build-uboot.sh fel-flash'); U_BOOT
# is the U-Boot tree (default ../u-boot). FEL and FASTBOOT override the tools.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
U_BOOT=${U_BOOT:-$ROOT/../u-boot}
BIN=${BIN:-$U_BOOT/build-chip-fel-flash/u-boot-sunxi-with-spl.bin}
FEL=${FEL:-sunxi-fel}
FASTBOOT=${FASTBOOT:-fastboot}
FB=$FASTBOOT   # recent fastboot finds the device by its interface (no -i)
PART=UBI

check_only=0
reboot=0
reuse=0
while [ $# -gt 1 ]; do
	case $1 in
	--check) check_only=1 ;;
	--reboot) reboot=1 ;;
	--reuse-fastboot) reuse=1 ;;
	*) break ;;
	esac
	shift
done
img=${1:?usage: $0 [--check] [--reboot] [--reuse-fastboot] IMAGE}

die() { echo "error: $*" >&2; exit 1; }
# 'fastboot devices | grep -q' can fail under pipefail (SIGPIPE): look at the output instead
fastboot_present() { local d; d=$($FB devices 2>/dev/null || true); [[ ${d,,} == *fastboot* ]]; }

[ -f "$img" ] || die "no such image: $img"
[ -f "$BIN" ] || die "missing $BIN (run scripts/build-uboot.sh fel-flash)"
grep -qx 'CONFIG_MTD_SLC_ON_MLC_WRITE=y' "$(dirname "$BIN")/.config" ||
	die "$BIN was built without CONFIG_MTD_SLC_ON_MLC_WRITE: it can't write the SLC partition"

# 1. The image: UBI for 2 MiB eraseblocks with the VID header at 16384, and
#    for a sparse image a block size that's a multiple of the page.
kind=$(python3 -I - "$img" <<'EOF'
import struct, sys
f = open(sys.argv[1], "rb")
h = f.read(28)
if struct.unpack("<I", h[:4])[0] == 0xed26ff3a:
    fhs, chs, blk = struct.unpack("<HHI", h[8:16])
    if blk % 16384:
        sys.exit("sparse block size %d is not a multiple of 16384 (img2simg ... 2097152)" % blk)
    f.seek(fhs)
    ctype, _, nblk, _ = struct.unpack("<HHII", f.read(12))
    if ctype != 0xcac1:
        sys.exit("the sparse image doesn't start with data")
    data = f.read(min(nblk * blk, 2 * 1024 * 1024 + 64))
    kind = "sparse"
    size = struct.unpack("<I", h[16:20])[0] * blk
else:
    f.seek(0)
    data = f.read(2 * 1024 * 1024 + 64)
    kind = "raw"
    f.seek(0, 2)
    size = f.tell()
if data[:4] != b"UBI#":
    sys.exit("not a UBI image (no EC header at the start)")
vid, dofs = struct.unpack(">II", data[16:24])
if vid != 16384 or dofs != 32768:
    sys.exit("VID header at %d, data at %d: not the SLC layout (16384, 32768)" % (vid, dofs))
if len(data) > 2 * 1024 * 1024 and data[2 * 1024 * 1024:2 * 1024 * 1024 + 4] not in (b"UBI#", b"\xff\xff\xff\xff"):
    sys.exit("no EC header 2 MiB in: the eraseblock size isn't 2 MiB (SLC)")
print(kind, size)
EOF
) || die "image check failed"
read -r kind imgsize <<<"$kind"
echo "image: $img ($kind UBI, SLC layout, $imgsize bytes)"

# 2. The board: in FEL (an A13/R8, SoC ID 0x1625), or already in fastboot
#    with the fel-flash U-Boot (from an earlier run of this script).
infastboot=0
if ver=$($FEL ver 2>&1); then
	echo "FEL: $ver"
	case $ver in *soc=00001625*) ;; *) die "not an A13/R8 (sun5i) in FEL" ;; esac
elif [ $reuse = 1 ] && fastboot_present; then
	infastboot=1
	echo "no FEL device; using the fastboot device that is there (--reuse-fastboot)"
elif fastboot_present; then
	die "the board is in fastboot, not FEL: put it in FEL to load $BIN, or pass --reuse-fastboot if it already runs that U-Boot"
else
	die "no board in FEL mode ($ver) and no fastboot device"
fi

if [ $check_only = 1 ]; then
	echo "check only: nothing written"
	exit 0
fi

sparse=$img
if [ "$kind" = raw ]; then
	sparse=$(mktemp -p "$(dirname "$img")" --suffix=.ubi.sparse)
	trap 'rm -f "$sparse"' EXIT
	echo "converting to a sparse image with 2 MiB blocks: $sparse"
	img2simg "$img" "$sparse" 2097152
fi

# 3. Load the flashing U-Boot; its boot command starts fastboot.
if [ $infastboot = 0 ]; then
	echo "loading $BIN over FEL"
	$FEL -p uboot "$BIN"
	for i in $(seq 60); do
		fastboot_present && break
		[ "$i" = 60 ] && die "no fastboot device after 60 s"
		sleep 1
	done
	echo "fastboot is up"
fi

# 4. Erase and flash the UBI partition (SLC). getvar reports its SLC size.
# A U-Boot that writes the partition in SLC mode reports its SLC size: half
# of the raw size from the partition's offset (16 MiB) to the end of the NAND.
size=$($FB getvar partition-size:$PART 2>&1 | sed -n 's/^partition-size:[^:]*: *//p')
[ -n "$size" ] || die "fastboot reports no size for partition $PART"
echo "partition $PART: $size bytes"
[ $((size)) -lt $((0x100000000)) ] ||
	die "partition $PART reports $size bytes: not the SLC size, is this the fel-flash U-Boot?"
[ "$imgsize" -le $((size)) ] || die "the image ($imgsize bytes) is larger than the partition ($size)"
$FB erase $PART
$FB flash $PART "$sparse"

if [ $reboot = 1 ]; then
	$FB reboot
	echo "done: rebooting"
else
	$FB continue
	echo "done: the board is at the U-Boot prompt; remove the FEL jumper and reset it to boot from NAND"
fi
