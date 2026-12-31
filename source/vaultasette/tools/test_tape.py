#!/usr/bin/env python3
"""test_tape.py: the tape when it is not perfect, in VICE: decks off speed, wow, jitter, dropouts; a tape
stopped while it is written; the end of a side

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, math, os, random, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
import test_backup as TB, test_restore as TR
from test_model import disk
from test_restore import text


def deck(ps, speed=0.0, wow=0.0, jitter=0.0, seed=1, drop=()):
    """the pulses as another deck plays them: speed off by a part, wow that much either way at 1.1 Hz and
    flutter a third of it at 9 Hz, each edge moved by a normal error of so many cycles; drop: places (0-1) where
    30 pulses are lost"""
    r, t, out, last = random.Random(seed), 0.0, [], 0.0
    lost = {int(len(ps) * d) + k for d in drop for k in range(30)}
    for i, p in enumerate(ps):
        s = t / 985248
        t += p / (1 + speed + wow * math.sin(6.283 * 1.1 * s) + wow / 3 * math.sin(6.283 * 9 * s))
        if i in lost:
            continue
        e = t + r.gauss(0, jitter)
        out.append(max(40, e - last))
        last = e
    return out


def program(d, tapf, ntsc=False):
    """the program with this tape in the deck, F7 pressed, PLAY down: (it, its restorer as a TR.Run)"""
    src = os.path.join(d, 'none.d64')
    open(src, 'wb').write(TR.blank(0, 35))
    b = TB.Back(d, src, 1541, ntsc=ntsc, reu=0, play=tapf)
    b.key('\x88')
    go = object.__new__(TR.Run)
    go.v, go.s = b.v, dtbuild.restorer()[1]
    go.play(b.deck)
    return b, go


def signal(o, d):
    """a tape of 60 sectors of noise and text played so: the check's tape errors"""
    ps, _ = tape.tape(disk(fill=.09, seed=31), o['speed'], None, tape.pack6502)
    tf = os.path.join(d, 't.tap')
    tape.tap_write(tf, deck(ps, *o['deck']))
    b, go = program(d, tf)
    try:
        end = go.until('bye', 'taperr')
        return end == 'bye', '%s' % ('good' if end == 'bye' else 'a tape error')
    finally:
        b.close()


def dropout(o, d):
    """a hole in the first chunk: the error, STOP, rewind to the start, PLAY, on to the end"""
    ps, _ = tape.tape(disk(fill=.09, seed=31), 'normal', None, tape.pack6502)
    tf = os.path.join(d, 't.tap')
    good = tape.tap_write(tf, deck(ps, drop=(.8,)) if not o.get('twice') else ps[:int(len(ps) * .8)] + [90000] + ps[30000:])
    b, go = program(d, tf)
    try:
        end = go.until('bye', 'taperr')
        if end == 'bye':
            return False, 'the hole was not seen'
        go.until('waitup@d')
        shown = 'TAPE ERROR' in text(go.v) and 'PRESS STOP' in text(go.v)
        if not o.get('twice'):                  # (the image has the hole for good: a whole one in its place)
            b.deck(0)
            go.until('askset@l')
            return shown, 'seen, and said' if shown else 'nothing said'
        b.deck(0)                               # (written twice, the first one cut: on without a rewind)
        go.play(b.deck)
        end = go.until('bye', 'taperr')
        return end == 'bye' and shown, 'seen; on from the second copy: ' + end
    finally:
        b.close()


def damaged(o, d):
    """a block that is right by its check byte and is not to be taken: a gap in its data or in its header (both read as they were
    written), or a header that says another place. seen, said, and on from the tape as it was"""
    ps, _ = tape.tape(disk(fill=.09, seed=31), 'normal', None, tape.pack6502)
    h, bl = tape.SPEEDS['normal'][1], list(tape.Tape(ps).blocks())
    hd, data, at = bl[2]                        # (the disk's, the chunk's descriptor, then its stream)
    assert not hd[6] & (tape.DISK | tape.CHUNK) and len(data) > 3800, bytes(hd).hex()
    n, bad = len(tape.classes(bytes(hd))), list(ps)
    if 'place' in o:
        x = list(hd[:7])
        x[4], x[5] = o['place'](x[4], x[5])
        c = 0xa5
        for b in x:
            c ^= b
        bad[at + 1:at + 1 + n] = [tape.pulse(k, 4, h) for k in tape.classes(bytes(x + [c]))]
    else:
        i, m = (at + 1, 4) if 'header' in o else (at + 1 + n + 5000, tape.SPEEDS['normal'][0])
        while ps[i] != m * h + 8:               # (a one alone: what a gap is read as)
            i += 1
        assert i < at + 1 + n or 'header' not in o
        bad[i] = 25 * h                         # (a longer one VICE's own tape port makes noise of)
    f = [os.path.join(d, x) for x in ('bad.tap', 'good.tap')]
    tape.tap_write(f[0], bad)
    tape.tap_write(f[1], ps)
    b, go = program(d, f[0])
    try:
        end = go.until('bye', 'taperr')
        if end == 'bye':
            return False, 'not seen'
        b.deck(0)
        b.monitor('detach 1')
        b.monitor('attach "%s" 1' % f[1])
        go.play(b.deck)
        end = go.until('bye', 'taperr')
        return end == 'bye', 'seen; then ' + end
    finally:
        b.close()


