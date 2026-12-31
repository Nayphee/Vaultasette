#!/usr/bin/env python3
"""test_drives.py: the restorer's list of drives, in VICE: several drives at once with their own ROMs, each kind of
backup against each, one that is switched on later, none that will do, an image file on an SD2IEC (VICE has none:
its host folder, with an SD2IEC's answer to "x?" put in)

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, socket, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
import test_backup as TB, test_restore as TR
from test_model import disk
from vicerun import TestVice, free_port

NO, DISK, FILE, BOTH = 0, 1, 2, 3
TRACKS = {0: 35, 1: 70, 2: 80, 3: 20}
SMALL = {0: (1, 18), 1: (1, 18, 53), 2: (1, 40), 3: (1,)}
EXT = {1541: '.d64', 1542: '.d64', 1570: '.d64', 1571: '.d71', 1581: '.d81', 2000: '.d2m'}
KIND = {1541: 0, 1542: 0, 1570: 0, 1571: 1, 1581: 2}
SAYS = {'sd': b'09,SD2IEC V1.0.0 ATMEGA1284P LARSP,08,00', 'uiec': b'09,UIEC V0.10.3,08,00',
        'hd': b'CMD HD', 'rl': b'CMD RL', 'rd': b'CMD RD'}     # (the last three: at $fea0 in their memory)

# the drives: number: (its kind, true: with its own ROM and processor); what a backup of each kind may do with it
FOUR = {8: 1541, 9: 1571, 10: 1581, 11: 2000}
CASES = {
    'four, a 1541 backup': (0, FOUR, [(8, '1541', DISK), (9, '1571', BOTH), (10, '1581', FILE), (11, 'CMD FD', BOTH)], {}),
    'four, a 1571 backup': (1, FOUR, [(8, '1541', NO), (9, '1571', DISK), (10, '1581', FILE), (11, 'CMD FD', BOTH)], {}),
    'four, a 1581 backup': (2, FOUR, [(8, '1541', NO), (9, '1571', NO), (10, '1581', DISK), (11, 'CMD FD', BOTH)], {}),
    'four, a native one': (3, FOUR, [(8, '1541', NO), (9, '1571', NO), (10, '1581', NO), (11, 'CMD FD', BOTH)], {}),
    'four, a small native one': (3, FOUR, [(8, '1541', NO), (9, '1571', NO), (10, '1581', FILE), (11, 'CMD FD', BOTH)], {'tracks': 12}),
    'old ones, NTSC': (0, {8: 1542, 10: 1570}, [(8, '1541', DISK), (10, '1570', DISK)], {'ntsc': 1}),
    'only number 11': (0, {11: 1541}, [(11, '1541', DISK)], {'write': (11, 'D')}),
    'a 1581 as number 9': (2, {8: 1541, 9: 1581}, [(8, '1541', NO), (9, '1581', DISK)], {'write': (9, 'D')}),
    'a D64 to a 1581': (0, {8: 1581}, [(8, '1581', FILE)], {'write': (8, 'I')}),
    'a D64 to a 1571': (0, {8: 1571}, [(8, '1571', BOTH)], {'write': (8, 'I'), 'limit': 400}),
    'none, a 1571 backup': (1, {8: 1541}, [(8, '1541', NO)], {'none': 'IT NEEDS A 1571, 1581, CMD OR SD2IEC.'}),
    'none, a 1581 backup': (2, {8: 1571}, [(8, '1571', NO)], {'none': 'IT NEEDS A 1581, A CMD OR AN SD2IEC.', 'on': (9, 1581)}),
    'none, a native one': (3, {8: 1581}, [(8, '1581', NO)], {'none': 'IT NEEDS A CMD DRIVE OR AN SD2IEC.'}),
    'no drive at all': (0, {}, [], {'none': 'ANY 1541, 1571, 1581, CMD OR SD2IEC.', 'on': (8, 1541)}),
    'SD2IEC, a 1541 backup': (0, {8: 1541, 10: 'sd'}, [(8, '1541', DISK), (10, 'SD2IEC', FILE)], {'write': (10, 'I')}),
    'SD2IEC, a 1581 backup': (2, {8: 1541, 10: 'sd'}, [(8, '1541', NO), (10, 'SD2IEC', FILE)], {'write': (10, 'I'), 'limit': 500}),
    'SD2IEC, a native one': (3, {10: 'uiec'}, [(10, 'SD2IEC', FILE)], {'write': (10, 'I'), 'tracks': 1}),
    'CMD names': (3, {8: 'hd', 9: 'rl', 10: 'rd', 11: 2000}, [(8, 'CMD HD', BOTH), (9, 'RAMLINK', BOTH), (10, 'RAMDRIVE', BOTH), (11, 'CMD FD', BOTH)], {}),
    'the wrong disk, then S': (1, {8: 1571, 9: 1571}, [(8, '1571', DISK), (9, '1571', DISK)], {'wrong': 8, 'write': (9, 'D')}),
}


def drive(d, n, k, kind, tracks, other=False):
    """VICE's options for drive n, and its disk"""
    if not isinstance(k, int):
        os.mkdir(d + '/card%d' % n)
        return ['-drive%dtype' % n, '0', '-devicebackend%d' % n, '1', '-fs%d' % n, d + '/card%d' % n, '-busdevice%d' % n, '+trapdevice%d' % n], None
    ext = '.d64' if other else EXT[k]
    f = d + '/disk%d%s' % (n, ext)
    if k == 2000:
        TR.fd2000(f)
    elif kind == KIND[k] and not other:
        open(f, 'wb').write(TR.blank(kind, tracks))
    else:
        subprocess.run([TR.C1541, '-format', 'work,01', ext[1:], f], check=True, capture_output=True)
    return ['-drive%dtype' % n, str(k), '-%d' % n, f] + (['+drive%dtruedrive' % n, '-trapdevice%d' % n] if k == 2000 else ['-drive%dtruedrive' % n]), f


