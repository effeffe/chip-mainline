#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Linear ARM disassembly of a slice of the R8 BROM dump.

usage: dis.py <brom.bin> <start_off_hex> <len_hex> [thumb]
Addresses are printed as 0xFFFF0000 + offset. Literal-pool loads are resolved.
"""
import struct
import sys

import capstone

BASE = 0xFFFF0000

def main():
    path, start, length = sys.argv[1], int(sys.argv[2], 16), int(sys.argv[3], 16)
    thumb = len(sys.argv) > 4 and sys.argv[4] == "thumb"
    data = open(path, "rb").read()
    mode = capstone.CS_MODE_THUMB if thumb else capstone.CS_MODE_ARM
    md = capstone.Cs(capstone.CS_ARCH_ARM, mode)
    md.detail = True
    md.skipdata = True
    code = data[start:start + length]
    for ins in md.disasm(code, BASE + start):
        extra = ""
        # resolve ldr rX, [pc, #imm]
        if ins.mnemonic.startswith("ldr") and "[pc" in ins.op_str:
            op = ins.operands[1]
            if op.type == capstone.arm.ARM_OP_MEM:
                pc = (ins.address + (4 if thumb else 8)) & ~3
                tgt = pc + op.mem.disp
                off = tgt - BASE
                if 0 <= off < len(data) - 3:
                    extra = "  ; =0x%08x" % struct.unpack_from("<I", data, off)[0]
        print("%08x: %-8s %-10s %s%s" % (ins.address, ins.bytes.hex(), ins.mnemonic, ins.op_str, extra))

if __name__ == "__main__":
    main()
