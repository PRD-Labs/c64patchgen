#!/usr/bin/env python3
# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
"""Convert the PRD LABS logo into a C64 custom character set + screen maps.
This tool is GPL-3.0-or-later; the logo it converts, and its output, are not
(see TRADEMARKS.md). Use it with your own image for a modified version.
Emblem: multicolor characters (bg, $D022, $D023, per-cell colour).
Wordmark: hi-res characters (white).
Writes src/splash_data.asm and a preview PNG."""
import sys
import numpy as np
from PIL import Image

PEPTO = [(0,0,0),(255,255,255),(104,55,43),(112,164,178),(111,61,134),(88,141,67),(53,40,121),(184,199,111),
         (111,79,37),(67,57,0),(154,103,89),(68,68,68),(108,108,108),(154,210,132),(108,94,181),(149,149,149)]
# logo colour classes
LOGO = {'bg':(32,36,37),'white':(238,238,232),'red':(134,0,0),'green':(10,100,10),'blue':(0,67,166)}
CLS = list(LOGO)

def classify(img):
    a = np.array(img.convert('RGB')).astype(int)
    d = np.stack([np.abs(a - np.array(LOGO[c])).sum(2) for c in CLS], 2)
    return d.argmin(2)              # index into CLS

def mode_resample(cls, x0, y0, w, h, ow, oh, ncls=5, minfrac=None):
    """Downsample class map region to ow x oh by majority vote."""
    out = np.zeros((oh, ow), int)
    for j in range(oh):
        for i in range(ow):
            xa = x0 + i * w / ow; xb = x0 + (i + 1) * w / ow
            ya = y0 + j * h / oh; yb = y0 + (j + 1) * h / oh
            box = cls[int(ya):max(int(ya)+1, int(yb)), int(xa):max(int(xa)+1, int(xb))]
            cnt = np.bincount(box.ravel(), minlength=ncls)
            if minfrac is not None:
                # favour ink: any non-bg class with >= minfrac wins
                ink = cnt[1:]; k = ink.argmax()
                out[j, i] = k + 1 if ink[k] >= minfrac * box.size else 0
            else:
                out[j, i] = cnt.argmax()
    return out

