#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Verify a raw NAND backup made by scripts/nand-backup.sh, and summarise it.

usage: nand-backup-verify.py <dir with nand-XX.raw> [--crcs logs/nand-backup-crc32.txt] [--sha256]

- Compares the CRC32 of every file with the CRC32 U-Boot computed in DRAM
  (catches USB/FAT write errors). The CRCs come from nand-crc32.bin on the stick
  ('run' mode; U-Boot stores them big-endian, both orders are tried), or with
  --crcs from the text list 'nand-XX.raw <crc>' written by the fastboot mode
  (the last line for a file wins, so resumed runs are fine).
- Per eraseblock: counts erased pages (data+OOB all 0xFF) and reports which
  blocks are fully erased, so the used areas (SPL, U-Boot, env, UBI) are visible.
- --sha256 also writes SHA256SUMS next to the files.
"""
import hashlib
import struct
import sys
import zlib
from pathlib import Path

PAGE, OOB, PPB = 16384, 1664, 256
RAWPAGE = PAGE + OOB
BLOCKS_PER_CHUNK = 32
CHUNKS = 64


def main():
    args = sys.argv[1:]
    d = Path(args.pop(0))
    want_sha = "--sha256" in args
    expected = {}
    if "--crcs" in args:
        for line in Path(args[args.index("--crcs") + 1]).read_text().split("\n"):
            if line.strip():
                name, crc = line.split()
                expected[name] = {int(crc, 16)}
    else:
        crcs = (d / "nand-crc32.bin").read_bytes()
        for n in range(CHUNKS):
            raw = crcs[4 * n:4 * n + 4]
            expected["nand-%02x.raw" % n] = {struct.unpack(">I", raw)[0], struct.unpack("<I", raw)[0]}
    ok = True
    erased_blocks, sha_lines = [], []
    for n in range(CHUNKS):
        f = d / ("nand-%02x.raw" % n)
        if not f.exists():
            print("MISSING", f.name)
            ok = False
            continue
        data = f.read_bytes()
        file_ok = True
        if len(data) != BLOCKS_PER_CHUNK * PPB * RAWPAGE:
            print("BAD SIZE", f.name, len(data))
            file_ok = False
        crc = zlib.crc32(data) & 0xFFFFFFFF
        want = expected.get(f.name)
        if not want:
            print("NO CRC RECORDED for", f.name)
            file_ok = False
        elif crc not in want:
            print("CRC MISMATCH %s: file %08x, U-Boot %s" % (f.name, crc, "/".join("%08x" % c for c in want)))
            file_ok = False
        ok &= file_ok
        for b in range(BLOCKS_PER_CHUNK):
            blk = data[b * PPB * RAWPAGE:(b + 1) * PPB * RAWPAGE]
            if blk.count(0xFF) == len(blk):
                erased_blocks.append(n * BLOCKS_PER_CHUNK + b)
        if want_sha:
            sha_lines.append("%s  %s\n" % (hashlib.sha256(data).hexdigest(), f.name))
        print("%s crc %08x %s" % (f.name, crc, "ok" if file_ok else "FAILED"), flush=True)
    if want_sha:
        (d / "SHA256SUMS").write_text("".join(sha_lines))

    def ranges(xs):
        out, start = [], None
        for i, x in enumerate(xs):
            if start is None:
                start = x
            if i + 1 == len(xs) or xs[i + 1] != x + 1:
                out.append("%d" % start if start == x else "%d-%d" % (start, x))
                start = None
        return ", ".join(out)

    print("fully erased blocks (%d of %d): %s" % (len(erased_blocks), CHUNKS * BLOCKS_PER_CHUNK, ranges(erased_blocks)))
    print("RESULT:", "OK" if ok else "PROBLEMS FOUND")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
