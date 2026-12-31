#!/usr/bin/env python3
"""test_parts.py: a CMD drive's partitions, in VICE: one of several picked and backed up, and put back into one of several
that fit; nothing else on the disk touched, and the drive left at the partition it was at

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, random, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
import test_backup as TB, test_restore as TR
from test_model import disk, free
from test_restore import C1541, text

NAT, P41, P71, P81, CPM = 1, 2, 3, 4, 5
KIND = {NAT: 3, P41: 0, P71: 1, P81: 2, CPM: 2}


def fd(path, parts, current=1, numbers=None):
    """an FD-2000's disk: parts: (type, name, image), from number 1 (0 for a type: a number not in use).  where each is
    a path ending .dhd: a CMD HD's, its partitions with the numbers given"""
    hd = path.endswith('.dhd')
    end = 256 + sum(-(-len(p[2]) // 512) for p in parts) if hd else 0xc80
    d, at, slots, where = bytearray(512 * (end + 128) if hd else 1658880), 256 if hd else 0, bytearray(8192), []
    sysp = 0 if hd else 512 * 0xc80

    def slot(n, ptype, name, a, size):
        e = bytearray(32)
        e[2], e[5:21], e[0x15:0x18], e[0x1d:0x20] = ptype, name.encode().ljust(16, b'\xa0'), a.to_bytes(3, 'big'), size.to_bytes(3, 'big')
        slots[32 * n:32 * n + 32] = e
    slot(0, 255, 'SYSTEM', 0, 0)
    for n, (ptype, name, img) in zip(numbers or range(1, 255), parts):
        where.append(512 * at)
        if ptype:
            size = -(-len(img) // 512)
            assert at + size <= end, 'the disk is full'
            d[512 * at:512 * at + len(img)] = img
            slot(n, ptype, name, at, size)
            at += size
    t = bytearray(b'\xff' * 224 + bytes(32))
    t[0xe2], t[0xe3], t[0xf0:0x100] = current, current, bytes.fromhex('434d4420484420208d03888e0288ea60') if hd else b'CMD FD SERIES   '
    if hd:
        t[0xe1] = 8
    d[sysp + 5 * 256:sysp + 6 * 256] = t
    k = 32 if hd else 4                         # (its sectors linked: 8 numbers in each)
    for s in range(k):
        slots[256 * s:256 * s + 2] = bytes([1, s + 1] if s < k - 1 else [0, 255])
    tab = 65536 if hd else sysp + 8 * 256
    d[tab:tab + k * 256] = slots[:256 * k]
    open(path, 'wb').write(d)
    return where


def some(ptype, seed, tracks=4):
    k = KIND[ptype]
    if k == 3:
        return nat(tracks, seed)
    only = {0: (1, 17, 35), 1: (1, 35, 36, 70), 2: (1, 41, 80)}[k]
    return disk(k, {0: 35, 1: 70, 2: 80}[k], 1, seed, only=only, bam=True)


def nat(tracks, seed):
    return disk(3, tracks, .06, seed, bam=True)


def sixteen():
    """the largest partition: 255 tracks, 90 sectors or so used, its last one among them"""
    return disk(3, 255, .0013, 77, bam=True, only=(1, 2, 60, 128, 129, 200, 254, 255))


def junk(ptype, tracks=4):
    """what a partition holds before a restore: a native one never formatted"""
    k = KIND.get(ptype, 0)
    return bytes(65536 * tracks) if k == 3 else b'\xe5' * (256 * len(tape.places(k, {0: 35, 1: 70, 2: 80}[k])))


def pick(go, name, out):
    """the restorer at its partition question: + until that name is shown, then RETURN.  the names seen"""
    seen = []
    for _ in range(9):
        go.until('topart@k')
        line = text(go.v).split('TO PARTITION', 1)[1].split('\n')[0]
        seen.append(line.split(':', 1)[1].strip())
        if seen[-1] == name:
            go.press('\r')
            out.append('offered: ' + ', '.join(seen))
            return seen
        go.press('+')
    raise RuntimeError('never offered: %s; seen %s' % (name, seen))


def back(d, src, n, o, f1=True):
    """partition n of src to tape.  (the tape's file, the program's last screen, the screen at the question)"""
    b = TB.Back(d, src, 4844 if src.endswith('.dhd') else 2000, ntsc='ntsc' in o)
    b.simpack = True
    try:
        b.key('\x85' if f1 else '\x86')
        b.line('')
        b.until('input')
        asked = text(b.v)
        for i, w in enumerate([*o.get('wrong', ()), str(n) if n else '']):
            b.line(w, not i)
        if not f1:
            b.line(o['file'])
        else:
            b.key('Y')
        b.key('Y' if 'self' in o else 'N')
        b.key('4')
        b.key('Y')
        b.until('input')
        est = text(b.v)
        b.line('0', True)
        b.line('')
        b.space()
        end = b.until('back2', 'gomenu')
        done = text(b.v)
        b.key(' ')                              # and the drive is where it was: the next question says so
        b.key('\x85')
        b.line('')
        b.until('input')
        after = text(b.v)
    finally:
        b.close()
    return b.tap, end, asked, est, done, after


def case(name, o):
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    t, out, bad = time.time(), [], []
    say = lambda ok, s: None if ok else bad.append(s)
    hd = '.dhd' if 'numbers' in o else '.d2m'
    src = os.path.join(d, 'src' + hd)
    if 'file' in o:                             # a D64 as a file in a native partition that is not the current one
        img, gone = disk(fill=.03, seed=5), set()
        f = os.path.join(d, 'img')
        open(f, 'wb').write(img)
        fd(src, [(NAT, 'WORK', nat(2, 3)), (NAT, 'IMAGES', bytes(65536 * 8))])
        r = subprocess.run([C1541, '-attach', src, '-@', 'cp2', '-@', 'n0:images,im', '-write', f, 'disk.d64', '-list'], capture_output=True, text=True)
        out.append(r.stdout[-300:])
        parts, n = [0, 0], 2
    else:
        parts, n = [(p, 'PART %d' % i, (sixteen() if p == NAT and 'big' in o else some(p, 40 + i, 3 + i)) if p else b'') for i, p in enumerate(o['src'], 1)], o['n']
        if 'nosize' in o:                       # (its map does not say how many tracks it has)
            x = bytearray(parts[n - 1][2])
            assert parts[n - 1][0] == NAT and x[256 * 2 + 8] == len(x) // 65536
            x[256 * 2 + 8] = 0
            parts[n - 1] = (*parts[n - 1][:2], bytes(x))
        fd(src, parts, o.get('current', 1), o.get('numbers'))
        img = parts[o['numbers'].index(n) if 'numbers' in o else n - 1][2]
        gone = free(img)
    before = open(src, 'rb').read()
    tapf, end, asked, est, done, after = back(d, src, n, o, 'file' not in o)
    out += [asked, est, done, after]
    say(end == 'back2', 'ended at ' + end)
    say(open(src, 'rb').read() == before, 'the source disk was written to')
    cur = o.get('current', 1)
    say('WHICH PARTITION (%d)' % cur in asked, 'the question')
    say('WHICH PARTITION (%d)' % cur in after, 'the drive was left at another partition')
    got, dh, bl = tape.untape(tape.tap_read(tapf), tape.unpack)
    kind, tracks, _ = tape.kind_of(len(img))
    say(dh[4] == kind, 'the kind on tape')
    diff = [i for i in range(len(img) // 256) if i not in gone and got[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    say(not diff, '%d sectors differ on tape' % len(diff))
    used = len(img) // 256 - len(gone)
    say('%d BLOCKS: AT MOST' % used in est, 'the estimate: %d blocks' % used)
    # back, into a disk with several
    tparts = [(p, 'TO %d' % i, junk(p, k)) for i, (p, k) in enumerate(o['to'], 1)]
    target = os.path.join(d, 'target' + hd)
    where = fd(target, tparts, o.get('tonumbers', [1])[0], o.get('tonumbers'))
    if 'out' in o:
        subprocess.run([C1541, '-attach', target, '-@', 'cp%d' % o['into'], '-@', 'n0:images,im', '-@', 'cp1'], check=True, capture_output=True)
    was = open(target, 'rb').read()
    if 'self' in o:
        r = TR.Run(tapf, target, 'ntsc' in o)
        go = r
    else:
        r = TB.Back(d, target, 4844 if hd == '.dhd' else 2000, ntsc='ntsc' in o, play=tapf)
        r.key('\x87')
        go = object.__new__(TR.Run)
        go.v, go.s = r.v, dtbuild.restorer()[1]
        go.play(r.deck)
    try:
        out.append(TR.asked(go, 'I' if 'out' in o else 'D', 'Y' if 'fmt' in o else 'N')[1])
        if not o['offers']:                     # (none fits: said, and asked again after RETURN)
            go.until('askagain')
            go.until('getkey')
            s = text(go.v)
            out.append(s)
            go.press('\r')
            go.until('topart')
            say('NO PARTITION THERE THAT FITS THIS DISK' in s, 'not said')
            r.close()
            say(open(target, 'rb').read() == was, 'the target was written to')
            return '%-28s none fits: said; %.0f s%s' % (name, time.time() - t, ''.join('; ' + b for b in bad)), not bad, out
        seen = pick(go, 'TO %d' % o['into'], out)
        end = go.until('bye', 'bye2', 'diskerr', 'askagain', 'taperr', timeout=TR.LIMIT)
        out.append(text(go.v))
    finally:
        r.close()
    say(end == 'bye', 'the restore ended at ' + end)
    say(seen == ['TO %d' % i for i in o['offers']], 'offered %s' % seen)
    now, at = open(target, 'rb').read(), where[o['into'] - 1]
    if 'out' in o:                              # the image file, read out of the partition again
        r = subprocess.run([C1541, '-attach', target, '-@', 'cp%d' % o['into'], '-list', '-read', o['out'], os.path.join(d, 'got')], capture_output=True, text=True)
        out.append(r.stdout[-500:])
        f = open(os.path.join(d, 'got'), 'rb').read()
        say(len(f) == len(img), 'the file is %d bytes' % len(f))
        now = now[:at] + f + now[at + len(f):]
    diff2 = [i for i in range(len(img) // 256) if i not in gone and now[at + 256 * i:at + 256 * i + 256] != img[256 * i:256 * i + 256]]
    say(not diff2, '%d sectors differ in the partition' % len(diff2))
    end_ = at + len(tparts[o['into'] - 1][2])
    stop = len(now) if 'numbers' in o else 512 * 0xc80
    lo = 131072 if 'numbers' in o else 0        # (the system's own: the partition in use is noted there)
    say(now[lo:at] == was[lo:at] and now[end_:stop] == was[end_:stop], 'another partition was written to')
    return '%-28s %4d sectors: %d differ on tape, %d in the partition; %.0f s%s' % (name, used, len(diff), len(diff2), time.time() - t, ''.join('; ' + b for b in bad)), not bad, out


CASES = {
    'native': dict(src=[P41, P81, NAT, P41], n=3, to=[(NAT, 3), (NAT, 6), (P41, 0), (NAT, 7)], into=4, offers=[2, 4]),
    '1541': dict(src=[NAT, P81, P41, P41], n=4, to=[(P81, 0), (P41, 0), (NAT, 4), (P41, 0)], into=4, offers=[2, 4], wrong=['9', '0', 'X', '300']),
    '1541 self': dict(src=[NAT, P41, P41], n=2, current=3, to=[(P41, 0), (P41, 0), (P41, 0)], into=3, offers=[1, 2, 3], self=1),
    '1571': dict(src=[P41, P71, P71], n=2, to=[(P71, 0), (P41, 0), (P71, 0)], into=3, offers=[1, 3], ntsc=1),
    '1581': dict(src=[P41, P81, NAT], n=2, to=[(P81, 0), (P81, 0)], into=2, offers=[1, 2]),
    'a gap in the numbers': dict(src=[P41, 0, 0, NAT, P81], n=5, to=[(P81, 0), (0, 0), (0, 0), (P81, 0)], into=4, offers=[1, 4]),
    'a CMD HD': dict(src=[P41, NAT, P71, NAT, P41, P81], numbers=[1, 2, 40, 99, 100, 254], n=99, to=[(NAT, 8), (P41, 0), (NAT, 6), (NAT, 7)], tonumbers=[1, 13, 200, 254], into=4, offers=[1, 4], wrong=['41', '255']),
    'a CMD HD, 254': dict(src=[P41, P81, NAT, P41], numbers=[13, 130, 253, 254], current=13, n=254, to=[(P41, 0), (P81, 0), (P41, 0)], tonumbers=[1, 9, 13], into=3, offers=[1, 3]),
    '16 MB': dict(src=[P41, NAT], numbers=[1, 7], n=7, big=255, to=[(P41, 0), (NAT, 255)], tonumbers=[1, 2], into=2, offers=[2]),
    'none fits': dict(src=[P81, P41], n=1, to=[(P41, 0), (NAT, 4), (P71, 0)], into=1, offers=[]),
    'to an image file': dict(src=[P41, P41], n=2, to=[(P41, 0), (NAT, 5)], into=2, offers=[1, 2], out='test disk.d64'),
    'the current one': dict(src=[P41, NAT, P41], n=0, current=3, to=[(P41, 0), (P41, 0)], into=1, offers=[1]),
    'the current one, not a wrong one': dict(src=[P41, NAT, P41], n=0, current=2, nosize=1, wrong=['9'], to=[(NAT, 5), (NAT, 9)], into=2, offers=[1, 2]),
    'an image file': dict(file='DISK.D64', to=[(P41, 0), (P41, 0)], into=2, offers=[1, 2]),
}


def job(k):
    o = dict(CASES[k])
    try:
        if o.get('n') == 0:
            # (RETURN alone: the partition the drive is at)
            return current(k, o)
        return case(k, o)
    except Exception as e:
        import traceback
        return '%s: %s: %s' % (k, type(e).__name__, e), False, [traceback.format_exc()[-700:]]


def current(k, o):
    global back
    whole, o['n'] = back, o['current']
    back = lambda d, src, n, o, f1=True: whole(d, src, 0, o, f1)
    try:
        return case(k, o)
    finally:
        back = whole


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--show', action='store_true')
    ap.add_argument('names', nargs='*', help='; '.join(CASES))
    a = ap.parse_args()
    names, bad = [k for k in CASES if not a.names or k in a.names], 0
    with ProcessPoolExecutor(10) as p:
        for s, ok, out in p.map(job, names):
            print(s, 'ok' if ok else 'WRONG', flush=True)
            if a.show or not ok:
                print('\n---\n'.join(x for x in out if x))
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(names)) if bad or not names else 0)