def false(o, d):
    """before the disk's block a header that is none: its sum right, its flag the disk's, its address not. (found on a tape of
    the program's own: F5 went after such a one in the restorer's bytes, which it passes over, and the disk's never came)"""
    ps, _ = tape.tape(disk(fill=.09, seed=31), 'normal', None, tape.pack6502)
    sp, at = tape.SPEEDS['normal'], o['at']
    x = tape.block(0x11, 0x1234, at, bytes(-at % 256 or 256), tape.DISK, sp, 2 * tape.GAP)
    tf = os.path.join(d, 't.tap')
    tape.tap_write(tf, x + [9000] + ps)
    b, go = program(d, tf)
    try:
        end = go.until('bye', 'taperr')
        return end == 'bye', 'one at $%04x: %s' % (at, end)
    finally:
        b.close()


def stopped(o, d):
    """STOP while the chunk is written: said, written again; the check takes the second copy"""
    src = os.path.join(d, 'src.d64')
    img = disk(**TB.SMALL)
    open(src, 'wb').write(img)
    b = TB.Back(d, src, 1541)
    try:
        b.key('\x85'); b.line(''); b.key('N'); b.key('N'); b.key('2'); b.key('Y'); b.line('0'); b.line(''); b.space()
        b.until('loop0')
        n = b.v.checkpoint(b.s['loop0'])        # some way in: past the disk's block
        b.v.delete(n)
        b.v.resume()
        for _ in range(200):
            time.sleep(0.05)
            hi = b.v.read(0xdf05, 2)
            b.v.resume()
            if (hi[0] | (hi[1] & 7) << 8) >= 0x100 + (33000 >> 8):
                break
        b.deck(0)
        b.until('getin')
        used = [int.from_bytes(b.v.read(b.s[k], 2), 'little') for k in ('sideu', 'psec')]
        said = 'TAPE STOPPED' in text(b.v) and 'RUN TO ITS END' in text(b.v) and used[0] == used[1] > 0      # (the side is that much shorter)
        b.key('N')
        b.space()
        end = b.until('back2', 'gomenu')
    finally:
        b.close()
    b, go = program(d, b.tap)
    try:
        end2 = go.until('bye', 'taperr')
        if end2 == 'taperr':                    # (its first copy was cut in the middle)
            b.deck(0)
            go.play(b.deck)
            end2 = 'an error, then ' + go.until('bye', 'taperr')
        return said and end == 'back2' and end2.endswith('bye'), 'said: %s; written: %s; checked: %s' % (said, end, end2)
    finally:
        b.close()


