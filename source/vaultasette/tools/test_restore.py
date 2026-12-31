#!/usr/bin/env python3
"""test_restore.py: the restorer in VICE: tapes made by the PC model (tape.py), loaded by the C64's own
LOAD and written to a blank disk, which is then compared with the one the tape was made from

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, socket, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
from test_model import disk
from vicerun import TestVice, X64SC

KEYS = {c: i for i, c in enumerate('\r+-YNDI S>\3')}      # (the restorer's own order: kchr; > is cursor down)


def text(v, a=0x400, n=1000):
    b = v.read(a, n)
    s = ''.join(chr(c + 64) if c < 32 else chr(c) if c < 96 else '#' for c in (x & 127 for x in b))
    return '\n'.join(l for l in (s[i:i + 40].rstrip() for i in range(0, n, 40)) if l)


def blank(kind, tracks):
    """an unformatted disk's image: every byte $e5, so what is not written shows; its bam's kind byte is
    put in for the restorer's look at it"""
    n = len(tape.places(kind, tracks))
    b = bytearray(b'\xe5' * 256 * n)
    at = {p: i for i, p in enumerate(tape.places(kind, tracks))}
    if kind < 2:                                # (and the DOS's letter, or the drive refuses to write: 73)
        b[256 * at[18, 0] + 2:256 * at[18, 0] + 4] = 0x41, 0x80 * kind
    elif kind == 2:
        b[256 * at[40, 0] + 2] = b[256 * at[40, 1] + 2] = b[256 * at[40, 2] + 2] = 0x44
        b[256 * at[40, 1] + 3] = b[256 * at[40, 2] + 3] = 0xbb
    elif kind == 3:
        b[256 * at[1, 2] + 8] = tracks
    return bytes(b)


class Run:
    def __init__(self, tapfile, target, ntsc=False, true=False, machine=None, extra=()):
        kind = 3 if target.endswith('.d2m') else tape.kind_of(os.path.getsize(target))[0]
        typ = {0: '1541', 1: '1571', 2: '1581', 3: '2000'}[kind]
        ex = ['-drive8type', typ, '-8', target] + (['-drive8truedrive'] if true else ['+drive8truedrive', '-trapdevice8'])
        kw = {'machine': machine} if machine else {}
        self.tv = TestVice(tapfile, ntsc=ntsc, extra=ex + list(extra), **kw)
        self.v = self.tv.v
        self.s = dtbuild.restorer()[1]
        self.t0 = self.jif = None

    def until(self, *labels, timeout=40):
        """run to one of these labels: which"""
        n = {self.v.checkpoint(self.s[l] if isinstance(l, str) else l): l for l in labels}
        try:
            while True:
                hit = self.v.run(timeout=timeout)
                for k, l in n.items():
                    if k in hit:
                        return l
        except socket.timeout:
            raise RuntimeError('stuck: PC $%04x\n%s' % (self.v.registers()['PC'], text(self.v))) from None
        finally:
            for k in n:
                self.v.delete(k)

    def press(self, c):
        """key c at the next look at the keys but one (the one before sees none down: a key held is no new key)"""
        self.until('scankey')
        self.until('scankey')
        ids = {n: i for i, n in self.v.regname.items()} if hasattr(self.v, 'regname') else self.v.registers() and {n: i for i, n in self.v.regname.items()}
        pc = self.s['scankey@down']
        b = b''.join(bytes([3, ids[r], x & 255, x >> 8]) for r, x in (('X', KEYS[c]), ('PC', pc)))
        self.v.cmd(0x32, bytes([0, 2, 0]) + b)

    def play(self, deck):
        """the tape is set: SPACE, then PLAY when asked (deck: presses its keys)"""
        self.until('askset@l')
        self.press(' ')
        self.until('waitkey')
        deck(1)

    def close(self):
        self.tv.close()


LIMIT = float(os.environ.get('DT_LIMIT', 75))
C1541 = os.path.join(os.path.dirname(X64SC), 'c1541')


def job(a):
    try:
        return run(a)
    except Exception as e:
        return '%s %s %s: %r' % (a[0], a[2], [*a[3]], e), False, [], ''


def drives(r):
    """at its list: [(a drive's number, its kind's name, what it can take)], the row chosen"""
    n = r.v.read(r.s['rows'], 1)[0]
    b = r.v.read(r.s['rdev'], 24)
    return [(b[i], text(r.v, 0x400 + 40 * (10 + i) + 6, 8), b[16 + i]) for i in range(n)], r.v.read(r.s['sel'], 1)[0]


