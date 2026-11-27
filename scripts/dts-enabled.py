#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""List the enabled device nodes of a decompiled DTS (dtc -O dts output).

    dts-enabled.py FILE.dts

Prints one line per node that has a "compatible" and is not
status = "disabled": <unit address> <first compatible> <full path>.
"""
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()
stack = []          # node names
props = [{}]        # per-node properties
nodes = []

for line in text.splitlines():
    s = line.strip()
    m = re.match(r'^([\w,.+@-]+|/)\s*\{$', s)
    if m:
        stack.append(m.group(1))
        props.append({})
        continue
    if s == "};" and stack:
        p = props.pop()
        path = "/" + "/".join(n for n in stack if n != "/")
        stack.pop()
        if "compatible" in p and p.get("status", '"okay"') != '"disabled"':
            nodes.append((path, p["compatible"]))
        continue
    m = re.match(r'^([\w,#.+-]+)\s*=\s*(.*);$', s)
    if m:
        props[-1][m.group(1)] = m.group(2)

for path, compat in nodes:
    first = compat.split('"')[1] if '"' in compat else compat
    addr = path.rsplit("@", 1)[1].lstrip("0") if "@" in path.rsplit("/", 1)[-1] else "-"
    print(f"{addr:>10} {first:45} {path}")
