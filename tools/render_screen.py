# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
import sys, os; sys.path.insert(0, os.path.dirname(__file__))
from PIL import Image, ImageDraw, ImageFont
from c64emu import Disk, run_prg, C64, load_prg
from logo2c64 import PEPTO
def fake_rom():
    """Stand-in for the C64 character ROM (codes 0-63) so text shows in previews."""
    f = ImageFont.load_default(); rom = bytearray(512)
    for code in range(64):
        ch = '@' if code == 0 else chr(code + 64) if code < 32 else chr(code)
        im = Image.new('1', (8, 8), 0); ImageDraw.Draw(im).text((1, -2), ch, 1, font=f)
        for r in range(8):
            rom[code*8+r] = sum((im.getpixel((x, r)) and 1) << (7 - x) for x in range(8))
    return rom
def render(m, out, scale=2):
    d018, d016 = m[0xD018], m[0xD016]; cs = (d018 & 0x0E) * 0x400; mc = d016 & 0x10
    bg, c1, c2 = m[0xD021] & 15, m[0xD022] & 15, m[0xD023] & 15
    im = Image.new('RGB', (320 + 64, 200 + 64), PEPTO[m[0xD020] & 15]); px = im.load()
    for row in range(25):
        for col in range(40):
            code = m[0x400 + row*40 + col]; colr = m[0xD800 + row*40 + col] & 15
            for r in range(8):
                b = m[cs + code*8 + r]
                for x in range(8):
                    if mc and colr & 8:
                        v = (b >> (6 - (x & 6))) & 3; c = [bg, c1, c2, colr & 7][v]
                    else:
                        c = colr if b >> (7 - x) & 1 else bg
                    px[32 + col*8 + x, 32 + row*8 + r] = PEPTO[c]
    im.resize((im.width*scale, im.height*scale), Image.NEAREST).save(out)
if __name__ == '__main__':
    rom = fake_rom()
    for name in ('patchgen', 'patchapply'):
        d = Disk(); d.files['A'] = [bytes(range(256))*4, 'PRG']; d.files['B'] = [bytes(range(256))*4, 'PRG']
        root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
        prg = open(os.path.join(root, 'bin', '%s.prg' % name), 'rb').read()
        c = C64(d, 0, ['A', 'B', 'C'], echo=False); c.m[0xD000:0xD200] = rom
        c.m[0xD018] = 0x15; c.m[0xD016] = 0xC8; c.m[0xD020] = 14; c.m[0xD021] = 6; c.m[0x286] = 14
        load_prg(c, prg); c.run(2061)
        snap = bytearray(c.snap); render(snap, 'title_%s.png' % name)
        print(name, 'after exit: D018=%02X D016=%02X border=%d bg=%d text=%d $01=%02X' % (c.m[0xD018], c.m[0xD016], c.m[0xD020], c.m[0xD021], c.m[0x286], c.m[1]))
        print(''.join(c.screen)[:200])