def turned(o, d):
    """two chunks and a side with room for one: turned over in the writing and in the reading. (its end is not read back here:
    test_sides.py)"""
    def skip():
        """RUN/STOP where the side's end is to be read back; the deck's switch may stick"""
        go = object.__new__(TR.Run)
        go.v, go.s = b.v, {**dtbuild.restorer()[1], **dtbuild.program.verify}
        go.until('waitup@d')
        shown = 'WHAT HAS COME THROUGH' in text(b.v)
        go.press(' ') if 'stick' in o else b.deck(0)
        go.until('askset@l')
        go.press('\3')
        return shown
    src = os.path.join(d, 'src.d81')            # (3,200 sectors: two chunks whatever is in them)
    img = disk(2, 80, 1, 33, only=(40,), bam=True)
    open(src, 'wb').write(img)
    b = TB.Back(d, src, 1581)
    b.simpack = True
    try:
        b.key('\x85'); b.line(''); b.key('Y'); b.key('N'); b.key('4'); b.key('Y'); b.line('5'); b.line(''); b.space()
        b.until('wrchunk')
        b.until('rdchunk')
        b.v.write(b.s['sideu'], (294).to_bytes(2, 'little'))    # (4 min 54 of 5 gone)
        b.until('dogo')
        said = skip()
        if 'stick' in o:                        # (the switch stays closed: SPACE each time)
            for l in ('waitup@d', 'waitrec@l', 'waitrec@w', 'waitrec@x'):
                b.v.feed(b' ')
                b.until(l)
        else:
            b.until('waitrec@l')
            said = said and 'NOT READ BACK' in text(b.v) and 'PART 2 GOES ON THE NEXT' in text(b.v)
            b.space()
        b.until('dogo')                         # (the last one ends near its end too: 5 minutes)
        said = skip() and said
        end = b.until('back2', 'gomenu')
    finally:
        b.close()
    b, go = program(d, b.tap)
    try:
        end2 = go.until('turnover', 'bye', 'taperr')
        if end2 == 'turnover':
            go.until('waitup@d')
            b.deck(0)
            go.play(b.deck)
            end2 = 'turned over, then ' + go.until('bye', 'taperr')
        return said and end == 'back2' and end2 == 'turned over, then bye', 'said: %s; written: %s; checked: %s' % (said, end, end2)
    finally:
        b.close()


def wound(o, d):
    """the tape set before RECORD: the motor runs with any key on the deck; only SPACE goes on; with a key still down
    STOP is asked for first; and then RECORD waits for a key"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(**TB.SMALL))
    jd = 'jd' in o
    b = TB.Back(d, src, 1541, jd, extra=TB.kern(o), blank=100)
    b.simpack = True
    bad = []

    def look(what, motor, at='waitrec@l'):
        """a while on: still there? the motor as it is to be?"""
        for l in ('rdchunk', 'waitrec@x'):
            c = b.v.checkpoint(b.s[l])
            b.v.resume()
            time.sleep(0.4)
            if b.v.registers()['PC'] == b.s[l]:
                bad.append(what + ': went on')
            b.v.delete(c)
        on = not b.v.read(1, 1)[0] & 0x20
        if on != motor:
            bad.append(what + ': the motor is ' + ('on' if on else 'off'))
        b.until(at)                             # (or stuck)
    try:
        b.key('\x85'); b.line(''); b.key('N'); b.key('N'); b.key('4'); b.key('Y'); b.line('0')
        b.until('input')
        b.v.feed(b'\r')
        b.until('waitrec')
        b.v.write(0x277, b' ')                  # (SPACE typed ahead: not to count)
        b.v.write(0xc6, b'\1')
        b.until('waitrec@l')
        look('keys up', False)
        for k, n in ((1, 'a key down'), (0, 'STOP'), (1, 'a key down again')):
            b.deck(k)                           # (PLAY: to the C64 every key is the same, and VICE's REWIND comes
            look(n, k != 0)                     # up by itself where the tape begins)
        b.v.feed(b' ')
        b.until('waitup@d')
        if 'PRESS STOP ON TAPE FIRST' not in text(b.v):
            bad.append('SPACE with a key down: nothing said')
        look('SPACE with a key down', False, 'waitup@d')
        b.deck(0)
        b.until('waitrec@w')
        if 'PRESS RECORD AND PLAY' not in text(b.v):
            bad.append('RECORD not asked for')
        look('asked for RECORD', False, 'waitrec@w')
    finally:
        b.close()
    return not bad, '; '.join(bad) or 'the motor follows the keys; on only at SPACE, STOP, RECORD'


def sticks(o, d):
    """the deck's switch closed when no key is down: SPACE goes past every wait for it, to a good tape, and through its check"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(**TB.SMALL))
    b = TB.Back(d, src, 1541)
    b.simpack = True
    bad = []

    def sees(v, *words):
        for w in words:
            if w not in text(v):
                bad.append('not said: ' + w)
    try:
        b.key('\x85'); b.line(''); b.key('N'); b.key('N'); b.key('4'); b.key('Y'); b.line('0')
        b.until('input')
        b.deck(4)                               # (RECORD down all along: to the program it is a switch that sticks)
        b.v.feed(b'\r')
        b.until('waitup@d')
        b.until('waitup@d')
        sees(b.v, 'PRESS STOP ON TAPE FIRST', 'ALREADY UP? THEN SPACE')
        for l in ('waitrec@l', 'waitrec@w', 'waitrec@x'):
            b.v.feed(b' ')
            b.until(l)
            if l == 'waitrec@w':
                b.until(l)
                sees(b.v, 'PRESS RECORD AND PLAY', 'THEN PRESS SPACE')
        end = b.until('back2', 'gomenu')
    finally:
        b.close()
    ps = tape.tap_read(b.tap)
    got = tape.untape(ps, tape.unpack)[0]
    if end != 'back2' or got != disk(**TB.SMALL):
        bad.append('the tape is wrong: ' + end)
    b = TB.Back(d, src, 1541, reu=0, play=b.tap)
    try:
        b.key('\x88')
        b.deck(1)
        go = object.__new__(TR.Run)
        go.v, go.s = b.v, dtbuild.restorer()[1]
        go.until('waitup@d')
        go.until('waitup@d')
        sees(b.v, 'PRESS STOP ON TAPE', 'ALREADY UP? THEN SPACE')
        go.press(' ')
        go.until('askset@l')
        go.press(' ')
        go.until('waitkey')
        sees(b.v, 'PRESS PLAY ON TAPE', 'THEN SPACE.')
        go.press(' ')
        end = go.until('bye', 'taperr')
        if end != 'bye':
            bad.append('its check: ' + end)
    finally:
        b.close()
    return not bad, '; '.join(bad) or 'SPACE went on each time; the tape is right, and its check'


