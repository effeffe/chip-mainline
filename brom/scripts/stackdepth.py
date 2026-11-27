#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Worst-case stack depth of a call tree in the BROM.

usage: stackdepth.py <brom.bin> <brom.functions.txt> <root_name>

Frame size per function = 4 * (registers pushed by the first push/stmdb)
+ immediate of the first 'sub sp, sp, #imm' found in the first 8 instructions.
Calls come from the Ghidra index (calls=[...]). Indirect calls (NAND/SPI read
callbacks) are added explicitly below.
"""
import re
import sys

import capstone

BASE = 0xFFFF0000
INDIRECT = {
    "nand_try_copy": ["nand_read_pages_1k", "nand_read_pages_512"],
    "boot_try_spi": ["spi_read_03", "spi_read_e8"],
}

def frame(md, data, addr):
    off = addr - BASE
    size = 0
    for i, ins in enumerate(md.disasm(data[off:off + 64], addr)):
        if i >= 8:
            break
        if ins.mnemonic == "push" or (ins.mnemonic == "stmdb" and "sp!" in ins.op_str):
            reglist = ins.op_str.split("{", 1)[-1]
            size += 4 * len(re.findall(r"\b(r\d+|sb|sl|fp|ip|lr)\b", reglist))
        elif ins.mnemonic == "sub" and ins.op_str.startswith("sp, sp, #"):
            size += int(ins.op_str.split("#")[1], 0)
    return size

def main():
    data = open(sys.argv[1], "rb").read()
    md = capstone.Cs(capstone.CS_ARCH_ARM, capstone.CS_MODE_ARM)
    md.skipdata = True
    fns, calls = {}, {}
    for line in open(sys.argv[2]):
        m = re.match(r"(\S+)\s+\d+\s+(\S+)\s+callers=\d+\s+calls=\[(.*)\]", line)
        if not m:
            continue
        addr, name, callees = int(m.group(1), 16), m.group(2), m.group(3).split()
        fns[name] = addr
        calls[name] = callees + INDIRECT.get(name, [])
    memo = {}

    def depth(name, seen=()):
        if name in memo:
            return memo[name]
        if name in seen or name not in fns:
            return (0, [])
        best = (0, [])
        for c in calls.get(name, []):
            d = depth(c, seen + (name,))
            if d[0] > best[0]:
                best = d
        res = (frame(md, data, fns[name]) + best[0], [name] + best[1])
        memo[name] = res
        return res

    total, path = depth(sys.argv[3])
    print("worst case: %d bytes (0x%x)" % (total, total))
    for n in path:
        print("  %-26s frame %4d" % (n, frame(md, data, fns[n])))

if __name__ == "__main__":
    main()
