# SPDX-License-Identifier: GPL-2.0-or-later
"""Decode the raw CHIP NAND backup (nand-XX.raw) without BCH correction.

Layouts follow u-boot/tools/sunxi-spl-image-builder.c (which mirrors the NFC):
 - boot0 (SPL, BootROM format): 1 step of 1024 B per page, data+4 user+112 ECC
   bytes interleaved at page start, scrambled with seed 0x4a80 on every page.
 - normal (NTC/mainline driver, ECC 56/1024): 16 steps; data contiguous in the
   main area, per step 4 user + 98 ECC bytes in the OOB; each step's
   data+user+ECC stream scrambled with seeds[page % 128] (restart per step).
Raw bitflips are left in place (no BCH), so expect a few wrong bits per page.

usage: nanddec.py <backup dir> <cmd> ...
  spl <block>                 -> decoded SPL bytes to stdout (binary)
  data <block> [npages]       -> decoded data of a normal-ECC block to stdout
  ubi <block> [<block> ...]   -> print UBI EC/VID headers and page usage
"""
import struct
import sys
from pathlib import Path

PAGE, OOB, PPB, BPC = 16384, 1664, 256, 32
RAW = PAGE + OOB
SEEDS = [
    0x2b75, 0x0bd0, 0x5ca3, 0x62d1, 0x1c93, 0x07e9, 0x2162, 0x3a72,
    0x0d67, 0x67f9, 0x1be7, 0x077d, 0x032f, 0x0dac, 0x2716, 0x2436,
    0x7922, 0x1510, 0x3860, 0x5287, 0x480f, 0x4252, 0x1789, 0x5a2d,
    0x2a49, 0x5e10, 0x437f, 0x4b4e, 0x2f45, 0x216e, 0x5cb7, 0x7130,
    0x2a3f, 0x60e4, 0x4dc9, 0x0ef0, 0x0f52, 0x1bb9, 0x6211, 0x7a56,
    0x226d, 0x4ea7, 0x6f36, 0x3692, 0x38bf, 0x0c62, 0x05eb, 0x4c55,
    0x60f4, 0x728c, 0x3b6f, 0x2037, 0x7f69, 0x0936, 0x651a, 0x4ceb,
    0x6218, 0x79f3, 0x383f, 0x18d9, 0x4f05, 0x5c82, 0x2912, 0x6f17,
    0x6856, 0x5938, 0x1007, 0x61ab, 0x3e7f, 0x57c2, 0x542f, 0x4f62,
    0x7454, 0x2eac, 0x7739, 0x42d4, 0x2f90, 0x435a, 0x2e52, 0x2064,
    0x637c, 0x66ad, 0x2c90, 0x0bad, 0x759c, 0x0029, 0x0986, 0x7126,
    0x1ca7, 0x1605, 0x386a, 0x27f5, 0x1380, 0x6d75, 0x24c3, 0x0f8e,
    0x2b7a, 0x1418, 0x1fd1, 0x7dc1, 0x2d8e, 0x43af, 0x2267, 0x7da3,
    0x4e3d, 0x1338, 0x50db, 0x454d, 0x764d, 0x40a3, 0x42e6, 0x262b,
    0x2d2e, 0x1aea, 0x2e17, 0x173d, 0x3a6e, 0x71bf, 0x25f9, 0x0a5d,
    0x7c57, 0x0fbe, 0x46ce, 0x4939, 0x6b17, 0x37bb, 0x3e91, 0x76db,
]
BROM_SEED = 0x4a80
ECC_NORMAL = 98    # ceil(56*14/8), even
ECC_BOOT0 = 112    # 64*14/8


def lfsr(state, count):
    state &= 0x7fff
    for _ in range(count):
        state = ((state >> 1) | (((state ^ (state >> 1)) & 1) << 14)) & 0x7fff
    return state


_streams = {}


def stream(seed, n):
    key = (seed, n)
    if key not in _streams:
        s, out = lfsr(seed, 15), bytearray(n)
        for i in range(n):
            out[i] = s & 0xff
            s = lfsr(s, 8)
        _streams[key] = bytes(out)
    return _streams[key]


def xor(a, b):
    return bytes(x ^ y for x, y in zip(a, b))


class Dump:
    def __init__(self, d):
        self.d = Path(d)

    def raw_page(self, block, page):
        with open(self.d / ("nand-%02x.raw" % (block // BPC)), "rb") as f:
            f.seek(((block % BPC) * PPB + page) * RAW)
            return f.read(RAW)

    def erased(self, raw):
        return raw.count(0xff) == len(raw)

    def boot0_page(self, raw):
        n = 1024 + 4 + ECC_BOOT0
        dec = xor(raw[:n], stream(BROM_SEED, n))
        return dec[:1024], dec[1024:1028]

    def normal_page(self, raw, page):
        st = stream(SEEDS[page % 128], 1024 + 4 + ECC_NORMAL)
        data, user = bytearray(), bytearray()
        for i in range(16):
            data += xor(raw[i * 1024:(i + 1) * 1024], st[:1024])
            o = PAGE + i * (4 + ECC_NORMAL)
            user += xor(raw[o:o + 4], st[1024:1028])
        return bytes(data), bytes(user)


def ec_hdr(b):
    if b[:4] != b"UBI#":
        return None
    ver, ec, vid, data, seq = struct.unpack(">B3xQIII", b[4:28])
    return "EC v%d ec=%d vid_off=%d data_off=%d image_seq=0x%08x" % (ver, ec, vid, data, seq)


def vid_hdr(b):
    if b[:4] != b"UBI!":
        return None
    ver, vtype, copy, compat, vol, lnum, dsize, used, dpad, dcrc, sq = struct.unpack(">BBBBII4xIIII4xQ", b[4:48])
    return "VID vol=0x%x lnum=%d type=%d copy=%d data_size=%d used_ebs=%d sqnum=%d" % (vol, lnum, vtype, copy, dsize, used, sq)


def main():
    dump, cmd, args = Dump(sys.argv[1]), sys.argv[2], sys.argv[3:]
    if cmd == "spl":
        out = bytearray()
        for p in range(PPB):
            raw = dump.raw_page(int(args[0]), p)
            if dump.erased(raw):
                break
            out += dump.boot0_page(raw)[0]
        sys.stdout.buffer.write(out)
    elif cmd == "data":
        blk, n = int(args[0]), int(args[1]) if len(args) > 1 else PPB
        for p in range(n):
            raw = dump.raw_page(blk, p)
            sys.stdout.buffer.write(b"\xff" * PAGE if dump.erased(raw) else dump.normal_page(raw, p)[0])
    elif cmd == "ubi":
        for blk in map(int, args):
            used = [p for p in range(PPB) if not dump.erased(dump.raw_page(blk, p))]
            info = ["block %4d: %3d written pages (first %s, last %s)" % (
                blk, len(used), used[0] if used else "-", used[-1] if used else "-")]
            for p in used[:3]:
                data, user = dump.normal_page(dump.raw_page(blk, p), p)
                h = ec_hdr(data) or vid_hdr(data)
                if not h:
                    h = "data %r" % data[:24]
                info.append("    page %d: %s" % (p, h))
            print("\n".join(info), flush=True)


if __name__ == "__main__":
    main()