def until(r, fake, *labels):
    """as r.until; meanwhile the drives VICE has not got say what they would"""
    asks = {}
    while True:
        hit = r.until('named', *labels) if fake else r.until(*labels)
        if hit != 'named':
            return hit
        n = r.v.read(r.s['dev'], 1)[0]
        asks[n] = asks.get(n, 0) + 1
        if n in fake and asks[n] == (2 if fake[n] in ('hd', 'rl', 'rd') else 1):
            r.v.write(0x340, SAYS[fake[n]][:38] + b'\0')


def run(k):
    kind, drv, want, o = CASES[k]
    t, bad, out = time.time(), [], []
    say = lambda ok, s: None if ok else bad.append(s)
    tracks = o.get('tracks', TRACKS[kind])
    img = disk(kind, tracks, .5, 5, only=SMALL[kind]) if kind < 3 else disk(3, tracks, .1, 6, only=(1,))
    un = TR.but(kind, tracks, *SMALL[kind]) if 'write' in o and o['write'][1] == 'D' or 'write' not in o else ()
    d = tempfile.mkdtemp(prefix='dr-', dir=os.environ.get('DT_TMP'))
    ps, _ = tape.tape(img, 'turbo', dtbuild.boot('turbo'), tape.pack6502, leader=0x800, unused=un)
    tape.tap_write(d + '/t.tap', ps, 'ntsc' in o)
    ex, files = [], {}
    later = dict([o['on']] if 'on' in o else [])        # (off at first)
    for n in (8, 9, 10, 11):
        if n in drv or n in later:
            e, files[n] = drive(d, n, drv.get(n, later.get(n)), kind, tracks, o.get('wrong') == n)
            ex += e
        else:
            ex += ['-drive%dtype' % n, '0']
    fake = {n: x for n, x in drv.items() if not isinstance(x, int)}
    r = object.__new__(TR.Run)
    port = free_port()                          # (the text monitor: to put a disk in later)
    ex += ['-remotemonitor', '-remotemonitoraddress', 'ip4://127.0.0.1:%d' % port] if later else []
    r.tv = TestVice(d + '/t.tap', ntsc='ntsc' in o, extra=ex)
    r.v, r.s = r.tv.v, dtbuild.restorer()[1]
    if later:
        r.v.resume()
        rs = socket.create_connection(('127.0.0.1', port), timeout=30)
    end, wrote = '', ''
    try:
        for n in later:
            r.v.resource('Drive%dType' % n, 0)
        until(r, fake, 'choose@k1')
        got, look = TR.drives(r)[0], TR.text(r.v)
        out.append(look)
        say(got == want, 'listed %s' % got)
        if 'none' in o:
            say(o['none'] in look and 'NO DRIVE HERE CAN TAKE THIS DISK.' in look and 'S: LOOK AGAIN' in look, 'not said')
            for c in '\r+':                     # (nothing to choose)
                r.press(c)
                r.until('choose@k1')
            say(TR.drives(r)[1] == 255, 'one of them was chosen')
        if 'on' in o:                           # (that one switched on, then S)
            n, typ = o['on']
            r.v.resource('Drive%dType' % n, typ)
            r.v.resume()                        # (it starts up)
            time.sleep(1.5)
            r.press('S')
            until(r, fake, 'choose@k1')
            again = TR.drives(r)[0]
            out.append(TR.text(r.v))
            say(again == sorted(want + [(n, str(typ), DISK)]), 'then listed %s' % again)
            o = dict(o, write=(n, 'D'))
        if 'wrong' in o:                        # (a disk of another kind in it: said; S: the list again)
            TR.asked(r, 'D', 'N', o['wrong'])
            say(r.until('askagain', 'bye', 'taperr') == 'askagain', 'the wrong disk was taken')
            r.until('getkey')
            out.append(TR.text(r.v))
            say('WRONG KIND OF DISK, OR TOO SMALL' in out[-1], 'not said')
            r.press('S')
        if 'write' in o:
            n, how = o['write']
            TR.asked(r, how, 'N', n)
            if later:                           # (nothing in it yet: said; the disk put in, RETURN)
                say(r.until('retry', 'bye', 'taperr') == 'retry', 'no disk, and nothing said')
                r.until('getkey')
                out.append(TR.text(r.v))
                r.v.resume()
                rs.sendall(b'attach "%s" %d\n' % (files[n].encode(), n))
                time.sleep(0.5)
                rs.sendall(b'x\n')
                time.sleep(1.5)
                r.press('\r')
            end = r.until('bye', 'bye2', 'diskerr', 'askagain', 'retry', 'taperr', timeout=o.get('limit', 240))
            out.append(TR.text(r.v))
            say(end == 'bye', 'ended at ' + end)
    finally:
        r.close()
    if 'write' in o and end == 'bye':
        if how == 'I':
            nm = 'disk' + ('.d64', '.d71', '.d81', '.dnp')[kind]
            if n in fake:
                fs = os.listdir(d + '/card%d' % n)
                f = next((d + '/card%d/' % n + x for x in fs if x.lower() == nm), None)
                say(f, 'the card holds %s' % fs)
            else:
                f = d + '/got'
                subprocess.run([TR.C1541, '-attach', files[n], '-read', nm, f], capture_output=True)
            now = open(f, 'rb').read() if f and os.path.exists(f) else b''
            say(len(now) == len(img), '%d bytes' % len(now))
        else:
            now = open(files[n], 'rb').read()
        diff = [i for i in range(len(img) // 256) if i not in un and now[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
        say(not diff, '%d differ' % len(diff))
        wrote = '; %d blocks written to %d, %d differ' % (len(img) // 256 - len(un), n, len(diff))
    return '%-26s %d drives%s; %.0f s%s' % (k, len(want), wrote, time.time() - t, ''.join('; ' + b for b in bad)), not bad, out


def inside(k):
    """F5 in the backup program, with several drives (and JiffyDOS in the C64): the same list; RUN/STOP there: the menu, with all
    as it was; F5 again, RUN/STOP after a drive is chosen: the same; F5 again: written"""
    t, bad, out = time.time(), [], []
    d = tempfile.mkdtemp(prefix='dr-', dir=os.environ.get('DT_TMP'))
    img, un = disk(0, 35, .5, 5, only=(1, 18)), TR.but(0, 35, 1, 18)
    ps, _ = tape.tape(img, 'turbo', None, tape.pack6502, unused=un)
    tape.tap_write(d + '/t.tap', ps, False)
    ex, files = [], {}
    for n, typ in ((9, 1571), (10, 1581), (11, 1541)):
        e, files[n] = drive(d, n, typ, 0, 35)
        ex += e
    first = drive(d, 8, 1541, 0, 35)[1]
    b = TB.Back(d, first, 1541, True, play=d + '/t.tap', extra=ex + (['-kernal', TB.KERNAL] if 'JiffyDOS' in k else []))
    want = [(8, '1541', DISK), (9, '1571', BOTH), (10, '1581', FILE), (11, '1541', DISK)]
    go = object.__new__(TR.Run)
    go.v, go.s = b.v, dtbuild.restorer()[1]
    try:
        for turn in range(3):
            b.key('\x87')
            b.until('dorest')
            b.kept = b.whole()
            if turn:                            # (the tape back to its start, on the page for it: JiffyDOS runs no motor in the menu)
                go.until('askset@l')
                b.deck(3)
                time.sleep(1)
                b.deck(0)
            go.play(b.deck)
            go.until('choose@k1')
            out.append(TR.text(b.v))
            got = TR.drives(go)[0]
            if got != want:
                bad.append('listed %s' % got)
            if turn == 2:
                TR.asked(go, 'D', 'N', 11)
                end = go.until('bye', 'bye2', 'diskerr', 'askagain', 'retry', 'taperr', timeout=100)
                if end != 'bye':
                    bad.append('ended at ' + end)
                break
            if turn:
                go.press('\r')
                go.until('choose@k3')
            wrong = TB.back_to_menu(b, go, '\3')
            if wrong:
                bad.append('RUN/STOP: ' + wrong)
            b.deck(0)
    finally:
        b.close()
    now = open(files[11], 'rb').read()
    diff = [i for i in range(683) if i not in un and now[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    if diff:
        bad.append('differ: %d' % len(diff))
    return '%-26s 4 drives, RUN/STOP twice; %d blocks written to 11, %d differ; %.0f s%s' % (k, 683 - len(un), len(diff), time.time() - t, ''.join('; ' + x for x in bad)), not bad, out


INSIDE = ['F5 in the program'] + ['F5 in the program, JiffyDOS'] * bool(TB.KERNAL)


def job(k):
    try:
        return inside(k) if k in INSIDE else run(k)
    except Exception as e:
        import traceback
        return '%s: %s: %s' % (k, type(e).__name__, e), False, [traceback.format_exc()[-900:]]


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--show', action='store_true')
    ap.add_argument('--long', action='store_true', help='the slow ones as well')
    ap.add_argument('names', nargs='*', help='; '.join([*CASES, *INSIDE]))
    a = ap.parse_args()
    names, bad = [k for k in [*CASES, *INSIDE] if (k in a.names if a.names else a.long or 'limit' not in CASES.get(k, [{}])[-1])], 0
    for k in CASES:
        if k not in names and not a.names:
            print('%-26s NOT RUN: slow, --long' % k)
    with ProcessPoolExecutor(14) as p:
        for s, ok, out in p.map(job, names):
            print(s, 'ok' if ok else 'WRONG', flush=True)
            if a.show or not ok:
                print('\n---\n'.join(out))
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(names)) if bad or not names else 0)
