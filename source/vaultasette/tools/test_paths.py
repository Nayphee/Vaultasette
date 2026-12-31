#!/usr/bin/env python3
"""test_paths.py: what a user may do that no backup needs: wrong answers, the "$" listing, files and disks that are not
there, RUN/STOP, Quit, and a disk that is taken out in the middle of a restore and put back; in VICE

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, re, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import struct
import dtbuild, tape
import test_backup as TB, test_restore as TR
from test_model import disk
from test_restore import C1541, text


mon = TB.Back.monitor


def said(b, *want):
    """the program back at a message: these are on the screen; a key, and the menu is there again, all of it"""
    b.until('back2')
    b.until('getin')
    s = text(b.v)
    for w in want:
        assert w in s, '"%s" not said:\n%s' % (w, s)
    b.key(' ')
    b.until('menu@k')
    m = text(b.v)
    assert 'BACK UP A DISK' in m and 'QUIT' in m and b.v.registers()['SP'] > 0xf0, m
    return s


def files(d, n=40):
    """a disk with n files, two images among them: one of them two blocks short"""
    f, img = os.path.join(d, 'files.d64'), disk(fill=.03, seed=5)
    small = os.path.join(d, 'small')
    open(small, 'wb').write(b'x' * 100)
    a = [C1541, '-format', 'many files,01', 'd81', f[:-3] + 'd81', '-attach', f[:-3] + 'd81']
    for i in range(n):
        a += ['-write', small, 'file %02d' % i]
    for nm, data in (('good.d64', img), ('short.d64', img[:-512])):
        open(os.path.join(d, nm), 'wb').write(data)
        a += ['-write', os.path.join(d, nm), nm]
    subprocess.run(a, check=True, capture_output=True)
    return f[:-3] + 'd81'


def answers(d):
    """F1: numbers that are no drive's are asked again; one with no drive there is said; the next time that is the one offered"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=.012, seed=21))
    b = TB.Back(d, src, 1541, True)
    try:
        b.key('\x85')
        for w in ('7', '31', '300', '99999', '8X', '-8', '9'):
            b.line(w)
        out = said(b, 'NO ANSWER FROM THE DRIVE')
        b.key('\x85')
        b.until('input')
        assert 'DRIVE (9)?' in text(b.v), text(b.v)
        b.line('8', True)
        b.until('getin')
        assert '1541 DISK, 35 TRACKS' in text(b.v), text(b.v)
        return out
    finally:
        b.close()


def listing(d):
    """F3: "$" shows every file, a screen at a time; then a name that is not there, one that is no image, one that is"""
    b = TB.Back(d, files(d), 1581)
    try:
        b.key('\x86')
        b.line('')
        b.line('$')
        seen = ''
        for _ in range(9):
            hit = b.until('getin', 'askimg')
            seen += text(b.v)
            if hit == 'askimg':
                break
            b.v.feed(b' ')
            b.until('getin@x')
        else:
            raise AssertionError('the listing does not end:\n' + seen)
        for w in ['FILE %02d' % i for i in range(40)] + ['GOOD.D64', 'SHORT.D64', 'BLOCKS FREE']:
            assert w in seen, '%s not listed:\n%s' % (w, seen)
        b.line('NOT THERE')
        out = said(b, 'NO SUCH FILE')
        for nm, w in (('SHORT.D64', "NOT AN IMAGE'S LENGTH"), ('FILE 07', "NOT AN IMAGE'S LENGTH")):
            b.key('\x86')
            b.line('')
            b.line(nm)
            out += said(b, w)
        b.key('\x86')
        b.line('')
        b.line('GOOD.D64')
        b.until('getin')
        assert 'SELF-RESTORING' in text(b.v), text(b.v)
        return out
    finally:
        b.close()


