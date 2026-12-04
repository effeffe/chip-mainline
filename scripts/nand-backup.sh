#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Full raw backup of the CHIP NAND to a USB stick, using U-Boot loaded over FEL.
# READ-ONLY: the generated script only runs nand info/bad, nand read.raw, crc32,
# and fatwrite to the USB stick. Nothing is written to the NAND.
#
#   scripts/nand-backup.sh gen  [out.cmd]   only generate the U-Boot script (review it)
#   scripts/nand-backup.sh run              generate it, then load U-Boot + script over FEL
#                                           (needs a sunxi-fel newer than 1.4.2, see below)
#   scripts/nand-backup.sh fastboot         drive the same commands from this host over
#                                           fastboot; needs the fel-debug U-Boot running
#                                           (BIN=$U_BOOT/build-chip-fel-debug/... scripts/fel-uboot.sh)
#                                           START=<chunk> resumes; log + CRCs go to logs/
#
# sunxi-tools 1.4.2 (Arch package) loads v2026.10 and next fine but cannot pass
# the script address (it rejects SPL header version 3, which both have), so 'run'
# silently skips the script.
#
# Before 'run' or 'fastboot':
#  - USB stick in the CHIP's USB-A port: empty, FAT32, first partition, >= 10 GB free.
#  - 'run' only: log the UART1 console to a file, e.g.
#      picocom -b 115200 --logfile nand-backup-console.log /dev/ttyUSB0
#  - Board in FEL (FEL pin to GND at power-up), micro-USB to this host.
#
# Output on the stick: nand-00.raw … nand-3f.raw (32 eraseblocks each, every page
# stored as 16384 data + 1664 OOB bytes, exactly as on the flash: scrambled, ECC
# bytes included, bad blocks not skipped) and nand-crc32.bin (CRC32 of each
# chunk computed by U-Boot from DRAM). Check them with scripts/nand-backup-verify.py.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

# Geometry of the Hynix chip (ID ad de 14 a7 42 4a): 2048 blocks x 256 pages.
PAGE=16384 OOB=1664 PAGES_PER_BLOCK=256 BLOCKS=2048
BLOCKS_PER_CHUNK=32
CHUNKS=$((BLOCKS / BLOCKS_PER_CHUNK))
CHUNK_PAGES=$((BLOCKS_PER_CHUNK * PAGES_PER_BLOCK))
CHUNK_RAW=$((CHUNK_PAGES * (PAGE + OOB)))          # bytes per file
CHUNK_DATA=$((CHUNK_PAGES * PAGE))                 # NAND offset step
BUF=0x44000000    # DRAM buffer; stays clear of ${scriptaddr}=0x43100000, where this script runs
CRCS=0x43e00000   # CRC table, 4 bytes per chunk

gen() {
	local n off
	echo "# CHIP NAND raw backup, generated $(date -I) by scripts/nand-backup.sh"
	echo "# Read-only for the NAND. $CHUNKS chunks x $BLOCKS_PER_CHUNK blocks, $CHUNK_RAW bytes per file."
	echo "echo '== CHIP NAND raw backup: nothing is written to the NAND =='"
	echo "nand info"
	echo "nand bad"
	echo "usb start || exit"
	echo "usb storage"
	echo "fatls usb 0:1 / || exit"
	printf 'mw.l 0x%x 0 0x%x\n' $((CRCS)) "$CHUNKS"
	for ((n = 0; n < CHUNKS; n++)); do
		off=$((n * CHUNK_DATA))
		printf "echo 'chunk %02x/%02x: NAND 0x%x, blocks %d-%d'\n" \
			"$n" $((CHUNKS - 1)) "$off" $((n * BLOCKS_PER_CHUNK)) $(((n + 1) * BLOCKS_PER_CHUNK - 1))
		printf 'nand read.raw %s 0x%x 0x%x || exit\n' "$BUF" "$off" "$CHUNK_PAGES"
		printf 'crc32 %s 0x%x 0x%x\n' "$BUF" "$CHUNK_RAW" $((CRCS + 4 * n))
		printf 'fatwrite usb 0:1 %s nand-%02x.raw 0x%x || exit\n' "$BUF" "$n" "$CHUNK_RAW"
	done
	printf 'fatwrite usb 0:1 0x%x nand-crc32.bin 0x%x || exit\n' $((CRCS)) $((4 * CHUNKS))
	echo "echo '== NAND backup complete: power off, then run scripts/nand-backup-verify.py on the stick =='"
}

fastboot_backup() {
	# Same commands as gen(), one 'fastboot oem run' each, so every step's
	# output and status is seen (and logged) here. CRCs are taken from the
	# console output instead of a table in DRAM, so a resumed run keeps them.
	. "$ROOT/scripts/fb-uboot.sh"
	local logdir=$ROOT/logs n off out crc t0 t1 start=$((${START:-0}))
	mkdir -p "$logdir"
	LOG=$logdir/nand-backup-$(date +%Y%m%dT%H%M%S).log
	local crcs=$logdir/nand-backup-crc32.txt
	echo "log: $LOG"
	fb_run version || return
	fb_run "nand info" || return
	fb_run "nand bad" || return
	fb_run "usb start" || return
	fb_run "usb storage" || return
	fb_run "fatls usb 0:1 /" || return
	for ((n = start; n < CHUNKS; n++)); do
		off=$((n * CHUNK_DATA))
		t0=$(date +%s)
		printf -- "-- chunk %02x/%02x: NAND 0x%x, blocks %d-%d\n" "$n" $((CHUNKS - 1)) "$off" \
			$((n * BLOCKS_PER_CHUNK)) $(((n + 1) * BLOCKS_PER_CHUNK - 1)) | fb_log
		fb_run "$(printf 'nand read.raw %s 0x%x 0x%x' "$BUF" "$off" "$CHUNK_PAGES")" || return
		out=$(fb_run "$(printf 'crc32 %s 0x%x' "$BUF" "$CHUNK_RAW")") || return
		crc=$(sed -n 's/.*==> \([0-9a-f]\{8\}\).*/\1/p' <<<"$out")
		[ -n "$crc" ] || { echo "no CRC in: $out" | fb_log; return 1; }
		fb_run "$(printf 'fatwrite usb 0:1 %s nand-%02x.raw 0x%x' "$BUF" "$n" "$CHUNK_RAW")" || return
		printf 'nand-%02x.raw %s\n' "$n" "$crc" >>"$crcs"
		t1=$(date +%s)
		printf -- "-- chunk %02x done in %ds, about %d min left\n" "$n" $((t1 - t0)) \
			$(((t1 - t0) * (CHUNKS - 1 - n) / 60)) | fb_log
	done
	# No 'usb stop': it kills the fastboot link. fatwrite is synchronous, so the
	# stick is consistent once the last fatwrite has returned.
	echo "== NAND backup complete. CRCs: $crcs" | fb_log
	echo "== Board still in fastboot. Power it off, move the stick to this PC, then run:" | fb_log
	echo "   python3 -I scripts/nand-backup-verify.py <stick> --crcs $crcs --sha256" | fb_log
}

case ${1:-} in
fastboot)
	fastboot_backup
	;;
gen)
	out=${2:-$ROOT/logs/nand-backup.cmd}
	mkdir -p "$(dirname "$out")"
	gen >"$out"
	echo "wrote $out ($(wc -l <"$out") lines)"
	;;
run)
	out=$ROOT/logs/nand-backup.cmd
	mkdir -p "$(dirname "$out")"
	gen >"$out"
	"$ROOT/scripts/fel-uboot.sh" "$out"
	;;
*)
	sed -n '3,30p' "$0"
	exit 1
	;;
esac
