#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Show which settings of a defconfig/fragment did not survive into a .config.

    cfg-survived.py FRAGMENT DOTCONFIG
"""
import re
import sys


def parse(path):
    vals = {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        m = re.match(r"^(CONFIG_\w+)=(.*)$", line)
        if m:
            vals[m.group(1)] = m.group(2)
            continue
        m = re.match(r"^# (CONFIG_\w+) is not set$", line)
        if m:
            vals[m.group(1)] = "n"
    return vals


frag, final = parse(sys.argv[1]), parse(sys.argv[2])
for sym, want in frag.items():
    got = final.get(sym, "(not in .config: symbol missing or dependency unmet)")
    if got != want:
        print(f"{sym}: wanted {want}, got {got}")
