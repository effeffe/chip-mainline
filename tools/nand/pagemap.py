# SPDX-License-Identifier: GPL-2.0-or-later
import sys
f = open(sys.argv[1], 'rb'); peb = 0x400000; pg = 0x4000
for i in [int(x) for x in sys.argv[2].split(',')]:
    f.seek(i * peb); blk = f.read(peb)
    used = [p for p in range(peb // pg) if blk[p*pg:(p+1)*pg].strip(b'\xff')]
    def dist3_group(p, last=255):
        return 0 if (p == 0 or p & 1) else 1
    g1 = [p for p in used if dist3_group(p) == 1]
    print("PEB %d: %d used pages, first %s ... last %s; used pages that are dist3 UPPER (group 1): %d %s"
          % (i, len(used), used[:12], used[-4:], len(g1), g1[:10]))
