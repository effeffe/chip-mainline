#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Read-only NAND timing test for the CHIP. Run as root with the root
# filesystem on the USB stick and UBI not attached (no ubi.mtd=): it only
# reads /dev/mtd4. Results are appended to /root/nandtest.log.
mode=$(sed -n 's/.*hynix_etr_timing_mode=\([0-9]\).*/\1/p' /proc/cmdline)
mtd=/sys/class/mtd/mtd4
{
	echo "== mode ${mode:-default} $(date)"
	dmesg | grep -i 'timing mode'
	grep -q ubi /proc/mounts && { echo "UBI is mounted, stopping"; exit 1; }
	c0=$(cat $mtd/corrected_bits); f0=$(cat $mtd/ecc_failures)
	echo "read 64 MiB, 2 MiB requests:"
	dd if=/dev/mtd4 of=/dev/null bs=2M count=32 2>&1 | tail -1
	echo "read 8 MiB, 4 KiB requests:"
	dd if=/dev/mtd4 of=/dev/null bs=4k count=2048 2>&1 | tail -1
	echo "md5 of the first 256 MiB:"
	dd if=/dev/mtd4 bs=2M count=128 2>/dev/null | md5sum
	echo "corrected_bits +$(( $(cat $mtd/corrected_bits) - c0 )), ecc_failures +$(( $(cat $mtd/ecc_failures) - f0 ))"
} 2>&1 | tee -a /root/nandtest.log
