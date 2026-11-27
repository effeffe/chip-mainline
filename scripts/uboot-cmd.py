#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Send one command to the U-Boot console and wait for the next prompt.

    uboot-cmd.py DEVICE LOGFILE TIMEOUT 'command'

Writes the command to DEVICE (picocom keeps reading the port and logging it
to LOGFILE), then follows LOGFILE until a new "=> " prompt appears after the
echoed command. Prints what U-Boot printed. Exit 0 on prompt, 2 on timeout.
"""
import os
import sys
import time

dev, logfile, timeout, cmd = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4]

start = os.path.getsize(logfile)
with open(dev, "wb", buffering=0) as tty:
    tty.write(cmd.encode() + b"\r")

deadline = time.time() + timeout
text = ""
while time.time() < deadline:
    with open(logfile, "rb") as f:
        f.seek(start)
        text = f.read().decode("latin-1").replace("\r", "")
    i = text.find(cmd)
    if i >= 0 and "\n=> " in text[i + len(cmd):] or (i >= 0 and text.endswith("=> ")):
        break
    time.sleep(0.2)
else:
    print(text)
    print(f"[timeout after {timeout:.0f} s]")
    sys.exit(2)

print(text.rstrip())