def nodisk(d):
    """F1 and F3 with no disk in the drive: what the drive said; then with one"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=.012, seed=21))
    b = TB.Back(d, src, 1541, True)
    try:
        mon(b, 'detach 8')
        b.key('\x85')
        b.line('')
        out = said(b, 'READ ERROR,18,')
        mon(b, 'attach "%s" 8' % src)
        b.key('\x85')
        b.line('')
        b.until('getin')
        assert '1541 DISK, 35 TRACKS' in text(b.v), text(b.v)
        return out
    finally:
        b.close()


def stop(d):
    """RUN/STOP on the tape's page, before SPACE and after it: the menu, twice, and nothing on tape; then a whole backup"""
    src, img = os.path.join(d, 'src.d64'), disk(bam=True, fill=.012, seed=21)
    open(src, 'wb').write(img)
    b = TB.Back(d, src, 1541)
    b.simpack = True

    def ask():
        b.key('\x85')
        b.line('')
        for k in 'YN4Y':
            b.key(k)
        b.line('0')
        b.line('')
    try:
        for after in (0, 1):
            ask()
            b.until('waitrec@l')
            if after:
                b.v.feed(b' ')
                b.until('waitrec@w')
            b.v.feed(b'\3')
            b.until('back2')
            b.key(' ')
            b.until('menu@k')
        ask()
        b.space()
        end = b.until('back2', 'gomenu')
        out = text(b.v)
        assert end == 'back2' and 'DONE' in out, out
    finally:
        b.close()
    got, dh, bl = tape.untape(tape.tap_read(b.tap), tape.unpack)
    gone = TB.free(img)
    diff = [i for i in range(683) if i not in gone and got[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    assert not diff and len(gone) < 683, '%d differ' % len(diff)
    return out


def quits(d):
    """Q: the C64 starts afresh"""
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=0))
    b = TB.Back(d, src, 1541)
    try:
        b.key('Q')
        b.until(0xfce2)
        b.until(0xe5cd)
        s = text(b.v)
        assert 'COMMODORE 64 BASIC V2' in s and 'READY.' in s, s
        return s
    finally:
        b.close()


