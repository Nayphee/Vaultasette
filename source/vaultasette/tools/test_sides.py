#!/usr/bin/env python3
"""test_sides.py: backups of more than one side, in VICE, each side a tape of its own: the side's end read back before the
next one goes in, tapes that ran out before the program knew, and all of it restored from those tapes

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, socket, subprocess, sys, tempfile, time, traceback
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
import test_backup as TB, test_restore as TR
from test_model import disk, free
from test_restore import C1541, text
from vicerun import free_port
CLOCK = 985248
T0 = time.time()


def note(*a):
    """(DT_NOTE: how far a case is)"""
    if os.environ.get('DT_NOTE'):
        print('%6.1f' % (time.time() - T0), *a, file=sys.stderr, flush=True)


def taps(path):
    """a .tap's pulses: (bytes, cycles) each"""
    d, i = open(path, 'rb').read(), 20
    end = min(len(d), 20 + int.from_bytes(d[16:20], 'little'))
    out = []
    while i < end:
        n = 1 if d[i] else 4
        out.append((d[i:i + n], 8 * d[i] or int.from_bytes(d[i + 1:i + 4], 'little')))
        i += n
    return out


def write(path, ps, silence=0, ntsc=False):
    """them again, and so many seconds of nothing"""
    b = b''.join(x for x, _ in ps) + bytes([0, 0, 0, 240]) * round(silence * CLOCK / (240 << 16))
    open(path, 'wb').write(b'C64-TAPE-RAW' + bytes([1, 0, int(ntsc), 0]) + len(b).to_bytes(4, 'little') + b)


def parts(ps):
    """where the chunks on a tape begin and end: {number: [the first pulse of its pilot, the first after its last block (or the
    tape's end), one in the middle of that block's data]}"""
    cs, out, mid, num = [c for _, c in ps], {}, {}, None
    for h, d, at in tape.Tape(cs, True).blocks():
        n, long = at, sum(cs[at - 64:at]) / 64
        while n and abs(cs[n - 1] - long) < 40:
            n -= 1
        if num is not None and len(out[num]) < 2:
            out[num].append(n)
        num = None
        if h[3] | h[4] << 8 == 0x29e0:
            out[d[0] | d[1] << 8] = [n]
            now = d[0] | d[1] << 8
        if h[6] & tape.CHUNK:
            num, mid[now] = now, at + 40 + 2 * len(d)
    return {k: [x[0], x[1] if len(x) > 1 else len(cs), mid.get(k)] for k, x in out.items()}


def play(b, go, labels, timeout=300):
    """SPACE, PLAY when asked, and on to one of these: which. (the stops are there before the key: a short part has come and
    gone in the time it takes to press it)"""
    go.until('askset@l')
    go.press(' ')
    go.until('waitkey')
    at = {go.s[l]: (b.v.checkpoint(go.s[l]), l) for l in labels}
    b.v.resume()
    b.rs.sendall(b'tapectrl 1\nx\n')
    end = time.time() + timeout
    while time.time() < end:
        time.sleep(.15)
        pc = b.v.registers()['PC']
        if pc in at:
            break
        b.v.resume()
    else:
        raise RuntimeError('played, and stuck: PC $%04x\n%s' % (pc, text(b.v)))
    for n, _ in at.values():
        b.v.delete(n)
    return at[pc][1]


