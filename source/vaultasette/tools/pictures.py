#!/usr/bin/env python3
"""pictures.py: screens/*.png: pages of the program as test_screens.py found them on the C64 (screens.txt), and the notes
program's pages, read from its screen in VICE. needs Pillow, and VICE_DATA for the letters
and the colours (VICE's own files)

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import glob, os, re, tempfile
from PIL import Image
import dtbuild
from vicerun import TestVice, DATA

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'screens')
PAGES = ('backup: menu', 'backup: Pack it, on a slow machine', 'backup: every question', 'backup: the tape to be set', 'backup: RECORD and PLAY',
         'backup: it reads', 'backup: it is not packed', 'backup: done',
         'sides: to be wound back', 'sides: the next side',
         'restore: four drives', 'restore: to a file', 'restore: no drive can take it', 'restore: all of it back')
RGB = [tuple(int(x, 16) for x in l.split()[:3]) for l in open(os.path.join(DATA, 'C64', 'pepto-pal.vpl')) if re.match(r'[0-9A-Fa-f]{2} ', l)]


def draw(font, border, back, cells):
    """352 x 232: the screen and 16 pixels of border. cells: 1,000 of (code, colour)"""
    p = Image.new('RGB', (352, 232), RGB[border])
    for i, (c, k) in enumerate(cells):
        for y in range(8):
            b = font[8 * c + y]
            for x in range(8):
                p.putpixel((16 + i % 40 * 8 + x, 16 + i // 40 * 8 + y), RGB[k if b >> 7 - x & 1 else back])
    return p


def saved():
    """screens.txt: {a page's name: (border, background, its cells)}"""
    out = {}
    for t in open(os.path.join(HERE, 'screens.txt')).read().split('\n== '):
        name, first, *rows = t.removeprefix('== ').rstrip('\n').split('\n')
        m = re.match(r'border (\w), background (\w), letters 16, picture 1', first)
        cells = [(32, 0)] * 1000
        for a, b in zip(rows[::2], rows[1::2]):
            for x, (c, k) in enumerate(zip(a[3:43], b[3:43])):
                code = ord(c) - 96 if 'a' <= c <= 'z' else 0 if c == '@' else ord(c) - 0x2800 if ord(c) >= 0x2800 else ord(c)
                k = int(k, 36) if k != ' ' else 0
                cells[40 * int(a[:2]) + x] = code | (k & 16) << 3, k & 15
        out[name] = m and (int(m[1], 16), int(m[2], 16), cells)
    return out


def notes():
    """the notes program's pages from its screen"""
    prg, s, pages = dtbuild.notes()
    f = os.path.join(tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP')), 'notes.prg')
    open(f, 'wb').write(prg)
    tv, out = TestVice(f, extra=['-autostartprgmode', '1']), []
    try:
        tv.v.checkpoint(s['key'])
        for t, _ in pages:
            while bytes(tv.v.read(0x400 + 40 + 18, 21)) != bytes(c | 0x80 for c in dtbuild.scr(t.rjust(21))):
                tv.v.run()
            sc, co = tv.v.read(0x400, 1000), tv.v.read(0xd800, 1000)
            out.append((0, 0, [(c, k & 15) for c, k in zip(sc, co)]))
            tv.v.feed(b' ')
    finally:
        tv.close()
    return out


def sheet(ps, size, name):
    """two in a row, with 8 pixels between them"""
    w, h = 352 * size, 232 * size
    out = Image.new('RGB', (2 * w + 8, (len(ps) + 1) // 2 * (h + 8) - 8), (96, 96, 96))
    for i, p in enumerate(ps):
        out.paste(p.resize((w, h), Image.NEAREST), (i % 2 * (w + 8), i // 2 * (h + 8)))
    out.save(os.path.join(OUT, name), optimize=True)
    print(name, out.size)


if __name__ == '__main__':
    rom = [f for f in glob.glob(os.path.join(DATA, 'C64', 'chargen*')) if '901225' in f][0]
    font = open(rom, 'rb').read()[2048:]        # (the set with small letters)
    s = saved()
    sheet([draw(font, *s[k]) for k in PAGES], 2, 'vaultasette-screens.png')
    sheet([draw(font, *p) for p in notes()], 1, 'notes-screens.png')