def taken(d, true):
    """F5: the disk taken out when some of it is written: what the drive said; put back, RETURN: all of it is right"""
    img, un = disk(0, 35, .5, 5, only=(1, 2, 3, 18)), TR.but(0, 35, 1, 2, 3, 18)
    ps, _ = tape.tape(img, 'turbo', None, tape.pack6502, unused=un)
    tape.tap_write(d + '/t.tap', ps, False)
    tg = os.path.join(d, 'target.d64')
    open(tg, 'wb').write(TR.blank(0, 35))
    b = TB.Back(d, tg, 1541, true, play=d + '/t.tap')
    go = object.__new__(TR.Run)
    go.v, go.s = b.v, dtbuild.restorer()[1]
    try:
        b.key('\x87')
        b.until('dorest')
        go.play(b.deck)
        TR.asked(go)
        for _ in range(30 if not true else 2):
            assert go.until('putsec' if not true else 'fcmd', 'bye', timeout=90) not in ('bye',)
        mon(b, 'detach 8')
        assert go.until('getkey', 'bye', 'bye2', timeout=90) == 'getkey', 'no disk, and nothing said:\n' + text(b.v)
        s = text(b.v)                           # (not 'diskerr': the machine ran on while the monitor was at work)
        assert re.search(r'THE DRIVE SAYS:\s+[0-9N][0-9O][ ,][A-Z]', s) and 'PRESS RETURN TO TRY AGAIN' in s, s
        mon(b, 'attach "%s" 8' % tg)
        time.sleep(1.5)
        go.press('\r')
        n = 0
        while True:
            end = go.until('bye', 'bye2', 'diskerr', timeout=90)
            if end != 'diskerr' or n == 3:
                break
            n += 1                              # (the drive tells of the change of disk once)
            go.until('getkey')
            s += '\nagain: ' + text(b.v).split('SAYS:')[-1]
            go.press('\r')
        out = s + text(b.v)
        assert end == 'bye', 'ended at %s\n%s' % (end, s + text(b.v))
    finally:
        b.close()
    now = open(tg, 'rb').read()
    diff = [i for i in range(683) if i not in un and now[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    assert not diff, '%d blocks differ: %s' % (len(diff), diff[:9])
    return out + '\n%d blocks compared, %d more RETURNs' % (683 - len(un), n)


def full(d):
    """F5 to an image file on a disk with too little room: said, never "Done"; then the menu"""
    img = disk(0, 35, .5, 5, only=(1, 18))
    ps, _ = tape.tape(img, 'turbo', None, tape.pack6502)
    tape.tap_write(d + '/t.tap', ps, False)
    tg = os.path.join(d, 'target.d81')
    big = os.path.join(d, 'big')
    open(big, 'wb').write(b'y' * 254 * 2900)
    subprocess.run([C1541, '-format', 'work,01', 'd81', tg, '-attach', tg, '-write', big, 'big'], check=True, capture_output=True)
    b = TB.Back(d, tg, 1581, play=d + '/t.tap')
    go = object.__new__(TR.Run)
    go.v, go.s = b.v, dtbuild.restorer()[1]
    try:
        b.key('\x87')
        b.until('dorest')
        b.kept = b.whole()
        go.play(b.deck)
        TR.asked(go, 'I')
        end = go.until('bye', 'bye2', 'diskerr', 'askagain', 'retry', timeout=100)
        go.until('getkey')
        out = text(b.v)
        assert end != 'bye' and 'DONE' not in out, 'ended at %s\n%s' % (end, out)
        return 'ended at %s\n%s' % (end, out)
    finally:
        b.close()


def gone(d, image):
    """the drive gone while a disk is read: said, and on from there when it is back; an image file: said, and the menu"""
    img = disk(0, 35, 1, 5, only=(1, 2, 3, 35), bam=True)
    src = os.path.join(d, 'src.d81' if image else 'src.d64')
    if image:
        open(d + '/img', 'wb').write(img)
        subprocess.run([C1541, '-format', 'work,01', 'd81', src, '-attach', src, '-write', d + '/img', 'disk.d64'], check=True, capture_output=True)
    else:
        open(src, 'wb').write(img)
    b = TB.Back(d, src, 1581 if image else 1541)
    b.simpack = True
    try:
        b.key('\x86' if image else '\x85')
        b.line('')
        b.line('DISK.D64') if image else b.key('Y')
        b.key('N')
        b.key('4')
        b.key('Y')
        b.line('0')
        b.line('')
        b.space()
        for _ in range(30):
            b.until('keep')
        mon(b, 'detach 8')
        b.until('getin')                        # (at a message by now: the machine ran on)
        s = text(b.v)
        if image:
            assert 'NO ANSWER FROM THE DRIVE' in s and 'PRESS A KEY FOR THE MENU' in s, s
            b.key(' ')
            b.until('menu@k')
            assert 'MAIN MENU' in text(b.v), text(b.v)
            return s
        assert 'THE DRIVE IS OFF, OR HAS NO DISK' in s and 'RETURN: GO ON' in s, s
        b.v.feed(b'\r')                         # (still none: asked again)
        b.until('rdsec@gone')
        b.until('getin')
        assert 'THE DRIVE IS OFF' in text(b.v), text(b.v)
        mon(b, 'attach "%s" 8' % src)
        time.sleep(1)
        b.v.feed(b'\r')
        assert b.until('back2', 'gomenu', 'rdsec@gone') == 'back2', text(b.v)
        out = text(b.v)
        assert 'DONE' in out and 'UNREADABLE' not in out, out
    finally:
        b.close()
    got = tape.untape(tape.tap_read(b.tap), tape.unpack)[0]
    left = TB.free(img)
    diff = [i for i in range(683) if i not in left and got[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    assert not diff, '%d blocks differ: %s' % (len(diff), diff[:9])
    return s + out + '\n%d blocks compared' % (683 - len(left))


def used(tracks=35):
    """a disk with old data on it, but for a block 2, 0 that looks as a format leaves it"""
    x = bytearray(b'\x5a' * len(TR.blank(0, tracks)))
    x[21 * 256:22 * 256] = b'\x4b' + b'\1' * 255
    return bytes(x)


def format_(d, how):
    """F5, "format": 'id': a disk whose id is two zeros: the command must not end there (the whole disk is formatted, not only
    its directory cleared). 'refused': a 40-track backup and a 35-track disk: formatted, and too small; then one of 40 tracks
    with old data: nothing of that may stay"""
    n = 40 if how == 'refused' else 35
    img = bytearray(disk(0, n, .03, 5, blank=(0x4b, 1)))
    if how == 'id':
        img[357 * 256:358 * 256] = bytes(256)
    img = bytes(img)
    ps, _ = tape.tape(img, 'turbo', None, tape.pack6502)
    tape.tap_write(d + '/t.tap', ps, False)
    tg = os.path.join(d, 'target.d64')
    open(tg, 'wb').write(TR.blank(0, 35) if how == 'refused' else used())
    b = TB.Back(d, tg, 1541, how == 'id', play=d + '/t.tap')
    go = object.__new__(TR.Run)
    go.v, go.s = b.v, dtbuild.restorer()[1]
    try:
        b.key('\x87')
        b.until('dorest')
        go.play(b.deck)
        TR.asked(go, 'D', 'Y')
        if how == 'refused':
            assert go.until('askagain', 'bye', timeout=60) == 'askagain', 'taken:\n' + text(b.v)
            go.until('getkey')
            tg = os.path.join(d, 'second.d64')
            open(tg, 'wb').write(used(40))
            mon(b, 'attach "%s" 8' % tg)
            time.sleep(1)
            go.press('S')
            TR.asked(go)
        end = go.until('bye', 'bye2', 'diskerr', 'askagain', 'retry', timeout=100)
        out = text(b.v)
        assert end == 'bye', 'ended at %s\n%s' % (end, out)
    finally:
        b.close()
    now = open(tg, 'rb').read()
    diff = [i for i in range(len(img) // 256) if now[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    assert not diff, '%d blocks differ: %s' % (len(diff), diff[:9])
    return out + '\n%d blocks compared' % (len(img) // 256)


def restorekey(d):
    """the RESTORE key (an interrupt of the same kind, from the second CIA): on the menu, on F5's first page, and on the menu
    again: nothing happens"""
    open(d + '/s.d64', 'wb').write(TR.blank(0, 35))
    tape.tap_write(d + '/t.tap', [384] * 3000, False)
    b = TB.Back(d, d + '/s.d64', 1541, play=d + '/t.tap')
    go = object.__new__(TR.Run)
    go.v, go.s = b.v, dtbuild.restorer()[1]
    n = 0

    def nmi(on, at, handler):
        nonlocal n
        on.until(at)
        b.v.write(0xdd04, bytes([200, 0]))
        b.v.write(0xdd0d, b'\x81')
        b.v.write(0xdd0e, b'\x19')
        assert on.until(handler, timeout=5) == handler
        for _ in range(3):
            on.until(at, timeout=5)
        b.v.write(0xdd0d, b'\x7f')
        b.v.cmd(1, struct.pack('<BHHBH', 1, 0xdd0d, 0xdd0d, 0, 0))      # (read as the CPU would: it lets go of the line)
        n += 1
    try:
        nmi(b, 'getin', 'nonmi')
        b.key('\x87')
        b.until('dorest')
        b.kept = b.whole()
        nmi(go, 'askset@l', 'nmi')
        wrong = TB.back_to_menu(b, go, '\3')
        assert not wrong, wrong
        for a in (0x318, 0xfffa):
            v = b.v.read(a, 2, b.v.banks()['ram'])
            assert v[0] | v[1] << 8 == b.s['nonmi'], 'the vector at $%04x' % a
        return '%d times' % n
    finally:
        b.close()


def giveup(d):
    """the drive off in the middle of a disk, and RUN/STOP there: the menu, with the motor off"""
    img = disk(0, 35, 1, 5, only=(1, 2, 3, 35), bam=True)
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(img)
    b = TB.Back(d, src, 1541)
    b.simpack = True
    try:
        b.key('\x85')
        b.line('')
        b.key('Y')
        b.key('N')
        b.key('4')
        b.key('Y')
        b.line('0')
        b.line('')
        b.space()
        for _ in range(30):
            b.until('keep')
        mon(b, 'detach 8')
        b.until('getin')
        assert 'THE DRIVE IS OFF' in text(b.v), text(b.v)
        b.v.feed(b'\3')
        b.until('gomenu')
        b.key(' ')
        b.until('menu@k')
        b.until('getin')
        s = text(b.v)
        assert 'MAIN MENU' in s, s
        b.still('menu')
        return s
    finally:
        b.close()


CASES = {'answers': answers, 'the $ listing': listing, 'no disk': nodisk, 'RUN/STOP': stop, 'Quit': quits,
         'disk taken out': lambda d: taken(d, False), 'disk taken out, fast': lambda d: taken(d, True), 'no room for a file': full,
         'drive off, reading': lambda d: gone(d, False), 'drive off, an image': lambda d: gone(d, True), 'drive off, given up': giveup,
         'an id of zeros': lambda d: format_(d, 'id'), 'formatted, then refused': lambda d: format_(d, 'refused'), 'RESTORE': restorekey}


def job(k):
    t = time.time()
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    try:
        return k, True, CASES[k](d), time.time() - t
    except Exception as e:
        return k, False, '%s: %s' % (type(e).__name__, e), time.time() - t


if __name__ == '__main__':
    show = '--show' in sys.argv
    names, bad = [a for a in sys.argv[1:] if a != '--show'] or list(CASES), 0
    with ProcessPoolExecutor(8) as p:
        for k, ok, out, t in p.map(job, names):
            print('%-24s %s, %.0f s' % (k, 'ok' if ok else 'WRONG', t), flush=True)
            if show or not ok:
                print(out, flush=True)
            bad += not ok
    sys.exit(bad)
