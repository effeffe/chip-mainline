#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Emit Markdown reference tables from labels.tsv (+ sizes/callers from the Ghidra index).

usage: gen_tables.py <labels.tsv> <brom.functions.txt>
"""
import re
import sys

def main():
    idx = {}
    for line in open(sys.argv[2]):
        m = re.match(r"(\S+)\s+(\d+)\s+(\S+)\s+callers=(\d+)", line)
        if m:
            idx[int(m.group(1), 16)] = (int(m.group(2)), int(m.group(4)))

    section, rows = None, []

    def flush():
        if not rows:
            return
        kinds = {r[1] for r in rows}
        print("#### " + section + "\n")
        if kinds == {"fn"} or "fn" in kinds:
            print("| Address | Name | Bytes | Callers | Description |")
            print("|---|---|---:|---:|---|")
            for a, k, n, c in rows:
                size, callers = idx.get(a, ("", ""))
                if k != "fn":
                    size, callers = "data", ""
                print("| `%08X` | `%s` | %s | %s | %s |" % (a, n, size, callers, c))
        else:
            print("| Address | Name | Notes |")
            print("|---|---|---|")
            for a, k, n, c in rows:
                print("| `%08X` | `%s` | %s |" % (a, n, c))
        print()

    for line in open(sys.argv[1]):
        line = line.rstrip("\n")
        m = re.match(r"# -+ (.*?) -+$", line)
        if m:
            flush()
            section, rows = m.group(1), []
            continue
        if not line or line.startswith("#"):
            continue
        f = line.split("\t")
        cmt = f[3] if len(f) > 3 and f[3] != "-" else ""
        rows.append((int(f[0], 16), f[1], f[2], cmt.replace("|", "\\|")))
    flush()

if __name__ == "__main__":
    main()
