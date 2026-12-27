#!/usr/bin/env python3
# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
import sys, os, random, time
sys.path.insert(0, os.path.dirname(__file__))
from c64emu import Disk, run_prg

B = os.path.join(os.path.dirname(__file__), '..', 'bin')
GEN = os.path.join(B, 'patchgen.prg'); APP = os.path.join(B, 'patchapply.prg')

def ref_apply(orig, patch):
    """Independent reference decoder of the patch format."""
    out = bytearray(); i = 0; cur = 0; moves = 0
    def fill(t):
        nonlocal cur
        assert t >= cur, 'backwards'
        assert t == cur or len(orig) >= t; out.extend(orig[cur:t]); cur = t
    while True:
        b = patch[i]; i += 1
        if b != 0x80: out.append(b); cur += 1; continue
        ind = patch[i]; i += 1
        if ind == 0x80: out.append(0x80); cur += 1
        elif ind == 0x08: fill(patch[i]); i += 1
        elif ind == 0x10: fill(int.from_bytes(patch[i:i+2], 'little')); i += 2
        elif ind == 0x20: fill(int.from_bytes(patch[i:i+4], 'little')); i += 4
        elif ind == 0x40:
            s = int.from_bytes(patch[i:i+4], 'little'); l = int.from_bytes(patch[i+4:i+6], 'little'); i += 6
            out.extend(orig[s:s+l]); cur += l; moves += 1
        elif ind == 0xFF:
            n = int.from_bytes(patch[i:i+4], 'little'); o = int.from_bytes(patch[i+4:i+8], 'little')
            ms = int.from_bytes(patch[i+8:i+10], 'little'); os_ = int.from_bytes(patch[i+10:i+12], 'little')
            fill(n)
            assert o == len(orig) and os_ == sum(orig) & 0xFFFF, 'orig check'
            assert ms == sum(out) & 0xFFFF and n == len(out), 'mod check'
            assert i + 12 == len(patch), 'trailing bytes'
            return bytes(out), moves
        else: raise Exception('bad indicator %02x' % ind)

def run_case(name, orig, mod, reu_kb=0, apply_reu=None, echo=False):
    if apply_reu is None: apply_reu = reu_kb
    d = Disk(); d.files['ORIG'] = [orig, 'PRG']; d.files['MOD'] = [mod, 'PRG']
    t = time.time()
    c, n1 = run_prg(GEN, d, ['ORIG', 'MOD', 'PATCH'], reu_kb, echo)
    scr1 = ''.join(c.screen)
    assert 'PATCH' in d.files, 'no patch written:\n' + scr1
    patch = d.files['PATCH'][0]
    assert d.files['PATCH'][1] == 'SEQ'
    out, moves = ref_apply(orig, patch)
    assert out == mod, 'reference apply mismatch'
    c2, n2 = run_prg(APP, d, ['ORIG', 'PATCH', 'NEW'], apply_reu, echo)
    scr2 = ''.join(c2.screen)
    assert d.files['NEW'][0] == mod, 'PATCHAPPLY output mismatch\n' + scr2
    assert 'VERIFIED OK' in scr2 and 'MATCHES PATCH' in scr2, scr2
    # inputs untouched
    assert d.files['ORIG'][0] == orig and d.files['MOD'][0] == mod
    assert c.m[1] == 0x37 and c2.m[1] == 0x37
    mode = 'STREAM' if 'STREAMING' in scr1 else ('REU' if 'IN REU' in scr1 else 'RAM')
    print('%-34s orig %6d mod %6d -> patch %6d  moves %3d  gen:%-6s  %.1fM+%.1fM instr  %.0fs'
          % (name, len(orig), len(mod), len(patch), moves, mode, n1/1e6, n2/1e6, time.time()-t))
    return patch, scr1, scr2

def code(n, seed):
    r = random.Random(seed)
    ops = [0xA9, 0x8D, 0x20, 0x4C, 0xD0, 0xF0, 0xE8, 0xC8, 0x60, 0xBD, 0x9D, 0x80, 0x00]
    b = bytearray()
    while len(b) < n:
        op = r.choice(ops); b.append(op)
        b += bytes(r.randrange(256) for _ in range(r.choice((0, 1, 2))))
    return bytes(b[:n])

