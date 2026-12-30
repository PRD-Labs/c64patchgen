#!/usr/bin/env python3
# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
"""Block-move detection on originals of 64 KB and more (needs an REU)."""
import sys, os, time; sys.path.insert(0, os.path.dirname(__file__))
from test import code, ref_apply, GEN, APP
from c64emu import Disk, run_prg

def case(name, o, m, gen_reu, expect_moves=True, expect_msg=None):
    t = time.time()
    d = Disk(); d.files['ORIG'] = [o, 'PRG']; d.files['MOD'] = [m, 'PRG']
    c, n = run_prg(GEN, d, ['ORIG', 'MOD', 'PATCH'], gen_reu, False)
    s = ''.join(c.screen)
    p = d.files['PATCH'][0]; out, moves = ref_apply(o, p)
    assert out == m, 'reference decode mismatch'
    if expect_msg: assert expect_msg in s, s[-300:]
    assert (moves > 0) == expect_moves, (moves, s[-300:])
    srcs = []
    i = 0
    while i < len(p):   # list move sources, to show 24-bit offsets are used
        if p[i] == 0x80:
            ind = p[i+1]
            if ind == 0x40: srcs.append(int.from_bytes(p[i+2:i+6], 'little'))
            i += 2 + {0x80: 0, 8: 1, 16: 2, 32: 4, 0x40: 6, 0xFF: 12}[ind]
        else: i += 1
    for app_reu in (gen_reu, 0):
        d2 = Disk(); d2.files = {'ORIG': [o, 'PRG'], 'PATCH': [p, 'SEQ']}
        c2, _ = run_prg(APP, d2, ['ORIG', 'PATCH', 'NEW'], app_reu, False)
        s2 = ''.join(c2.screen)
        assert d2.files['NEW'][0] == m and 'VERIFIED OK' in s2, s2[-300:]
    print('%-44s patch %6d  moves %2d  max src %6d  %4.0fM instr %4.0fs' %
          (name, len(p), moves, max(srcs) if srcs else 0, n / 1e6, time.time() - t))

o = code(100000, 31)
# 2K block from 90K moved to 10K, 20 bytes inserted at 50K
blk = o[90000:92000]; r = o[:90000] + o[92000:]
m = r[:10000] + blk + r[10000:50000] + code(20, 5) + r[50000:]
case('100K: block 90K->10K + insert, REU 512K', o, m, 512)
case('70K: 20 bytes inserted at 1000, REU 256K', o[:70000], o[:1000] + code(20, 6) + o[1000:70000], 256)
# REU too small for the files plus the 4K index table: correct patch, no moves
o2 = code(120000, 32); m2 = o2[110000:117000]
case('120K+7K in 128K REU: no room for index', o2, m2, 128, expect_moves=False,
     expect_msg='NO REU ROOM FOR INDEX')
print('BIG OK')
