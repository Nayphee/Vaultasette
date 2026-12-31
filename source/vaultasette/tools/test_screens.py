#!/usr/bin/env python3
"""test_screens.py: the pages of both programs in VICE, each letter in its place and colour, against screens.txt (looked at
by eye when it was saved: --save writes it anew)

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
import test_backup as TB, test_restore as T, test_drives as D, test_sides
from test_model import disk
from test_restore import text
from vicerun import TestVice

SAVED = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'screens.txt')


def page(v):
    """the screen as lines: border, background and letters' set; then each row's letters and, under them, their colours (a
    reversed letter's 16 higher: g to v)"""
    sc, co, r = v.read(0x400, 1000), v.read(0xd800, 1000), v.read(0xd000, 0x30)
    out = ['border %x, background %x, letters %02x, picture %x' % (r[0x20] & 15, r[0x21] & 15, r[0x18] & 0xfe, r[0x11] >> 4 & 1)]
    ch = lambda c: chr(c + 96) if 0 < c < 27 else chr(c) if 32 <= c < 64 or 64 < c < 91 else '@' if not c else chr(0x2800 + c)
    for i in range(0, 1000, 40):
        s, c = sc[i:i + 40], co[i:i + 40]
        if any(x != 32 for x in s):
            out.append('%2d|%s|' % (i // 40, ''.join(ch(x & 127) for x in s)))
            out.append('  |%s|' % ''.join(' ' if x == 32 else '0123456789abcdefghijklmnopqrstuv'[(y & 15) + (x >> 3 & 16)] for x, y in zip(s, c)))
    return out


def backup(d, got):
    """F1, each question, the tape, the packing and the end; then the messages that need no drive"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(TB.disk(**TB.SMALL))
    b = TB.Back(d, src, 1541)
    b.simpack = True
    try:
        b.until('getin')                        # (not menu@k: it may be there already)
        got('menu', b.v)
        b.key('\x85')
        b.until('input')
        got('which drive', b.v)
        b.line('', True)
        b.key('Y')
        b.key('Y')
        b.key('2')
        packask(b, got)
        b.line('45')
        b.until('input')
        got('every question', b.v)
        b.line('', True)
        b.until('waitrec@l')
        got('the tape to be set', b.v)
        b.v.feed(b' ')
        b.until('waitrec@w')
        got('RECORD and PLAY', b.v)
        b.deck(4)
        for _ in range(20):                     # (it runs on by itself after the key: to a track that is still ahead)
            b.until('showtr')
            if 'TRACK 10' in text(b.v):
                break
        else:
            raise AssertionError('no track 10')
        b.until('unused')
        got('it reads', b.v)
        b.until('wtape')
        got('it writes', b.v)
        b.until('back2')
        b.until('getin')
        got('done', b.v)
        b.deck(0)
        b.key(' ')
        b.key('\x86')
        b.line('')
        b.line('NOTHING')
        b.until('back2')
        b.until('getin')
        got('no such file', b.v)
        b.key(' ')
        b.key('\x85')
        b.line('')
        for k in 'YN4N':
            b.key(k)
        b.line('0')
        b.line('')
        b.space()
        b.until('packit@p1')
        b.until('hide')
        got('it is not packed', b.v)
        assert b.until('back2', 'pack') == 'back2'
        b.deck(0)
        b.key(' ')
        b.key('\x85')
        b.line('')
        for k in 'NN4Y':
            b.key(k)
        b.line('0')
        b.line('')
        b.until('waitrec@l')
        for m in ('m_stopd', 'm_full', 'm_again'):
            a = b.s[m]
            b.regs(PC=b.s['askat'], A=a & 255, Y=a >> 8, X=8)
            b.until('print@x')
            got(m, b.v)
    finally:
        b.close()


def packask(b, got):
    """the question if it is to be packed: what RETURN is on a fast machine and on a slow one. (left with yes)"""
    v, s = b.v, b.s
    for fast in (0, 1):
        b.until('getin')
        assert fast or (v.read(s['depth'], 1)[0], v.read(s['pkh'], 1)[0]) == (32, 2)
        got('Pack it, on a %s machine' % ('fast' if fast else 'slow'), v)
        sp = v.registers()['SP']
        for k in b'x \r':                      # (only the last one is an answer)
            assert v.registers()['SP'] == sp
            v.feed(bytes([k]))
            b.until('getin@x')
            if k != 13:
                b.until('getin')
        b.until('wipe')
        assert v.read(s['plain'], 1)[0] == 1 - fast, 'RETURN on a %s machine' % ('fast' if fast else 'slow')
        if not fast:                            # (a C128's words, a partition's hours, one hour)
            for tb, h in ((3, 191), (0, 1)):
                v.write(s['turbo'], bytes([tb]))
                v.write(s['pkh'], bytes([h]))
                b.regs(PC=s['askpack'])         # (its return address is still there)
                b.until('getin')
                got('Pack it, %d hours, turbo %d' % (h, tb), v)
                v.feed(b'N')
                b.until('wipe')
            # (VICE has no fast one: as init leaves it there, asked once more)
            v.write(s['depth'], b'\xff')
            v.write(0x400 + 16 * 40, b' ' * 40)
            b.regs(PC=s['askpack'])             # (its return address is still there)
    v.write(s['depth'], b'\x20')


def sides(d, got):
    """a side's end: read back, good; not heard; a part that came wrong; what the next side begins with"""
    src = os.path.join(d, 'src.d81')            # (two chunks: test_tape.py turned)
    open(src, 'wb').write(disk(2, 80, 1, 33, only=(40,), bam=True))
    b = TB.Back(d, src, 1581)
    b.simpack = True
    b.s = {**b.s, **{k: dtbuild.program.reader[k] for k in ('sres', 'send')}}
    go = object.__new__(T.Run)
    go.v, go.s = b.v, {**dtbuild.restorer()[1], **dtbuild.program.verify}
    try:
        b.key('\x85'); b.line(''); b.key('Y'); b.key('N'); b.key('4'); b.key('Y'); b.line('5'); b.line(''); b.space()
        b.until('wrchunk')
        b.until('rdchunk')
        b.v.write(b.s['sideu'], (294).to_bytes(2, 'little'))    # (4 min 54 of 5 gone)
        b.until('dogo')
        b.deck(0)
        b.monitor('detach 1')
        f, blank = d + '/side.tap', d + '/blank.tap'
        test_sides.write(f, test_sides.taps(b.tap), 400)
        test_sides.write(blank, [], 400)
        go.until('askset@l')
        got('to be wound back', go.v)
        b.monitor('attach "%s" 1' % f)
        go.play(b.deck)
        go.until('vexit')
        got('its part is good', go.v)
        b.deck(0)
        b.until('waitrec@l')
        got('the next side', b.v)
        b.tap = d + '/two.tap'
        TB.empty(b.tap)
        b.monitor('detach 1')
        b.monitor('attach "%s" 1' % b.tap)
        b.space()
        b.until('wrchunk')
        b.until('sendck')
        b.v.write(b.s['sideu'], (290).to_bytes(2, 'little'))    # (and this one, late as well)
        b.until('dogo')
        b.deck(0)
        for turn in 'YN':
            b.monitor('detach 1')
            b.monitor('attach "%s" 1' % blank)
            go.play(b.deck)
            go.until('vyn@k')
            b.deck(0)
            if turn == 'Y':
                got('nothing heard', go.v)
            go.press(turn)
            if turn == 'Y':
                go.until('askset@l')
                for m in ('v_far', 'v_more'):
                    a = go.s[m]
                    b.regs(PC=go.s['vtry'], A=a & 255, Y=a >> 8)
                    go.until('askset@l')
                    got(m, go.v)
                b.regs(PC=go.s['verr'])
                go.until('vyn@k')
                got('a part that came wrong', go.v)
                go.press('Y')
                go.until('askset@l')
        b.until('waitrec@l')
        got('nothing on it', b.v)
        b.v.write(b.s['send'], b'\0')           # (and not the disk's last part)
        b.regs(PC=b.s['sres'], A=0)
        b.until('waitrec@l')
        got('not read back', b.v)
    finally:
        b.close()


def other(d, got):
    """the menus of machines that lack something, and F7: the tape to be set, and a good tape's end"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=0))
    for k, o in (('no REU', {'reu': 0}), ('a SuperCPU', {'machine': 'xscpu64'}), ('a C128', {'machine': 'x128'})):
        b = TB.Back(d, src, 1541, **o)
        try:
            b.until('getin')
            got(k, b.v)
        finally:
            b.close()
    b = TB.Back(d, src, 1541)
    try:                                        # (VICE has no such machine: as init leaves it there, test_sim.py byhand)
        b.until('getin')
        b.v.write(b.s['byhand'], b'\1')
        b.v.write(b.s['reuok'], b'\0')
        b.regs(PC=b.s['menu'])
        b.until('page')
        b.until('menu@k')
        got('a turbo set by hand', b.v)
        for k in '\x85\x86':                    # (F1 and F3 do nothing)
            b.key(k)
        b.until('getin')
        assert 'MAIN MENU' in text(b.v).upper()
    finally:
        b.close()
    ps, _ = tape.tape(T.disk(fill=1, seed=5), 'turbo', None, tape.pack6502, unused=T.but(0, 35, 1))
    tape.tap_write(d + '/t.tap', ps, False)
    b = TB.Back(d, src, 1541, play=d + '/t.tap')
    try:
        b.key('\x88')
        go = object.__new__(T.Run)
        go.v, go.s = b.v, dtbuild.restorer()[1]
        go.until('askset@l')
        got('F7: the tape to be set', b.v)
        go.play(b.deck)
        go.until('bye')
        go.until('scankey')
        got('F7: a good tape', b.v)
    finally:
        b.close()


def restore(d, got):
    """a self-restoring tape: its drives, its questions, a disk of the wrong kind, the writing, the end"""
    def start(drv, kind, tr, only, old=False):
        ps, _ = tape.tape(disk(kind, tr, .5, 5, only=only), 'turbo', dtbuild.boot('turbo'), tape.pack6502, leader=0x800, unused=T.but(kind, tr, *only))
        tape.tap_write(d + '/t.tap', ps, False)
        ex = []
        for n in range(8, 12):
            ex += D.drive(d, n, drv[n], kind, tr, old)[0] if n in drv else ['-drive%dtype' % n, '0']
        r = object.__new__(T.Run)
        r.tv = TestVice(d + '/t.tap', extra=ex)
        r.v, r.s = r.tv.v, dtbuild.restorer()[1]
        D.until(r, {n: x for n, x in drv.items() if not isinstance(x, int)}, 'choose@k1')
        return r
    r = start({8: 1541, 9: 1581, 10: 'sd', 11: 2000}, 2, 80, (1, 40))
    try:
        got('four drives', r.v)
        for _ in 'ab':
            r.press('+')
            r.until('choose@k1')
        got('the third', r.v)
        r.press('\r')
        r.until('choose@k2')
        r.press('I')
        r.until('choose@k3', 'choose@k4')
        got('to a file', r.v)
    finally:
        r.close()
    r = start({8: 1541, 9: 1571}, 2, 80, (1, 40))
    try:
        got('no drive can take it', r.v)
    finally:
        r.close()
    r = start({8: 1571}, 1, 70, (1, 18), True)
    try:
        T.asked(r)
        r.until('retry')
        r.until('getkey')
        got('the wrong disk', r.v)
    finally:
        r.close()
    r = start({8: 1541, 9: 1581}, 0, 35, (1, 18))
    try:
        T.asked(r, 'D')
        r.until('dotrk')
        r.until('dotrk')
        got('it writes the disk', r.v)
        r.until('bye')
        r.until('scankey')
        got('all of it back', r.v)
    finally:
        r.close()


CASES = {'backup': backup, 'sides': sides, 'other': other, 'restore': restore}


def job(k):
    p = {}
    try:
        CASES[k](tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP')), lambda n, v: p.__setitem__(n, page(v)))
        return k, p, ''
    except Exception as e:
        return k, p, '%s: %s' % (type(e).__name__, e)


if __name__ == '__main__':
    names = [a for a in sys.argv[1:] if a != '--save'] or list(CASES)
    with ProcessPoolExecutor(4) as ex:
        res = list(ex.map(job, names))
    if '--save' in sys.argv:
        assert len(names) == len(CASES) and not any(e for _, _, e in res), res
        open(SAVED, 'w').write('\n'.join('\n'.join(['== %s: %s' % (k, n)] + p) for k, ps, _ in res for n, p in ps.items()) + '\n')
    want = {}
    for l in open(SAVED).read().split('\n'):
        if l.startswith('== '):
            at = want.setdefault(l[3:], [])
        elif l:
            at.append(l)
    bad = 0
    for k, ps, e in res:
        n = [x for x in want if x.startswith(k + ': ')]
        diff = [x for x in n if ps.get(x.split(': ', 1)[1]) != want[x]]
        ok = not e and not diff and len(n) == len(ps) > 0
        bad += not ok
        print('%-10s %d pages compared, %d differ %s' % (k, len(ps), len(diff), 'ok' if ok else 'WRONG ' + e), flush=True)
        for x in diff[:3]:
            a, b = want[x], ps.get(x.split(': ', 1)[1], [])
            print('  %s:' % x)
            for y in range(max(len(a), len(b))):
                p, q = (a + [''] * 99)[y], (b + [''] * 99)[y]
                if p != q:
                    print('    saved %s\n    now   %s' % (p, q))
    sys.exit(bad > 0)
