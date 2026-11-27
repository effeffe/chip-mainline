#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Append everything received on a serial port to a log file (115200 8N1).

    uart-log.py DEVICE LOGFILE

Read-only: it never writes to the port. Commands can be sent separately,
e.g. printf 'cmd\\r' > DEVICE. Stops on SIGTERM/SIGINT.
"""
import signal
import sys
import time

import serial

dev, logfile = sys.argv[1], sys.argv[2]
port = serial.Serial(dev, 115200, timeout=0.5)
log = open(logfile, "ab", buffering=0)
log.write(f"\n===== {time.strftime('%Y-%m-%dT%H:%M:%S')} uart-log.py on {dev} =====\n".encode())

running = True


def stop(*_):
    global running
    running = False


signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)

while running:
    data = port.read(4096)
    if data:
        log.write(data)
log.write(f"\n===== {time.strftime('%Y-%m-%dT%H:%M:%S')} uart-log.py stopped =====\n".encode())
