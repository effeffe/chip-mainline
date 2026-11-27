#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Log in to the stock CHIP system over a serial console, run read-only
commands, print everything and log out.

    acm-session.py DEVICE LOGFILE CMD [CMD ...]
"""
import sys
import time

import serial

dev, logfile, cmds = sys.argv[1], sys.argv[2], sys.argv[3:]
log = open(logfile, "a", encoding="utf-8", errors="replace")


def out(text):
    sys.stdout.write(text)
    sys.stdout.flush()
    log.write(text)
    log.flush()


port = serial.Serial(dev, 115200, timeout=0.2)


def read_until(markers, timeout):
    buf = ""
    end = time.time() + timeout
    while time.time() < end:
        chunk = port.read(4096).decode("utf-8", "replace")
        if chunk:
            out(chunk.replace("\r", ""))
            buf += chunk
            for m in markers:
                if m in buf:
                    return m, buf
    return None, buf


def send(text):
    port.write(text.encode())


out(f"\n===== {time.strftime('%Y-%m-%dT%H:%M:%S')} session on {dev} =====\n")
send("\r")
m, _ = read_until(["login:", "$ ", "# "], 10)
if m == "login:":
    send("chip\r")
    if read_until(["Password:"], 10)[0] is None:
        sys.exit("no password prompt")
    send("chip\r")
    m, _ = read_until(["$ ", "# ", "incorrect"], 20)
if m not in ("$ ", "# "):
    sys.exit(f"no shell prompt (got {m!r})")

for c in cmds:
    send(f"{c}; echo __EN\"\"D__$?\r")
    if read_until(["__END__"], 60)[0] is None:
        out("\n[timeout]\n")
    read_until(["$ ", "# "], 5)

send("exit\r")
read_until(["login:"], 10)
out("\n===== logged out =====\n")
