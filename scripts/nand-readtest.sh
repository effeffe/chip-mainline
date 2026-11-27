#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Read-only test of mainline U-Boot's NAND reads (ECC 56/1024 + randomizer) on
# data written by NTC's stock stack: after scripts/flash-stock.sh, load the
# fel-debug U-Boot over FEL, then run this. Every 4 MiB that NTC wrote (the
# U-Boot partition and the 164 PEBs of the UBI image) is read with 'nand read'
# and its CRC32 compared with the same 4 MiB of the image files.
#
#   BIN=$U_BOOT/build-chip-fel-debug/u-boot-sunxi-with-spl.bin scripts/fel-uboot.sh
#   scripts/nand-readtest.sh            (IMG=... for another image directory)
#
# Bad blocks are skipped the way 'fastboot flash' skips them (from 'nand bad').
# Run it before the first stock boot: booting changes the UBI area.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
IMG=${IMG:-$ROOT/../Flash-CHIP/CHIP-tools/Downloads/stable-gui-b149}   # unpacked NTC stock image
. "$ROOT/scripts/fb-uboot.sh"
mkdir -p "$ROOT/logs"
LOG=$ROOT/logs/nand-readtest-$(date +%Y%m%dT%H%M%S).log
BUF=0x44000000
echo "log: $LOG"

fb_run "nand info" >/dev/null || exit 1
bad=$(fb_run "nand bad" | sed -n 's/^ *0x\([0-9a-f]*\)$/\1/p' | tr '\n' ' ')
exp=$(mktemp)
trap 'rm -f "$exp"' EXIT
python3 -I - "$IMG" "$bad" >"$exp" <<'EOF' || exit 1
import struct, sys, zlib
img, bad = sys.argv[1], {int(x, 16) for x in sys.argv[2].split()}
BLK = 0x400000
ub = open(img + "/uboot-400000.bin", "rb").read()
print("uboot 0x800000 0x%x %08x" % (len(ub), zlib.crc32(ub)))
f = open(img + "/chip-400000-4000-680.ubi.sparse", "rb")
magic, _, _, fhs, chs, bs, tb, tc, _ = struct.unpack("<IHHHHIIII", f.read(28))
assert magic == 0xed26ff3a and bs == BLK, "unexpected sparse header"
f.seek(fhs)
peb, off = 0, 0x1000000          # UBI partition starts at block 4
for _ in range(tc):
    t, _, sz, tot = struct.unpack("<HHII", f.read(chs))
    assert t == 0xCAC1, "only raw chunks expected (this image has one)"
    for _ in range(sz):
        while off in bad:
            off += BLK
        print("peb%03d 0x%x 0x%x %08x" % (peb, off, BLK, zlib.crc32(f.read(BLK))))
        peb += 1
        off += BLK
EOF

ok=0 fail=0
exec 3<"$exp"
while read -r name off len want <&3; do
	out=$(fb_run "nand read $BUF $off $len")
	if ! grep -q 'bytes read: OK' <<<"$out"; then
		echo "$name @ $off: READ ERROR: $(grep -v '^=>' <<<"$out" | tr '\n' ' ')" | fb_log
		fail=$((fail + 1))
		continue
	fi
	got=$(fb_run "crc32 $BUF $len" | sed -n 's/.*==> \([0-9a-f]\{8\}\).*/\1/p')
	if [ "$got" = "$want" ]; then
		ok=$((ok + 1))
		echo "$name @ $off: ok" >>"$LOG"
	else
		echo "$name @ $off: CRC MISMATCH (NAND $got, image $want)" | fb_log
		fail=$((fail + 1))
	fi
done
echo "RESULT: $ok ok, $fail failed (of $((ok + fail)))" | fb_log
[ "$fail" -eq 0 ]