def asked(r, how='D', fmt='N', dev=8):
    """the restorer's list of drives and its questions answered: what it had listed, and how that looked"""
    r.until('choose@k1')
    got, look = drives(r)[0], text(r.v)
    for _ in range(9):
        d, sel = drives(r)
        if sel < 8 and d[sel][0] == dev:
            break
        r.press('+')
        r.until('choose@k1')
    else:
        raise RuntimeError('drive %d is not to be had: %s' % (dev, got))
    r.press('\r')
    if d[sel][2] == 3:
        r.until('choose@k2')
        r.press(how)
    elif 'I' == how and d[sel][2] == 1 or 'D' == how and d[sel][2] == 2:
        raise RuntimeError('drive %d is not asked about %s: %s' % (dev, how, got))
    if how == 'D':
        r.until('choose@k3')
        r.press(fmt)
    r.until('choose@k4')
    r.press('\r')
    return got, look


def answer(r, o, out):
    """the restorer's questions, then to its end: (where, tape errors)"""
    out.append(asked(r, 'I' if 'image' in o else 'D', 'Y' if 'fmt' in o else 'N')[1])
    end = r.until('bye', 'bye2', 'diskerr', 'askagain', 'taperr', timeout=LIMIT)
    errs = r.v.read(r.s['errs'], 1)[0]
    out.append(text(r.v))
    if end != 'bye':
        v = r.v.read(r.s['want'], 2)
        out.append('stopped at %s; want %d lerr %d; drive: %r' % (end, v[0] | v[1] << 8, r.v.read(r.s['lerr'], 1)[0], bytes(r.v.read(0x340, 38))))
    return end, errs


