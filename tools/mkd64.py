#!/usr/bin/env python3
# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build a 35-track 1541 .d64 image: mkd64.py out.d64 "DISK NAME" ID file.prg[=NAME] ..."""
import sys, os
SPT = [21]*17 + [19]*7 + [18]*6 + [17]*5
def off(t, s): return (sum(SPT[:t-1]) + s) * 256
def pet(s, n): b = s.upper().encode('ascii')[:n]; return b + b'\xa0' * (n - len(b))

def build(out, name, did, files):
    img = bytearray(174848); used = {t: set() for t in range(1, 36)}
    used[18].update({0, 1})
    tracks = [t for t in range(17, 0, -1)] + [t for t in range(19, 36)]
    last = {}
    def alloc():
        for t in tracks:
            if len(used[t]) < SPT[t-1]:
                s = (last.get(t, -10) + 10) % SPT[t-1]
                while s in used[t]: s = (s + 1) % SPT[t-1]
                used[t].add(s); last[t] = s; return t, s
        raise Exception('disk full')
    entries = []
    for path, fname in files:
        data = open(path, 'rb').read()
        chunks = [data[i:i+254] for i in range(0, len(data), 254)] or [b'']
        secs = [alloc() for _ in chunks]
        for i, (c, (t, s)) in enumerate(zip(chunks, secs)):
            o = off(t, s)
            if i + 1 < len(secs): img[o], img[o+1] = secs[i+1]
            else: img[o], img[o+1] = 0, len(c) + 1
            img[o+2:o+2+len(c)] = c
        entries.append((fname, secs[0], len(secs)))
    # directory 18/1
    d = off(18, 1); img[d:d+2] = bytes([0, 0xFF])
    for i, (fn, (t, s), n) in enumerate(entries):
        e = d + i * 32
        img[e+2] = 0x82; img[e+3], img[e+4] = t, s
        img[e+5:e+21] = pet(fn, 16); img[e+30], img[e+31] = n & 0xFF, n >> 8
    # BAM 18/0
    b = off(18, 0); img[b:b+4] = bytes([18, 1, 0x41, 0])
    for t in range(1, 36):
        free = [s for s in range(SPT[t-1]) if s not in used[t]]
        bits = sum(1 << s for s in free)
        img[b+4*t:b+4*t+4] = bytes([len(free), bits & 0xFF, (bits >> 8) & 0xFF, (bits >> 16) & 0xFF])
    img[b+0x90:b+0xA0] = pet(name, 16); img[b+0xA0:b+0xA2] = b'\xa0\xa0'
    img[b+0xA2:b+0xA4] = pet(did, 2); img[b+0xA4] = 0xA0; img[b+0xA5:b+0xA7] = b'2A'
    img[b+0xA7:b+0xAB] = b'\xa0' * 4
    open(out, 'wb').write(img)

if __name__ == '__main__':
    files = []
    for a in sys.argv[4:]:
        p, _, n = a.partition('=')
        files.append((p, n or os.path.splitext(os.path.basename(p))[0]))
    build(sys.argv[1], sys.argv[2], sys.argv[3], files)