def build(path, out_asm, out_png, blue_shared):
    cls = classify(Image.open(path))
    # emblem 12x14 cells, wordmark 24x3 cells
    EW, EH = 12, 14
    WW, WH = 24, 3
    ex0, ey0, ew, eh = 327, 221, 370, 423
    wx0, wy0, ww, wh = 136, 683, 752, 81
    # emblem: 48 x 112 multicolor pixels; image scaled to 96 hires px wide
    eh_px = round(eh * 96 / ew)                       # ~110 rows
    em = mode_resample(cls, ex0, ey0, ew, eh, EW * 4, eh_px, minfrac=0.34)
    pad = (EH * 8 - eh_px) // 2
    emb = np.zeros((EH * 8, EW * 4), int); emb[pad:pad + eh_px] = em
    # wordmark: 192 x ~20 hires pixels
    wh_px = round(wh * 192 / ww)
    wm = mode_resample(cls, wx0, wy0, ww, wh, WW * 8, wh_px, minfrac=0.40)
    padw = (WH * 8 - wh_px) // 2
    wrd = np.zeros((WH * 8, WW * 8), int); wrd[padw:padw + wh_px] = (wm > 0)

    # palette plan
    BG, WHITE, RED, GREEN, BLUE = 0, 1, 2, 5, 6
    if blue_shared:
        d022, d023 = WHITE, 14          # light blue shared; red/green per cell
        shared = {'white': 1, 'blue': 2}; percell = ['red', 'green']
    else:
        d022, d023 = WHITE, GREEN       # green shared; red/blue per cell
        shared = {'white': 1, 'green': 2}; percell = ['red', 'blue']
    cellcol = {'red': RED, 'green': GREEN, 'blue': BLUE}

    chars = {}; charlist = []
    def charcode(b):
        b = tuple(b)
        if b not in chars:
            chars[b] = 64 + len(charlist); charlist.append(b)
        return chars[b]
    blank = charcode([0] * 8)

    emap = []; ecol = []
    for cy in range(EH):
        for cx in range(EW):
            cell = emb[cy*8:cy*8+8, cx*4:cx*4+4]
            names = [[CLS[v] for v in row] for row in cell]
            cnt = {p: sum(r.count(p) for r in names) for p in percell}
            pc = max(percell, key=lambda p: cnt[p])
            rows = []
            for r in names:
                byte = 0
                for n in r:
                    if n == 'bg': v = 0
                    elif n in shared: v = shared[n]
                    elif n == pc: v = 3
                    else: v = 0                     # the other per-cell colour: drop
                    byte = (byte << 2) | v
                rows.append(byte)
            emap.append(charcode(rows)); ecol.append(8 | cellcol[pc])
    wmap = []
    for cy in range(WH):
        for cx in range(WW):
            cell = wrd[cy*8:cy*8+8, cx*8:cx*8+8]
            rows = [int(''.join('1' if v else '0' for v in r), 2) for r in cell]
            wmap.append(charcode(rows))
    n = len(charlist)
    if n > 192: raise SystemExit('too many characters: %d' % n)

    # ---------- preview (MC pixels double width) ----------
    S = 3
    pv = Image.new('RGB', (40 * 8, 18 * 8), PEPTO[0]); px = pv.load()
    def put(x, y, c):
        px[x, y] = PEPTO[c]
    for cy in range(EH):
        for cx in range(EW):
            code = emap[cy*EW+cx]; data = charlist[code-64]; cc = ecol[cy*EW+cx] & 7
            for r in range(8):
                for k in range(4):
                    v = (data[r] >> (6 - 2*k)) & 3
                    col = [BG, d022, d023, cc][v]
                    for dx in range(2): put((14+cx)*8 + k*2 + dx, cy*8 + r, col)
    for cy in range(WH):
        for cx in range(WW):
            data = charlist[wmap[cy*WW+cx]-64]
            for r in range(8):
                for k in range(8):
                    if data[r] >> (7-k) & 1: put((8+cx)*8 + k, (EH+1+cy)*8 + r, WHITE)
    pv.resize((pv.width * S, pv.height * S), Image.NEAREST).save(out_png)

    with open(out_asm, 'w') as f:
        f.write('; generated by tools/logo2c64.py from the PRD LABS logo - do not edit\n')
        f.write('; PRD LABS logo. Copyright (C) 2026 PRD LABS. All rights reserved.\n')
        f.write('; NOT covered by the GPL: see TRADEMARKS.md\n')
        f.write('; SPDX-License-Identifier: LicenseRef-PRD-LABS-Logo\n')
        f.write('LOGO_NCHARS = %d\nLOGO_D022 = %d\nLOGO_D023 = %d\n' % (n, d022, d023))
        f.write('LOGO_EW = %d\nLOGO_EH = %d\nLOGO_WW = %d\nLOGO_WH = %d\n' % (EW, EH, WW, WH))
        def dump(label, data):
            f.write(label + '\n')
            for i in range(0, len(data), 16):
                f.write('        !byte ' + ','.join('$%02X' % v for v in data[i:i+16]) + '\n')
        dump('logo_chars', [b for c in charlist for b in c])
        dump('logo_emap', emap); dump('logo_ecol', ecol); dump('logo_wmap', wmap)
    return n

if __name__ == '__main__':
    # usage: logo2c64.py logo.jpg [out.asm] [preview.png]
    # default palette: white + light blue shared, red/green per character
    import os
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(root, 'src', 'splash_data.asm')
    png = sys.argv[3] if len(sys.argv) > 3 else os.path.join(root, 'title_screen.png')
    print('chars', build(sys.argv[1], out, png, True))
