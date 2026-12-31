#!/usr/bin/env python3
"""test_model.py: the PC model against itself: disks to pulses and back, both kinds of tape, every speed

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, random, sys, time
from concurrent.futures import ProcessPoolExecutor
import tape, dtbuild


def disk(kind=0, tracks=35, fill=0.5, seed=1, blank=(0, 0), only=None, bam=False):
    """a made-up disk: files along links with the 1541's interleave, noise and text, a directory, blanks.
    only: just these tracks. bam: a block map that says what is used (free(img): what it says is not)"""
    r, pl = random.Random(seed), tape.places(kind, tracks)
    img = bytearray(b''.join(bytes([blank[0] if t > 1 or kind > 1 else 0]) + bytes([blank[1]]) * 255 for t, _ in pl))    # (track 1: as a 1541's)
    order, words = [], [r.randbytes(r.randrange(3, 9)) for _ in range(60)]
    for t in range(1, tracks + 1):
        n = tape.spt(kind, t)
        s, seen = 0, set()
        while len(seen) < n:
            while s in seen:
                s = (s + 1) % n
            seen.add(s)
            order.append((t, s))
            s = (s + (10 if kind < 2 else 1)) % n
    order = [p for p in order if only is None or p[0] in only]
    order = order[:int(len(order) * fill)]
    at = {p: i for i, p in enumerate(pl)}
    k = 0
    while k < len(order):
        f = order[k:k + r.randrange(1, 60)]
        k += len(f)
        noise = r.random() < 0.4
        body = r.randbytes(254 * len(f)) if noise else b''.join(r.choice(words) for _ in range(90 * len(f)))[:254 * len(f)].ljust(254 * len(f), b'\0')
        for i, p in enumerate(f):
            link = bytes(f[i + 1]) if i + 1 < len(f) else bytes([0, r.randrange(1, 256)])
            q = 256 * at[p]
            img[q:q + 256] = link + body[254 * i:254 * i + 254]
    where = {0: (18, 0), 1: (18, 0), 2: (40, 0), 3: (1, 1)}[kind]
    if where in at:
        q = 256 * at[where]
        b = bytearray(256)
        if kind < 2:
            b[0:4], b[0x90:0xa5] = bytes([18, 1, 0x41, 0x80 if kind else 0]), b'TEST DISK'.ljust(16, b'\xa0') + b'\xa0\xa0T1\xa0'
        else:
            b[0:4], b[4:0x18] = bytes([40, 3, 0x44, 0]) if kind == 2 else bytes([1, 34, 0x48, 0]), b'TEST DISK'.ljust(18, b'\xa0') + b'T1'
        img[q:q + 256] = b
        if kind == 3:
            img[q + 256 + 8] = tracks
    if bam:
        used = set(order) | {p for p in pl if p[0] == {0: 18, 1: 18, 2: 40, 3: 0}[kind] or kind == 1 and p[0] == 53}
        if kind == 3:
            used |= {(1, i) for i in range(64)}
        for t, sec in pl:
            q, bit = bamat(kind, t, sec, at)
            if (t, sec) in used:
                img[q] &= ~bit & 255
            else:
                img[q] |= bit
    return bytes(img)


def bamat(kind, t, s, at):
    """(where in the image, which bit): set, the sector is free"""
    if kind == 3:
        return 256 * at[1, 2 + (t >> 3)] + 32 * (t & 7) + (s >> 3), 0x80 >> (s & 7)
    if kind == 2:
        return 256 * at[40, 1 if t < 41 else 2] + 0x11 + 6 * ((t - 1) % 40) + (s >> 3), 1 << (s & 7)
    if t > 35:
        return 256 * at[53, 0] + 3 * (t - 36) + (s >> 3), 1 << (s & 7)
    return 256 * at[18, 0] + 4 * t + 1 + (s >> 3), 1 << (s & 7)


def free(img):
    kind, tracks, _ = tape.kind_of(len(img))
    pl = tape.places(kind, tracks)
    at = {p: i for i, p in enumerate(pl)}
    out = set()
    for i, (t, s) in enumerate(pl):
        q, bit = bamat(kind, t, s, at)
        if img[q] & bit:
            out.add(i)
    return out


def job(a):
    what, img, sp, data = a
    t = time.time()
    ps, log = tape.tape(img, sp, None if data else dtbuild.boot(sp), tape.pack6502)
    got, dh, bl = tape.untape(ps, tape.unpack)
    size = tape.kind_of(len(img))[2]
    return '%-28s %-6s %-4s %3d chunks (%d stored) %7d bytes %6.1f s of tape' % (
        what, sp, 'data' if data else 'self', len(log), sum(l[2] for l in log), sum(l[1] for l in log), sum(ps) / 985248), got == img[:size]


if __name__ == '__main__':
    J = [('1541 half full', disk(), 'normal', False), ('1541 full, noise', disk(fill=1, seed=2), 'turbo', True),
         ('1541 empty', disk(fill=0), 'safe', False), ('1541 formatted blanks', disk(fill=.1, seed=3, blank=(0x4b, 1)), 'fast', True),
         ('1571', disk(1, 70, .5, 4), 'fast', False), ('1581', disk(2, 80, .3, 5), 'normal', True),
         ('native, 1 track', disk(3, 1, 1, 6), 'normal', False), ('native, 30 tracks', disk(3, 30, .1, 7), 'turbo', True)]
    J += [(os.path.basename(f)[:28], open(f, 'rb').read(), 'normal', False) for f in sys.argv[1:]]
    bad = 0
    with ProcessPoolExecutor(8) as p:
        for s, ok in p.map(job, J):
            print(s, 'ok' if ok else 'WRONG', flush=True)
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(J)) if bad else 0)
