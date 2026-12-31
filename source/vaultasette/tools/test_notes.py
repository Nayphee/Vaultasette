#!/usr/bin/env python3
"""test_notes.py: the notes program in VICE: every page as notes.txt has it, on the screen and in its colours, each key,
no row written while the beam draws it, and the way out; PAL, NTSC, a C128

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
import dtbuild
from vicerun import TestVice, X64SC

CASES = {'PAL': {}, 'NTSC': {'ntsc': True}, 'C128': {'machine': X64SC.replace('x64sc', 'x128'), 'extra': ['-go64']}}


def run(k):
    prg, s, pages = dtbuild.notes()
    f = os.path.join(tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP')), 'notes.prg')
    open(f, 'wb').write(prg)
    o = dict(CASES[k])
    tv = TestVice(f, **{**o, 'extra': ['-autostartprgmode', '1'] + o.get('extra', [])})
    v, bad, seen, worst = tv.v, [], 0, 999
    n = len(pages)
    try:
        key, row = v.checkpoint(s['key']), None

        def look(want, how):
            nonlocal seen
            sc, co = v.read(0x400, 1000), v.read(0xd800, 1000)
            t, ls = pages[want]
            if bytes(c & 127 for c in sc[40 + 18:40 + 39]) != bytes(dtbuild.scr(t.rjust(21))):
                bad.append('%s: not the page %s' % (how, t))
            for i, l in enumerate(ls):
                c = {'#': 1, '!': 7}.get(l[:1], 15)
                l = l[1:] if c != 15 else l
                a = 40 * (4 + i)
                if bytes(sc[a:a + 40]) != bytes([32] + dtbuild.scr(l.ljust(38)) + [32]):
                    bad.append('%s: %s, line %d' % (how, t, i))
                if any(co[a + 1 + j] & 15 != c for j in range(38) if l.ljust(38)[j] != ' '):
                    bad.append('%s: %s, line %d: its colour' % (how, t, i))
            seen += 1

        def press(c, want, how):
            """the key, then each row's end against the beam"""
            nonlocal worst
            v.feed(c)
            row = v.checkpoint(s['show@s'])
            hits = 0
            for _ in range(40):
                hit = v.run(timeout=30)
                if row in hit:
                    line = v.registers()['LIN']
                    at = 51 + 8 * (4 + hits)            # (its first line)
                    if line < 220:
                        worst = min(worst, at - line)
                        if line >= at:
                            bad.append('%s: row %d written at line %d' % (how, hits, line))
                    hits += 1
                elif hits:
                    break
            v.delete(row)
            if hits != 17:
                bad.append('%s: %d rows' % (how, hits))
            look(want, how)

        v.run(timeout=60)
        look(0, 'the start')
        for i in range(1, n + 1):                       # all, and round
            press(b' ', i % n, 'SPACE')
        for c in (b'-', b'\x91', b'\x9d'):
            press(c, n - 1, 'back')
            press(b'C', 0, 'C')
        at = 0
        for c in b'\r+\x11\x1d':
            at += 1
            press(bytes([c]), at, 'on')
        press(b'\x13', 0, 'HOME')
        for i in range(1, n):
            press(b'%d' % (i % 10), i, 'number %d' % i)
        for c in b'Z/:':                               # no keys of its
            v.feed(bytes([c]))
            for _ in range(5):
                v.run(timeout=30)
            look(n - 1, 'key %c' % c)
        v.delete(key)
        end = v.checkpoint(0xe5cd)                      # (BASIC waits for a key)
        v.feed(b'Q')
        v.run(timeout=30)
        if b'\x12\x05\x01\x04\x19' not in bytes(v.read(0x400, 200)) or v.read(0xd020, 1)[0] & 15 != 14 or v.registers()['SP'] < 0xf0:
            bad.append('the way out')
    finally:
        tv.close()
    return '%-5s %d pages looked at, the beam %d lines behind at least' % (k, seen, worst), bad if seen > 30 else bad + ['too few looked at']


if __name__ == '__main__':
    wrong = 0
    with ProcessPoolExecutor(3) as p:
        for t, bad in p.map(run, sys.argv[1:] or CASES):
            print(t, 'ok' if not bad else 'WRONG: ' + '; '.join(bad[:8]), flush=True)
            wrong += bool(bad)
    sys.exit(wrong)
