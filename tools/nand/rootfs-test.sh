#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# UBIFS speed test on the NAND root of the CHIP, the same as the MLC/SLC
# comparison: 128 MiB of random data written with fsync, read back with a cold
# cache, compared. Results are appended to /root/rootfs-test.log.
{
	echo "== $(date) $(uname -v)"
	cat /proc/cmdline
	grep -E '^ *nand ' /sys/kernel/debug/clk/clk_summary 2>/dev/null
	dmesg | grep -E 'Bad eraseblock 2012|ubi0: attached|UBIFS.*mounted'
	grep -o 'ubifs [^ ]*' /proc/mounts
	systemd-analyze | head -1
	c0=$(cat /sys/class/mtd/mtd4/corrected_bits)
	head -c 128M /dev/urandom > /tmp/rnd
	sync; echo 3 > /proc/sys/vm/drop_caches
	echo "write 128 MiB:"; dd if=/tmp/rnd of=/var/tmp/ddtest bs=1M conv=fsync 2>&1 | tail -1
	sync; echo 3 > /proc/sys/vm/drop_caches
	echo "read 128 MiB:"; dd if=/var/tmp/ddtest of=/dev/null bs=1M 2>&1 | tail -1
	if cmp -s /tmp/rnd /var/tmp/ddtest; then echo "read back: identical"; else echo "read back: DIFFERENT"; fi
	rm -f /var/tmp/ddtest /tmp/rnd; sync
	echo "corrected_bits +$(( $(cat /sys/class/mtd/mtd4/corrected_bits) - c0 )), ecc_failures $(cat /sys/class/mtd/mtd4/ecc_failures)"
} 2>&1 | tee -a /root/rootfs-test.log
