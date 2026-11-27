# SPDX-License-Identifier: GPL-2.0-or-later
import sys, struct
f = open(sys.argv[1], 'rb'); peb = 0x400000; pg = 0x4000
for i in [int(x) for x in sys.argv[2].split(',')]:
    f.seek(i * peb); b = f.read(peb); P = lambda p: b[p*pg:(p+1)*pg]
    v = P(1)[:32]; vol, lnum = struct.unpack('>II', v[8:16])
    lower = lambda n: 0 if n == 0 else 2*n - 1
    same = sum(P(2*n+2) == P(lower(n)) for n in range(127))
    inv  = sum(bytes(x ^ 0xff for x in P(2*n+2)[:64]) == P(lower(n))[:64] for n in range(127))
    print("PEB %d vol=%#x lnum=%d: upper page == its paired lower page for %d/127 pairs; inverted %d; page2[:16]=%s page0[:16]=%s"
          % (i, vol, lnum, same, inv, P(2)[:16].hex(), P(0)[:16].hex()))