HOLD = 0x2a8                                    # an interrupt of our own, for a SPACE held down as the KERNAL's key scan finds one ($3c in
STUB = bytes.fromhex('20eaff ada702 d006 2087ea 4c7eea'    # $cb), and the KERNAL's own code from there on: its waits, its repeats
                     'a981 85f5 a9eb 85f6 a93c 85cb 20e0ea 4c7eea')     # jsr udtim; held? no: jsr scnkey; else the table, the key, jsr $eae0


def held(o, d):
    """SPACE held down for seconds, or pressed twice, and a flicker of the deck's line, are no RECORD and no PLAY; a key that
    stays down is. stick: the deck's switch closed when no key is down: a SPACE held answers one question, not two"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(**TB.SMALL))
    play = None
    if 'check' in o:
        play = os.path.join(d, 'in.tap')
        tape.tap_write(play, tape.tape(disk(**TB.SMALL), 'turbo', None, tape.pack6502)[0])
    b = TB.Back(d, src, 1541, extra=TB.kern(o), play=play, blank=100)
    b.simpack = True
    r = b                                       # whose labels
    bad, n = [], 0

    def went(sec=.6):
        """on for a while (the emulator: many times that): did it go on?"""
        c = b.v.checkpoint(r.s[go])
        b.v.resume()
        time.sleep(sec)
        x = b.v.registers()['PC'] == r.s[go]
        b.v.delete(c)
        return x

    def look(what, words):
        nonlocal n
        n += 1
        if went():
            bad.append(what + ': went on')
        elif words not in text(b.v):
            bad.append(what + ': not said: ' + words)
        return not bad
    try:
        if 'check' in o:
            b.key('\x88')
            b.until('dorest')
            r = object.__new__(TR.Run)
            r.v, r.s = b.v, dtbuild.restorer()[1]
            prog, go, says = 'waitkey', 'waitkey@go', 'PRESS PLAY ON TAPE'
            r.until('askset@l')
            assert not went(), 'went on by itself'
            b.v.track()
            for what in 'SPACE', 'SPACE again':
                r.press(' ')
                r.until('bounce')
                j = b.v.clock()
                r.until('bounce@e')
                j = b.v.clock() - j
                if not 19000 <= j <= 40000:     # (a key's bounce waited out, one picture or two: on a CPU of any speed)
                    return False, 'a key: %d cycles after it' % j
                if not look(what, says):
                    return False, bad[0]
        else:
            prog, go, says = 'waitrec@w', 'rdchunk', 'PRESS RECORD AND PLAY'
            b.key('\x85'); b.line(''); b.key('N'); b.key('N'); b.key('4'); b.key('Y'); b.line('0')
            b.until('input')
            b.v.feed(b'\r')
            b.until('waitrec@l')
            hold = lambda x: b.v.write(HOLD - 1, bytes([x]))
            hold(0)
            b.v.write(HOLD, STUB)
            b.v.write(0x314, bytes([HOLD & 255, HOLD >> 8]))
            assert b.v.read(0x314, 2) == bytes([HOLD & 255, HOLD >> 8])
            assert not went(), 'went on by itself'
            if 'stick' in o:
                b.deck(4)
                for what, x, words in (('SPACE held, the switch closed', 1, 'PRESS STOP ON TAPE'), ('let go', 0, 'PRESS STOP ON TAPE'),
                                       ('SPACE held again', 1, says), ('let go again', 0, says)):
                    hold(x)
                    if not look(what, words):
                        return False, bad[0]
                hold(1)
                assert went(1.5), 'a third SPACE did not go on'
                return True, '%d looks: one question a SPACE' % (n + 1)
            for what, x in ('SPACE held', 1), ('let go', 0), ('SPACE held again', 1), ('let go again', 0):
                hold(x)
                if not look(what, says):
                    return False, bad[0]
        at = r.s.get('dkline') or r.s[prog] + bytes(b.v.read(r.s[prog], 64)).index(b'\xa5\1\x29\x10') + 2
        for run in 1, 40, 1500:                 # (looks at the line that find it down; 1,500: about 50 ms)
            c, x = b.v.checkpoint(at), b.v.checkpoint(r.s[go])
            for _ in range(run):
                b.v.run(timeout=30)
                g = b.v.registers()
                if g['PC'] == r.s[go]:
                    break
                assert g['PC'] == at, '%04x' % g['PC']
                b.regs(A=g['A'] & 0xef)
            b.v.delete(c)
            b.v.delete(x)
            if g['PC'] == r.s[go] or went():
                return False, 'a flicker of %d looks: went on' % run
            n += 1
        c = b.v.checkpoint(r.s[go])             # (there before the key: it goes on at once)
        b.deck(4 if r is b else 1)
        for _ in range(100):
            if b.v.registers()['PC'] == r.s[go]:
                break
            b.v.resume()
            time.sleep(.1)
        else:
            return False, 'a key that stays down: did not go on'
        b.v.delete(c)
    finally:
        b.close()
    return True, '%d looks: only a key that stays down goes on' % (n + 1)


DECKS = {'as made': (0, 0, 0), '6% fast': (.06, .003, 4), '6% slow': (-.06, .003, 4), 'wow 1.5%': (0, .015, 4), 'jitter 4': (0, .003, 4)}
CASES = {'%s, %s' % (s, k): (signal, {'speed': s, 'deck': v}) for s in ('safe', 'normal', 'fast', 'turbo') for k, v in DECKS.items()}
SWEEP = {'sweep %s, jitter %d' % (s, j): (signal, {'speed': s, 'deck': (0, .003, j)}) for s in ('safe', 'normal', 'fast', 'turbo') for j in (4, 8, 10, 12, 16, 20, 24)}
CASES.update({'a false header': (false, {'at': 0x9000}), 'a false header, 2': (false, {'at': 0x18c0}), 'a false header, 3': (false, {'at': 0x29c0}), 'a gap in a block': (damaged, {}), 'a gap in a header': (damaged, {'header': 1}), 'a header of page 4': (damaged, {'place': lambda p, n: (4, n)}), 'a header of 0 pages': (damaged, {'place': lambda p, n: (p, 0)}), 'a header past the end': (damaged, {'place': lambda p, n: (0xfc, n)}),
    'a hole': (dropout, {}), 'cut and written twice': (dropout, {'twice': 1}), 'stopped in the writing': (stopped, {}), 'the end of a side': (turned, {}), 'the end of a side, a sticking switch': (turned, {'stick': 1}), 'wound first': (wound, {}), 'a sticking switch': (sticks, {}), 'SPACE held, a flicker': (held, {}), 'SPACE held, a sticking switch': (held, {'stick': 1}), 'SPACE twice, a flicker, F7': (held, {'check': 1})})
if TB.KERNAL:
    CASES['wound first, other KERNAL'] = (wound, {'jd': 1})


def job(k):
    f, o = {**CASES, **SWEEP}[k]
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    t = time.time()
    try:
        ok, s = f(o, d)
    except Exception as e:
        ok, s = False, '%s: %s' % (type(e).__name__, e)
    return '%-24s %s (%.0f s)' % (k, s, time.time() - t), ok


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('names', nargs='*', help='; '.join(CASES))
    a = ap.parse_args()
    bad, names = 0, [k for k in (SWEEP if a.names == ['sweep'] else CASES) if not a.names or any(n in k for n in a.names)]
    with ProcessPoolExecutor(14) as p:
        for s, ok in p.map(job, names):
            print(s, 'ok' if ok else 'WRONG', flush=True)
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(names)) if bad else 0)
