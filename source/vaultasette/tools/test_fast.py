#!/usr/bin/env python3
"""test_fast.py: the fast writer (src/fast.asm, src/drive.asm) on VICE's true drives: every block compared, those that
were not to be touched too; which way they were written; and what it does when a transfer or the drive goes wrong

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, random, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape, test_restore as T
from vicerun import TestVice, X64SC

KERNAL = os.environ.get('DT_KERNAL')
CASES = {   # drive, kind, the tracks kept, options
    '1541': ('1541', 0, (1, 18, 35), {}),
    '1541, zones': ('1541', 0, (17, 24, 25, 31), {}),
    '1541-II': ('1542', 0, (2, 30), {}),
    '1570': ('1570', 0, (1, 35), {}),
    '1571, one side': ('1571', 0, (1, 20), {}),
    '1571, two sides': ('1571', 1, (1, 35, 36, 70), {}),
    '1571CR, two sides': ('1573', 1, (18, 53), {'machine': 'x128'}),
    'NTSC': ('1541', 0, (1, 18), {'ntsc': 1}),
    'C128': ('1571', 0, (1, 18), {'machine': 'x128'}),
    'unused blocks left': ('1541', 0, (3, 4), {'some': 1}),
    'a byte wrong on the way': ('1541', 0, (1, 2), {'flip': 1}),
    'a byte wrong each time': ('1541', 0, (1,), {'flip': 99}),
    'write protected': ('1541', 0, (1,), {'ro': 1}),
    'its code never answers': ('1541', 0, (1,), {'hang': 1}),
    'a packet cut short': ('1541', 0, (1,), {'cut': 1}),
    'another ROM': ('1541', 0, (1,), {'rom': 7}),
    'another ROM, 2': ('1571', 0, (1,), {'rom': 0}),
}
if KERNAL:
    CASES['JiffyDOS in the C64'] = ('1541', 0, (1, 18), {'jd': 1})


STARTS = ['jobs, %d' % i for i in range(1, 5)] + ['speed', 'sums, 1541', 'sums, 1571']


def run(k):
    drive, kind, keep, o = CASES[k]
    t = time.time()
    img = T.disk(kind, (35, 70)[kind], 1, 5)
    un = T.but(kind, (35, 70)[kind], *keep)
    if 'some' in o:                             # (every third block of those tracks not used either)
        un |= {i for i in range(683) if i % 3 == 0}
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    ps, _ = tape.tape(img, 'turbo', None if 'jd' in o else dtbuild.boot('turbo'), tape.pack6502, unused=un, **({} if 'jd' in o else {'leader': 0x800}))
    tp, tg = d + '/t.tap', d + '/t.d' + ('64', '71')[kind]
    tape.tap_write(tp, ps, 'ntsc' in o)
    blank = T.blank(kind, (35, 70)[kind])
    open(tg, 'wb').write(blank)
    if 'ro' in o:
        os.chmod(tg, 0o444)
    r = object.__new__(T.Run)
    ex = ['-drive8type', drive, '-8', tg, '-drive8truedrive']
    if 'jd' in o:                               # (its KERNAL has no tape: the tape's program is put in by the backup program)
        import test_backup as TB
        b = TB.Back(d, tg, drive, True, play=tp, extra=('-kernal', KERNAL))
        b.key('\x87')
        r.tv, r.v, r.s = b.tv, b.v, dtbuild.restorer()[1]
        r.play(b.deck)
    else:
        r.tv = TestVice(tp, ntsc='ntsc' in o, extra=ex + ['-go64'] * ('machine' in o), machine=X64SC.replace('x64sc', o.get('machine', 'x64sc')))
        r.v, r.s = r.tv.v, dtbuild.restorer()[1]
    said, flips, agains = '', 0, 0
    try:
        T.asked(r)
        if 'hang' in o:                         # (its code spoilt on the way: it ends at once and says nothing)
            r.until('fastok')
            r.v.write(r.s['drvcode'], b'\xa9\1\x4c\x69\xf9')
        if 'rom' in o:                          # (as if the drive's ROM had a lower byte there: not the controller we know)
            r.until('fastok')
            a = r.s['fsig'] + o['rom']
            r.v.write(a, bytes([r.v.read(a, 1)[0] + 1]))
        if 'cut' in o:                          # (the third packet's end never goes out: the drive waits for it)
            for _ in range(3):
                r.until('mkpkt')
            r.until('fsend')                    # (the command)
            r.until('fsend')
            r.until('fsend')
            a = r.s['fsend@b']                  # (its last 200 bytes left out)
            r.until(a)                          # (each more it sends is taken for them; ATN frees the drive)
            r.v.cmd(0x32, bytes([0, 1, 0, 3, next(i for i, m in r.v.regname.items() if m == 'Y') if r.v.registers() else 0, 200, 0]))
        while flips < o.get('flip', 0):         # (a bit of a packet turned over once its sums are made)
            if r.until('fcmd', 'write@slow', 'bye', timeout=70) != 'fcmd':
                break
            if r.v.read(r.s['fst'], 21).count(1) and r.v.registers()['A'] == 1:
                a = r.s['fpk'] + 60 + flips
                r.v.write(a, bytes([r.v.read(a, 1)[0] ^ 4]))
                flips += 1
                r.until('fsend')
        end = r.until('bye', 'bye2', 'diskerr', 'askagain', timeout=75)
        if end == 'diskerr':
            r.until('diskerr@k')
        said = T.text(r.v)
        fast = r.v.read(r.s['ffast'], 1)[0] == 0
    finally:
        r.close()
    got = open(tg, 'rb').read()
    n = len(img) // 256
    cut = lambda b, i: b[256 * i:256 * i + 256]
    diff = [i for i in range(n) if i not in un and cut(got, i) != cut(img, i)]
    left = [i for i in un if cut(got, i) != cut(blank, i)]
    if 'ro' in o:
        ok = end == 'diskerr' and '26,' in said and got == blank
        what = 'said: ' + next((l.strip() for l in said.split('\n') if '26' in l), 'nothing')
    else:
        slow = o.get('flip') == 99 or 'hang' in o or 'rom' in o
        ok = end == 'bye' and not diff and not left and fast != slow and flips >= min(1, o.get('flip', 0))
        what = '%d blocks compared, %d differ, %d others touched, written %s%s' % (
            n - len(un), len(diff), len(left), 'fast' if fast else "the KERNAL's way", ', %d spoilt' % flips if flips else '')
    return '%-24s %s (%s, %.0f s)' % (k, what, end, time.time() - t), ok, said


def starts(k, n=25):
    """the second side's track after the first's (18, 53): the head is there, so the drive's job may start at once. from a
    snapshot, after many delays: the C64 is to see each start"""
    img, un = T.disk(1, 70, .02, 5), T.but(1, 70, 18, 53)
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    ps, _ = tape.tape(img, 'turbo', dtbuild.boot('turbo'), tape.pack6502, leader=0x800, unused=un)
    tp, tg = d + '/t.tap', d + '/t.d71'
    tape.tap_write(tp, ps, False)
    open(tg, 'wb').write(T.blank(1, 70))
    r = object.__new__(T.Run)
    r.tv = TestVice(tp, extra=['-drive8type', '1571', '-8', tg, '-drive8truedrive'])
    r.v, r.s = r.tv.v, dtbuild.restorer()[1]
    rnd, missed, t = random.Random(k), 0, time.time()
    try:
        T.asked(r)
        for l in ('fjob', 'dotrk@ver', 'fjob'):
            r.until(l, timeout=70)
        r.v.snapshot(d + '/s.vsf')
        at = r.s['fjob']
        for i in range(n):
            if i:
                r.v.restore(d + '/s.vsf')
            r.v.write(0x7e8, bytes([0xa2, rnd.randrange(1, 256), 0xa0, rnd.randrange(1, 24), 0xca, 0xd0, 0xfd, 0x88, 0xd0, 0xfa, 0x4c, at & 255, at >> 8]))
            r.v.setpc(0x7e8)
            missed += r.until('fjob@b', 'fjob@r', timeout=60) == 'fjob@r'
    finally:
        r.close()
    return '%-24s %d starts with the head there already, %d missed (%.0f s)' % (k, n, missed, time.time() - t), not missed, ''


def speed(k):
    """how many turns of the disk a full track takes to be written, in each of the four zones: the order of the sectors is right
    for the time that each takes"""
    t, tracks = time.time(), (3, 20, 26, 33)
    img, un = T.disk(0, 35, 1, 5), T.but(0, 35, *tracks)
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    ps, _ = tape.tape(img, 'turbo', dtbuild.boot('turbo'), tape.pack6502, leader=0x800, unused=un)
    tp, tg = d + '/t.tap', d + '/t.d64'
    tape.tap_write(tp, ps, False)
    open(tg, 'wb').write(T.blank(0, 35))
    r = object.__new__(T.Run)
    r.tv = TestVice(tp, extra=['-drive8type', '1541', '-8', tg, '-drive8truedrive'])
    r.v, r.s = r.tv.v, dtbuild.restorer()[1]
    got = []
    try:
        T.asked(r)
        for _ in tracks:
            r.until('dotrk@bx0', timeout=70)
            r.v.track()
            r.until('dotrk@nx')
            a = r.v.clock()
            r.until('dotrk@ver', timeout=70)
            got.append((r.v.clock() - a) / 985248 * 5)
            r.v.legs = False
    finally:
        r.close()
    return '%-24s %s turns a track (%.0f s)' % (k, ' '.join('%.1f' % x for x in got), time.time() - t), len(got) == 4 and max(got) < TURNS, ''


def sums(k, n=60):
    """the drive's sums of a track, fetched after many delays from a snapshot: the same every time, wherever the picture's bad
    lines fall. their last bit is a one here: the drive holds that for a time only (a 1571 at 2 MHz for half of it)"""
    typ = k.split()[-1]
    kind, t, d = int(typ != '1541'), time.time(), tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    tr = (35, 70)[kind]
    ps, _ = tape.tape(T.disk(kind, tr, 1, 5), 'turbo', dtbuild.boot('turbo'), tape.pack6502, leader=0x800, unused=T.but(kind, tr, *range(17, 22)))
    tp, tg = d + '/t.tap', d + '/t.d' + ('64', '71')[kind]
    tape.tap_write(tp, ps, False)
    open(tg, 'wb').write(T.blank(kind, tr))
    r = object.__new__(T.Run)
    r.tv = TestVice(tp, extra=['-drive8type', typ, '-8', tg, '-drive8truedrive'])
    r.v, r.s = r.tv.v, dtbuild.restorer()[1]
    rnd, seen, last = random.Random(k), {}, 0
    try:
        T.asked(r)
        for _ in range(5):                      # (a track whose last bit is a one)
            r.until('fget', timeout=70)
            r.v.snapshot(d + '/s.vsf')
            m = 4 * r.v.read(r.s['fnum'], 1)[0]
            r.until('dotrk@v')
            last = r.v.read(r.s['fres'], 84)[m - 1] & 1
            if last:
                break
        at = r.s['fget']
        for i in range(n):
            r.v.restore(d + '/s.vsf')
            r.v.write(0x7e8, bytes([0xa2, rnd.randrange(1, 256), 0xa0, rnd.randrange(1, 24), 0xca, 0xd0, 0xfd, 0x88, 0xd0, 0xfa, 0x4c, at & 255, at >> 8]))
            r.v.setpc(0x7e8)
            r.until('dotrk@v', 'dotrk@bad')
            x = bytes(r.v.read(r.s['fres'], 84))[:m]
            seen[x] = seen.get(x, 0) + 1
    finally:
        r.close()
    return '%-24s %d fetches of %d bytes: %s (%.0f s)' % (k, n, m, ' '.join(map(str, seen.values())), time.time() - t), len(seen) == 1 and last == 1, ''


TURNS = 14.5                                # (13.4, 12.6, 12.0 and 11.0 on 2026-12-24)


def job(k):
    try:
        return speed(k) if k == 'speed' else sums(k) if k.startswith('sums') else starts(k) if k in STARTS else run(k)
    except Exception as e:
        return '%-24s %s: %s' % (k, type(e).__name__, e), False, ''


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('names', nargs='*', help='; '.join([*CASES, *STARTS]))
    a = ap.parse_args()
    names, bad = [k for k in [*CASES, *STARTS] if not a.names or k in a.names], 0
    with ProcessPoolExecutor(14) as p:
        for s, ok, said in p.map(job, names):
            print(s, 'ok' if ok else 'WRONG\n' + said, flush=True)
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(names)) if bad or not names else 0)