def run(a):
    """what, the disk, speed, then any of ntsc, true (drive), fmt (format it first), image (to a file), tamper (a function on the pulses)"""
    what, img, sp, o = a
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    kind, tracks, size = tape.kind_of(len(img))
    unused = o.get('unused', ())
    ps, log = tape.tape(img, sp, dtbuild.boot(sp), tape.pack6502, leader=0x800, unused=unused, fname=o.get('fname', b'DISK'))
    if 'tamper' in o:
        ps = o['tamper'](ps)
    ext = ('.d64', '.d71', '.d81', '.d2m')[kind]
    tp, target = os.path.join(d, 'tape.tap'), os.path.join(d, 'target' + ('.d81' if 'image' in o else ext))
    tape.tap_write(tp, ps, 'ntsc' in o)
    if 'image' in o:
        subprocess.run([C1541, '-format', 'work,01', 'd81', target], check=True, capture_output=True)
    elif kind == 3:
        fd2000(target)
    else:
        open(target, 'wb').write(blank(kind, tracks))
    t = time.time()
    r = Run(tp, target, 'ntsc' in o, 'true' in o)
    out, errs = [], -1
    try:
        end, errs = answer(r, o, out)
    finally:
        r.close()
    if 'image' in o:
        f = os.path.join(d, 'got')
        subprocess.run([C1541, '-attach', target, '-read', o.get('fname', b'DISK').decode().lower() + '.d64', f], capture_output=True)
        got = open(f, 'rb').read() if os.path.exists(f) else b''
    else:
        got = open(target, 'rb').read()
    diff = [i for i in range(size // 256) if i not in unused and got[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    left = [i for i in unused if got[256 * i:256 * i + 256] != (bytes(256) if 'image' in o or kind == 3 else b'\xe5' * 256)
            and not (kind == 3 and i < 64)]
    return '%-22s %-6s %-26s %d chunks, %3.0f s of tape, %d sectors compared, %d differ, %d unused (%d written), tape errors %d, %.0f s' % (
        what, sp, ' '.join(k for k in o if k != 'unused'), len(log), sum(ps) / 985248, size // 256 - len(unused), len(diff), len(unused), len(left), errs,
        time.time() - t), end == 'bye' and not diff and not left and size > 0 and errs == 0, out, d


def fd2000(path, tracks=25, img=b''):
    """an FD-2000's disk with one native partition from the image's start (laid out as VICE 3.10's own
    formatting does: vdrive-command.c), with what the restorer looks at: its last track, at 1,2 + 8"""
    size = 0xc80                                # (512-byte blocks before the system partition)
    d = bytearray(1658880)
    d[0x208] = tracks
    d[:len(img)] = img

    def entry(ptype, name, at, n):
        e = bytearray(32)
        e[2], e[5:21], e[0x15:0x18], e[0x1d:0x20] = ptype, name.ljust(16, b'\xa0'), at.to_bytes(3, 'big'), n.to_bytes(3, 'big')
        return e
    sysp = 512 * size
    t = bytearray(b'\xff' * 224 + bytes(32))
    t[0xe2], t[0xe3], t[0xf0:0x100] = 1, 1, b'CMD FD SERIES   '
    d[sysp + 5 * 256:sysp + 6 * 256] = t
    d[sysp + SYS1:sysp + SYS1 + 64] = entry(255, b'SYSTEM', 0, 0) + entry(1, b'PARTITION 1', 0, size)
    open(path, 'wb').write(d)


SYS1 = 8 * 256                                  # its track 1 (the partition table)


def but(kind, tracks, *keep):
    """all sectors but those of the tracks named: left out of the tape as unused, so a big disk's test is short"""
    return {i for i, (t, _) in enumerate(tape.places(kind, tracks)) if t not in keep}


def oddos():
    """a disk whose DOS letter is not a 1541's: a drive that reads that back refuses to write (73)"""
    img = bytearray(disk(fill=1, seed=12))
    img[256 * 357 + 2] = 0x32
    return bytes(img)


LONG = {                                # (full disks: minutes each)
    'oddos': ('1541, odd DOS letter', oddos, 'turbo', {'true': 1, 'unused': but(0, 35, *range(9, 24))}),
    'half': ('1541 half full', disk, 'normal', {}),
    'noise': ('1541 full, noise', lambda: disk(fill=1, seed=2), 'turbo', {}),
    'true1541': ('1541 a fifth', lambda: disk(fill=.2, seed=3), 'fast', {'true': 1}),
    '1571all': ('1571 some', lambda: disk(1, 70, .15, 4), 'fast', {}),
    '1581all': ('1581 a little', lambda: disk(2, 80, .05, 5), 'turbo', {}),
    'natall': ('native, 1 track', lambda: disk(3, 1, .4, 6), 'fast', {}),
}
JOBS = {
    'empty': ('1541 empty', lambda: disk(fill=0), 'normal', {}),
    'words': ('1541, 9 tracks', lambda: disk(fill=.4), 'normal', {'unused': but(0, 35, 1, 2, 3, 4, 17, 18, 24, 25, 35)}),
    'noise9': ('1541 noise, 9 tracks', lambda: disk(fill=1, seed=2), 'turbo', {'unused': but(0, 35, 1, 5, 6, 7, 18, 19, 30, 31, 35)}),
    'ntsc': ('1541, 6 tracks', lambda: disk(fill=.25, seed=8), 'fast', {'ntsc': 1, 'unused': but(0, 35, 1, 2, 3, 4, 5, 18)}),
    'ntsct': ('1541, 6 tracks', lambda: disk(fill=.25, seed=9), 'turbo', {'ntsc': 1, 'unused': but(0, 35, 1, 2, 3, 4, 5, 18)}),
    'safe': ('1541 blanks', lambda: disk(fill=.03, seed=3, blank=(0x4b, 1)), 'safe', {'unused': but(0, 35, 1, 2, 10, 18)}),
    'true': ('1541, formatted', lambda: disk(fill=.03, seed=3, blank=(0x4b, 1)), 'fast', {'true': 1, 'fmt': 1}),
    '1571': ('1571, 8 tracks', lambda: disk(1, 70, 1, 4), 'fast', {'unused': but(1, 70, 1, 18, 35, 36, 52, 53, 54, 70)}),
    '1581': ('1581, 5 tracks', lambda: disk(2, 80, 1, 5), 'turbo', {'unused': but(2, 80, 1, 39, 40, 41, 80)}),
    'nat': ('native, 3 of 20 tracks', lambda: disk(3, 20, 1, 6), 'turbo', {'unused': {i for i in range(5120) if i % 256 > 40 and i != 5119 or i // 256 not in (0, 9, 19)}}),
    'image': ('a D64 to a file', lambda: disk(fill=.05, seed=11), 'turbo', {'image': 1}),
    'imagedot': ('a D64 to a file', lambda: disk(fill=.03, seed=11), 'turbo', {'image': 1, 'fname': b'.1000 GAME'}),     # ("$1000 GAME": see names in test_sim.py)
}


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--show', action='store_true')
    ap.add_argument('names', nargs='*', help=' '.join([*JOBS, *LONG]))
    a = ap.parse_args()
    names = a.names or list(JOBS)
    J = [(w, f(), sp, o) for w, f, sp, o in ({**JOBS, **LONG}[n] for n in names)]
    bad = 0
    with ProcessPoolExecutor(12) as p:
        for s, ok, out, d in p.map(job, J):
            print(s.replace('\\n', '\n'), 'ok' if ok else 'WRONG (%s)' % d, flush=True)
            if a.show or not ok:
                print('\n---\n'.join(out))
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(J)) if bad else 0)
