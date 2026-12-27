# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
import sys, os; sys.path.insert(0, os.path.dirname(__file__))
from test import *
def gen_then_apply(name, o, m, gen_reu, app_reu):
    d = Disk(); d.files['ORIG'] = [o, 'PRG']; d.files['MOD'] = [m, 'PRG']
    t = time.time()
    run_prg(GEN, d, ['ORIG', 'MOD', 'PATCH'], gen_reu, False)
    p = d.files['PATCH'][0]; out, moves = ref_apply(o, p); assert out == m
    c, n = run_prg(APP, d, ['ORIG', 'PATCH', 'NEW'], app_reu, False)
    s = ''.join(c.screen)
    assert d.files['NEW'][0] == m and 'VERIFIED OK' in s and 'MATCHES PATCH' in s, s[-400:]
    rw = s.split('REWINDS:')[1].split()[0] if 'REWINDS:' in s else '0'
    info = [l for l in s.splitlines() if 'FIRST' in l or 'ORIGINAL IN' in l]
    print('%-40s patch %5d moves %2d rewinds %s  %.1fM instr %.0fs | %s' % (name, len(p), moves, rw, n/1e6, time.time()-t, info[-1].strip() if info else ''))
o = code(60000, 21)
# insertion near the start: every move source is ahead of the read point
gen_then_apply('60K insert 20 @1000, apply no REU', o, o[:1000] + code(20, 2) + o[1000:], 128, 0)
# block from 50K moved to 5K, block from 10K moved to 55K: backward reads beyond 44K
a = o[50000:52000]; b = o[10000:11000]
r = o[:10000] + o[11000:50000] + o[52000:]
m = r[:5000] + a + r[5000:54000] + b + r[54000:]
gen_then_apply('60K two relocations, apply no REU', o, m, 128, 0)
gen_then_apply('60K two relocations, apply REU', o, m, 128, 128)
# small file: everything fits, same patch path as before
s = code(6000, 1); blk = s[2000:2600]; rr = s[:2000] + s[2600:]
gen_then_apply('6K relocation, apply no REU', s, rr[:4500] + blk + rr[4500:], 0, 0)
# 70K, no REU anywhere (stream gen, partial apply)
h = code(70000, 8); hm = bytearray(h); hm[66000:66010] = b'0123456789'; hm[5] = 1
gen_then_apply('70K edits, no REU anywhere', h, bytes(hm), 0, 0)
print('NO-REU APPLY OK')
