# SPDX-License-Identifier: GPL-2.0-or-later
import struct, sys
f = open(sys.argv[1], 'rb'); peb = int(sys.argv[2], 0); n = int(sys.argv[3])
import os; size = os.path.getsize(sys.argv[1]); print("file", size, "bytes =", size / peb, "PEBs of", hex(peb))
for i in range(n):
    f.seek(i * peb); ec = f.read(64)
    if ec[:4] != b'UBI#': print(i, "no EC hdr", ec[:8].hex()); continue
    ver, = struct.unpack('>B', ec[4:5]); cnt, vho, do, seq = struct.unpack('>QIII', ec[8:28])
    f.seek(i * peb + vho); v = f.read(64)
    line = "PEB %d: EC=%d vid_hdr_off=%d data_off=%d image_seq=%#x" % (i, cnt, vho, do, seq)
    if v[:4] == b'UBI!':
        vt, cf, compat, vol_id, lnum = struct.unpack('>BBBII', v[5:16])
        data_size, used_ebs, data_pad = struct.unpack('>III', v[20:32])
        line += " | VID vol=%#x lnum=%d type=%d used_ebs=%d data_pad=%d" % (vol_id, lnum, vt, used_ebs, data_pad)
    else:
        line += " | no VID (%s)" % v[:4].hex()
    # where does non-0xFF data end inside this PEB?
    f.seek(i * peb); blk = f.read(peb); end = len(blk.rstrip(b'\xff'))
    line += " | last non-FF byte at %#x" % end
    print(line)
