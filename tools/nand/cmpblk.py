# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare raw NAND blocks of the backup with a raw reference image, page by page.
usage: cmpblk.py <backup dir> <ref raw image> <block> [<block> ...]"""
import sys
from pathlib import Path
PAGE, OOB, PPB, BPC = 16384, 1664, 256, 32
RAW = PAGE + OOB
d, ref = Path(sys.argv[1]), Path(sys.argv[2]).read_bytes()
def block(b):
    with open(d / ("nand-%02x.raw" % (b // BPC)), "rb") as f:
        f.seek((b % BPC) * PPB * RAW)
        return f.read(PPB * RAW)
for b in map(int, sys.argv[3:]):
    blk = block(b)
    same = erased = 0; diffs = []
    for p in range(PPB):
        a, r = blk[p*RAW:(p+1)*RAW], ref[p*RAW:(p+1)*RAW]
        if a == r: same += 1; continue
        if a.count(0xff) == RAW: erased += 1
        nbits = sum(bin(x ^ y).count("1") for x, y in zip(a, r))
        diffs.append((p, nbits))
    print("block %d: %d/%d pages identical, %d erased-vs-ref, differing:" % (b, same, PPB, erased),
          diffs[:6], "..." if len(diffs) > 12 else "")