if __name__ == '__main__':
    which = sys.argv[1:] or ['all']
    o = code(6000, 1)
    def want(k): return 'all' in which or k in which
    if want('basic'):
        m = bytearray(o); m[10] = 0x80; m[11] ^= 0xFF; m[300] = 0x12; m[4000:4010] = b'HELLO WRLD'
        run_case('small edits incl $80', o, bytes(m))
        run_case('identical files', o, o)
        run_case('append 100 bytes', o, o + code(100, 9))
        run_case('truncate', o, o[:5000])
        run_case('modified longer, all $80', b'\x01\x02', b'\x80' * 300)
        run_case('empty-ish original', b'\x00', code(500, 4))
    if want('move'):
        ins = o[:1000] + code(37, 5) + o[1000:]
        run_case('insert 37 bytes (shift)', o, ins)
        blk = o[2000:2600]; rest = o[:2000] + o[2600:]
        moved = rest[:4500] + blk + rest[4500:]
        run_case('relocate 600-byte block', o, moved)
        m = bytearray(moved); m[100] ^= 1; m[5000] ^= 0x55
        run_case('relocate + edits', o, bytes(m))
        run_case('relocate (REU 512K)', o, moved, reu_kb=512)
    if want('big'):
        big = code(41000, 7)
        mb = bytearray(big); mb[20000:20005] = b'\x80\x80ABC'; mb[40990] = 0
        run_case('41K, no REU -> stream gen', big, bytes(mb))
        run_case('41K with REU 128K', big, bytes(mb), reu_kb=128)
    if want('huge'):
        h = code(70000, 8); hm = bytearray(h); hm[66000:66010] = b'0123456789'; hm[5] = 1
        run_case('70K (32-bit offsets), REU', h, bytes(hm), reu_kb=256)
    print('ALL OK')

def extra():
    # 70K without REU: both programs stream
    h = code(70000, 8); hm = bytearray(h); hm[66000:66010] = b'0123456789'; hm[5] = 1; hm = bytes(hm)
    _, s1, s2 = run_case('70K no REU (gen+apply stream)', h, hm)
    assert 'REST FROM DISK' in s2
    # REU fits original but not both -> modified goes to RAM, moves still work
    o = code(120000 - 30000, 3)[:60000]
    big_o = o + code(60000, 11)            # 120000 bytes > 64K: no moves; just check placement
    m2 = big_o[:30000]
    _, s1, _ = run_case('REU 128K: orig REU, mod RAM', big_o, m2, reu_kb=128)
    assert 'ORIGINAL IN REU, MODIFIED IN RAM' in s1, s1
    # patch with moves cannot be applied in streaming mode -> clean error
    o = code(6000, 1); moved = o[3000:] + o[:3000]
    d = Disk(); d.files['ORIG'] = [o, 'PRG']; d.files['MOD'] = [moved, 'PRG']
    run_prg(GEN, d, ['ORIG', 'MOD', 'PATCH'], 0, False)
    # refuse to overwrite an existing file
    d.files['NEW'] = [b'KEEP', 'PRG']
    c, _ = run_prg(APP, d, ['ORIG', 'PATCH', 'NEW'], 0, False)
    s = ''.join(c.screen); assert '63,FILE EXISTS' in s and d.files['NEW'][0] == b'KEEP', s
    c, _ = run_prg(GEN, d, ['ORIG', 'MOD', 'PATCH'], 0, False)
    s = ''.join(c.screen); assert '63,FILE EXISTS' in s, s
    # missing input
    c, _ = run_prg(GEN, d, ['NOPE', 'MOD', 'P2'], 0, False)
    s = ''.join(c.screen); assert '62,FILE NOT FOUND' in s and 'P2' not in d.files, s
    # wrong original -> warning
    d.files['OTHER'] = [code(6000, 2), 'PRG']
    c, _ = run_prg(APP, d, ['OTHER', 'PATCH', 'NEW2'], 0, False)
    s = ''.join(c.screen); assert 'NOT THE FILE' in s, s
    print('error handling OK')
    # fuzz
    r = random.Random(42)
    for i in range(12):
        o = code(r.randrange(50, 4000), 100 + i); m = bytearray(o)
        for _ in range(r.randrange(1, 6)):
            k = r.randrange(4); p = r.randrange(len(m) + 1)
            if k == 0: m[p:p] = code(r.randrange(1, 60), r.random())
            elif k == 1: del m[p:p + r.randrange(1, 80)]
            elif k == 2 and len(m) > 200:
                a = r.randrange(len(m) - 100); blk = m[a:a + 100]; del m[a:a + 100]; q = r.randrange(len(m) + 1); m[q:q] = blk
            else:
                for _ in range(r.randrange(1, 20)):
                    if m: m[r.randrange(len(m))] = r.choice((0x80, r.randrange(256)))
        run_case('fuzz %d' % i, o, bytes(m), reu_kb=r.choice((0, 256)))
    print('EXTRA OK')

if __name__ == '__main__' and 'extra' in sys.argv: extra()
