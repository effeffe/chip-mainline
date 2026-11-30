#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# NAND write test for the CHIP: erases and writes the unused "env" partition
# (mtd3, one 4 MiB MLC block at 0xc00000) with random data, reads it back and
# compares. Nothing else on the NAND is touched. Run as root; results are
# appended to /root/nandtest.log.
mode=$(sed -n 's/.*hynix_etr_timing_mode=\([0-9]\).*/\1/p' /proc/cmdline)
m=/sys/class/mtd/mtd3
grep -q '^mtd3: 00400000 00400000 "env"$' /proc/mtd || { echo "mtd3 is not the 4 MiB env partition, stopping"; exit 1; }
{
	echo "== write test, mode ${mode:-default} $(date)"
	head -c 4M /dev/urandom > /tmp/w.bin
	c0=$(cat $m/corrected_bits); f0=$(cat $m/ecc_failures)
	flash_erase -q /dev/mtd3 0 0 || exit 1
	s=$(date +%s.%N)
	nandwrite -q /dev/mtd3 /tmp/w.bin || exit 1
	e=$(date +%s.%N)
	awk -v s="$s" -v e="$e" 'BEGIN { printf "write 4 MiB: %.2f s, %.1f MB/s\n", e - s, 4.194304 / (e - s) }'
	a=$(dd if=/dev/mtd3 bs=1M count=4 2>/dev/null | md5sum | cut -d' ' -f1)
	b=$(md5sum < /tmp/w.bin | cut -d' ' -f1)
	if [ "$a" = "$b" ]; then echo "read back: identical"; else echo "read back: DIFFERENT ($a, written $b)"; fi
	echo "corrected_bits +$(( $(cat $m/corrected_bits) - c0 )), ecc_failures +$(( $(cat $m/ecc_failures) - f0 ))"
	rm -f /tmp/w.bin
} 2>&1 | tee -a /root/nandtest.log