class Set:
    """a backup on several tapes. ends: what becomes of each side's end: {side: the first part that is lost, and how much of it is
    there (0 to 1)}"""

    def __init__(self, d, img, o):
        self.d, self.img, self.o, self.sides, self.said = d, img, o, [], []
        kind, tracks, size = tape.kind_of(len(img))
        self.kind = kind
        src = os.path.join(d, 'src' + ('.d64', '.d71', '.d81', '.d2m')[2 if 'image' in o else kind])
        if 'image' in o:
            f = os.path.join(d, 'img')
            open(f, 'wb').write(img)
            subprocess.run([C1541, '-format', 'work,01', 'd81', src, '-attach', src, '-write', f, 'disk.d64'], check=True, capture_output=True)
        elif kind == 3:
            TR.fd2000(src, tracks, img)
        else:
            open(src, 'wb').write(img)
        self.b = TB.Back(d, src, 1581 if 'image' in o else (1541, 1571, 1581, 2000)[kind], 'true' in o, 'ntsc' in o, o.get('machine', 'x64sc'), o.get('reu', 512))
        self.b.simpack = not {'pack', 'plain'} & set(o)
        self.b.s = {**self.b.s, **{k: dtbuild.program.reader[k] for k in ('sres', 'sback', 'sfirst', 'slost')}}
        go = self.go = object.__new__(TR.Run)
        go.v, go.s = self.b.v, {**dtbuild.restorer()[1], **dtbuild.program.verify}
        self.n = 0

    def reel(self, path):
        """this tape in the deck, at its start"""
        self.b.monitor('detach 1')
        self.b.monitor('attach "%s" 1' % path)

    def fresh(self):
        self.n += 1
        self.b.tap = os.path.join(self.d, 'side%d.tap' % self.n)
        TB.empty(self.b.tap, 'ntsc' in self.o)
        self.reel(self.b.tap)

    def start(self):
        b, o = self.b, self.o
        if 'image' in o:
            b.key('\x86'); b.line(''); b.line('DISK.D64')
        else:
            b.key('\x85'); b.line('')
            b.key('Y' if 'leave' in o else 'N')
        b.key('Y' if 'self' in o else 'N')
        b.key(str(o.get('speed', 1)))
        b.key('N' if 'plain' in o else 'Y')
        b.line(str(o.get('side', 5)))
        b.line('')
        b.until('waitrec')
        self.fresh()
        b.space()

    def write(self):
        """to the end: how it ended, the parts each side began with"""
        b, o = self.b, self.o
        self.start()
        firsts = [0]
        while True:
            stop = o.get('stop', {}).get(self.n)
            if stop is not None:                # (it ran out: the user sees it, later, and presses STOP)
                while int.from_bytes(b.v.read(b.s['cnum'], 2), 'little') < stop:
                    b.until('mainr')
                b.until('loop0')
                b.v.resume()
                time.sleep(.3)
                b.deck(0)
                b.until('getin')
                self.said.append(text(b.v))
                b.key('Y')
            e = b.until('dogo', 'back2', 'sres', 'gomenu', timeout=200)
            note('side', self.n, e)
            kept = b.whole() if e == 'dogo' else b''      # (before the machine goes on)
            if e in ('back2', 'gomenu'):
                self.sides.append(self.done(None))
                self.said.append(text(b.v))
                return e, firsts
            self.counted = int.from_bytes(b.v.read(b.s['sideu'], 2), 'little')
            self.sides.append(self.done(o.get('ends', {}).get(self.n)))
            if e == 'dogo':
                self.back()
                b.until('sback')
                r = b.v.registers()
                assert r['PC'] == b.s['sback'], 'back at $%04x' % r['PC']
                now, s = b.whole(), b.s
                bad = [0x200 + i for i, x in enumerate(kept) if now[i] != x and not 0x277 <= 0x200 + i < 0x318 and not 0x31a <= 0x200 + i < 0x800
                       and not 0xcf00 <= 0x200 + i < s['blob'] and i < 0xfd00 and not s['blobw'] <= 0x200 + i < s['over']]
                assert not bad, 'the program came back changed at %s' % ' '.join('$%04x' % x for x in bad[:12])
            if e == 'sres' or b.until('pgdeck', 'back2') != 'back2':
                b.deck(0)                       # (it asks for STOP before it goes on)
                e = b.until('waitrec@l')
            else:
                e = 'back2'
                b.deck(0)
            self.said.append(text(b.v))
            if e == 'back2':
                return e, firsts
            firsts.append(int.from_bytes(b.v.read(b.s['sfirst'], 2), 'little'))
            self.fresh()
            lost = b.v.read(b.s['slost'], 1)[0]
            b.v.write(b.s['nbad'], (77 * lost).to_bytes(2, 'little'))
            b.space()
            if lost:                            # (back to that part: what could not be read is counted from there, too)
                b.until('mainr')
                assert not any(b.v.read(b.s['nbad'], 2)), 'blocks that could not be read: counted twice'

    def done(self, lost):
        """the side as it is on tape: (its file). lost: what it lost"""
        b = self.b
        b.deck(0)
        b.monitor('detach 1')
        ps, f = taps(b.tap), b.tap[:-4] + 'x.tap'
        self.true = sum(c for _, c in ps) / CLOCK
        if lost is not None:
            num, much = lost
            p = parts(ps)
            at = p[num] if num in p else [len(ps), len(ps)]
            ps = ps[:int(at[0] + much * (at[1] - at[0]))]
        write(f, ps, 400, 'ntsc' in self.o)
        if 'hole' in self.o and self.n in self.o['hole']:       # (a place that does not read)
            m = parts(ps)[self.o['hole'][self.n]][2]
            write(f, ps[:m] + ps[m + 40:], 400, 'ntsc' in self.o)
        return f

    def back(self):
        """the program asks for the side's end: as the user does it. (dogo has not run yet: the machine is still)"""
        go, b, o = self.go, self.b, self.o
        go.until('askset@l')
        self.said.append(text(go.v))
        if 'skip' in o:
            go.press('\3')
            return
        e = None
        for turn in range(12):
            self.reel(self.sides[-1])
            if 'bent' in o and not turn:        # (a part whose crc is not the one it says)
                play(b, go, ('sound',))
                a = go.s['desc'] + 16
                go.v.write(a, bytes([go.v.read(a, 1)[0] ^ 1]))
                e = go.until('vexit', 'vyn@k', 'vsil@say')
                assert e == 'vyn@k', 'a part with a wrong crc was taken for good'
            else:
                e = play(b, go, ('vexit', 'vyn@k', 'vsil@say'))
            note('read back', e, int.from_bytes(go.v.read(go.s['chunk'], 2), 'little'))
            if e == 'vexit':                    # (the key stays down till it is back: write)
                return
            self.said.append(text(go.v))
            b.deck(0)
            if e == 'vyn@k':
                go.press('Y' if o.get('again', 0) > turn else 'N')
                if o.get('again', 0) <= turn:
                    go.until('vexit')
                    return
            go.until('askset@l', 'waitup@d')
        raise RuntimeError('no end to it')


