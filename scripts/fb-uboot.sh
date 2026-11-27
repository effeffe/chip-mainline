#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# U-Boot console over fastboot, for FEL sessions without a serial adapter.
# Needs the fel-debug build (scripts/build-uboot.sh fel-debug): it starts
# 'fastboot usb 0' by itself and keeps a copy of its console output in RAM.
#
#   scripts/fb-uboot.sh                          print the console output so far
#   scripts/fb-uboot.sh 'nand info' 'nand bad'   run each command, print its output
#   LOG=file scripts/fb-uboot.sh ...             also append everything to file
#
# A command must fit in one fastboot packet ("oem run:" + 56 characters).
# The exit status is non-zero if a U-Boot command failed (or fastboot did);
# commands after a failing one are not run.
# Can be sourced for fb_run / fb_console (used by scripts/nand-backup.sh).
#
# Don't run 'usb stop' this way: it kills the fastboot link (U-Boot stays up,
# but the host gets "Write to device failed"); only a power cycle recovers.

FB_TIMEOUT=${FB_TIMEOUT:-900}   # seconds; one 141 MiB fatwrite takes well under this

fb_log() { tee -a "${LOG:-/dev/null}"; }

fb_console() {
	# Drain the recorded console output. An empty buffer is not an error.
	{ timeout 60 fastboot oem console 2>&1 || true; } | tr -d '\r' | sed -n 's/^(bootloader) //p' | fb_log
	return 0
}

fb_run() {
	local cmd=$1 rc=0 out
	if [ ${#cmd} -gt 56 ]; then
		echo "fb_run: command longer than 56 characters: $cmd" >&2
		return 2
	fi
	echo "=> $cmd" | fb_log
	out=$(timeout "$FB_TIMEOUT" fastboot oem "run:$cmd" 2>&1) || rc=$?
	fb_console
	if [ $rc -ne 0 ]; then
		printf '%s\n' "$out" | sed 's/^/   [fastboot] /' | fb_log
		[ $rc -eq 124 ] && echo "   [fastboot] no answer after ${FB_TIMEOUT}s" | fb_log
	fi
	return $rc
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
	set -uo pipefail
	if [ $# -eq 0 ]; then
		fb_console
		exit
	fi
	for c in "$@"; do
		fb_run "$c" || exit
	done
fi