def restore(S, img):
    """the tapes to a blank disk, each put in when the restorer asks: how it ended, sides, blocks that differ"""
    d, o = S.d, S.o
    kind, tracks, size = tape.kind_of(len(img))
    tgt = os.path.join(d, 'to' + ('.d64', '.d71', '.d81', '.d2m')[kind])
    TR.fd2000(tgt, tracks, TR.blank(3, tracks)) if kind == 3 else open(tgt, 'wb').write(TR.blank(kind, tracks))
    go = object.__new__(TR.Run)
    if 'self' in o:                             # (LOAD, on a C64 with nothing in it)
        port = free_port()
        go = TR.Run(S.sides[0], tgt, 'ntsc' in o, extra=['-remotemonitor', '-remotemonitoraddress', 'ip4://127.0.0.1:%d' % port])
        b = object.__new__(TB.Back)
        b.tv, b.v = go.tv, go.v
        b.v.resume()
        b.rs = socket.create_connection(('127.0.0.1', port), timeout=30)
    else:
        b = TB.Back(d, tgt, (1541, 1571, 1581, 2000)[kind], ntsc='ntsc' in o, machine=o.get('machine', 'x64sc'), play=S.sides[0])
    go.v, go.s = b.v, dtbuild.restorer()[1]
    said, n, errs = [], 0, 0
    try:
        if 'self' not in o:
            b.key('\x87')
            go.play(b.deck)
        TR.asked(go, fmt='N')
        e = go.until('turnover', 'bye', 'taperr', timeout=300)
        while True:
            note('restore', e)
            if e == 'bye':
                break
            if e == 'taperr':
                errs += 1
            n += 1
            if n >= len(S.sides):
                break
            go.until('askset@l', 'waitup@d')
            said.append(text(go.v))
            b.deck(0)
            if S.sides[n]:
                b.monitor('detach 1')
                b.monitor('attach "%s" 1' % S.sides[n])
            e = play(b, go, ('turnover', 'bye', 'taperr'))
        said.append(text(go.v))
    finally:
        b.close()
    new = open(tgt, 'rb').read()
    un = free(img) if 'leave' in o else set()
    if kind == 3:
        new = new[:size]
    diff = [i for i in range(size // 256) if i not in un and new[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    return e, n, errs, diff, said


NOISE, MIXED, D41 = (lambda: disk(2, 80, 1, 33)), (lambda: disk(2, 80, .3, 9)), (lambda: disk(fill=1, seed=2))
TWO = lambda: disk(2, 80, 1, 33, only=(20, 40), bam=True)
CASES = {   # first: the part each side begins with
    'four sides': (NOISE, {'first': [0, 4, 9, 15]}),
    'two sides': (MIXED, {'first': [0, 4]}),
    'the leader': (NOISE, {'ends': {1: (3, .4), 2: (7, 0)}}),
    'the last side': (MIXED, {'ends': {2: (5, .5)}}),
    'ran out unseen': (NOISE, {'side': 0, 'stop': {1: 7}, 'ends': {1: (2, .5)}}),
    'nothing on it': (MIXED, {'side': 0, 'stop': {1: 3}, 'ends': {1: (0, .2)}}),
    'a hole': (TWO, {'hole': {1: 1}, 'again': 1}),
    'a wrong crc': (TWO, {'bent': 1, 'again': 1}),
    'not read back': (MIXED, {'skip': 1}),
    'a 1541': (D41, {'true': 1, 'ends': {1: (2, .5)}}),
    'an image file': (D41, {'image': 1, 'ends': {1: (2, .5)}}),
    'a partition': (lambda: disk(3, 25, .1, 7), {'ends': {1: (3, .5)}}),
    'by itself': (D41, {'self': 1, 'ends': {1: (2, .5), 2: (3, 0)}}),
    'NTSC': (D41, {'ntsc': 1, 'self': 1, 'ends': {1: (2, .5)}}),
    '8 MB': (D41, {'reu': 8192, 'ends': {1: (1, .5)}}),
    'its own packer': (TWO, {'pack': 1, 'ends': {1: (1, .5)}}),
    'ran out at once': (TWO, {'side': 0, 'stop': {1: 0}, 'first': [0, 0], 'from': 1}),
    'a C128': (TWO, {'machine': 'x128', 'ends': {1: (1, .5)}}),
    'not packed': (D41, {'plain': 1, 'self': 1, 'ends': {1: (2, .5)}}),
    'not packed, two sides': (MIXED, {'plain': 1}),
    'made by 1.0': (D41, {'form': 1, 'turns': (1, 3)}),
    'made here': (D41, {'form': 2, 'turns': (1, 2)}),
}


def job(k):
    t, (make, o) = time.time(), CASES[k]
    d = tempfile.mkdtemp(prefix='ds-', dir=os.environ.get('DT_TMP'))
    img, out, bad = make(), [], []
    try:
        if 'form' in o:                         # (a tape of the PC's, with its sides one after another: 1.0's format, and this)
            S = object.__new__(Set)
            S.d, S.o, S.sides = d, o, [os.path.join(d, 'all.tap')] + [None] * len(o['turns'])
            tape.tap_write(S.sides[0], tape.tape(img, 'normal', None, tape.pack6502, form=o['form'], sides=o['turns'], leader=0x800)[0], False)
            e, n, errs, diff, out = restore(S, img)
            ok = e == 'bye' and n == len(o['turns']) and not errs and not diff
            return '%-18s format %d: %s after %d changes (%d at an error), %d of %d blocks differ; %.0f s' % (
                k, o['form'], e, n, errs, len(diff), len(img) // 256, time.time() - t), ok, out
        S = Set(d, img, o)
        try:
            e, first = S.write()
        finally:
            S.b.close()
            out += S.said
        if e != 'back2':
            bad.append('ended at ' + e)
        if 'first' in o and first != o['first']:
            bad.append('sides begin with parts %s' % first)
        want = {n: x[0] for n, x in o.get('ends', {}).items()}
        for n, x in {**want, **o.get('hole', {})}.items():
            if n >= len(first) or first[n] != x:
                bad.append('side %d lost part %d; the next begins with %s' % (n, x, first[n:n + 1]))
        S.sides = S.sides[o.get('from', 0):]
        e, n, errs, diff, said = restore(S, img)
        out += said
        if e != 'bye' or diff or n != len(S.sides) - 1:
            bad.append('restored: %s after %d changes, %d differ' % (e, n, len(diff)))
        return '%-18s %d sides from parts %s; restored with %d changes (%d at an error), %d of %d blocks differ; %.0f s%s' % (
            k, len(S.sides), first, n, errs, len(diff), len(img) // 256, time.time() - t, ''.join('; ' + b for b in bad)), not bad, out
    except Exception as x:
        return '%-18s %s: %s' % (k, type(x).__name__, x), False, out + [traceback.format_exc()[-900:]]


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('-v', action='store_true', help='what the screens said')
    ap.add_argument('names', nargs='*', help='; '.join(CASES))
    a = ap.parse_args()
    names, bad = a.names or list(CASES), 0
    dtbuild.program()
    with ProcessPoolExecutor(4) as p:
        for s, ok, out in p.map(job, names):
            print(s, 'ok' if ok else 'WRONG', flush=True)
            if a.v or not ok:
                print('\n-----\n'.join(out), flush=True)
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(names)) if bad else 0)
