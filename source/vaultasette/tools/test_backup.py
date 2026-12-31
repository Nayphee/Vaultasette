#!/usr/bin/env python3
"""test_backup.py: the backup program in VICE: a disk (or an image file) to a recorded .tap, which the PC
model (tape.py) then reads back and compares with the disk

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, random, socket, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import dtbuild, tape
from test_model import disk, free
import test_restore as TR
from test_restore import C1541, text
from vicerun import TestVice, X64SC, free_port

KERNAL = os.environ.get('DT_KERNAL')        # another KERNAL to try, such as JiffyDOS's (not in this folder)
LIMIT = float(os.environ.get('DT_LIMIT', 75))


def empty(path, ntsc=False, blank=1):
    """a blank tape to record on: VICE wants 3 data bytes at least (a pause)"""
    open(path, 'wb').write(b'C64-TAPE-RAW' + bytes([1, 0, int(ntsc), 0]) + (4 * blank).to_bytes(4, 'little') + (bytes([0, 0, 0x10, 0]) if blank == 1 else bytes([0, 255, 255, 255]) * blank))    # (long: 17 s each)


DONE = {}


def packed(prg, s, p, top=8, depth=32):
    """the program's own packer, from its built file, in the simulator: (where its stream is, the stream, how far the output
    runs ahead); (None, None, 0) if it says that it does not pack"""
    k = p, top, depth
    if k not in DONE:
        DONE[k] = packing(prg, s, *k)
    return DONE[k]


def packing(prg, s, p, top, depth):
    import c64sim
    m = c64sim.Machine(reu=(1 << 20 if top > 8 else 1 << 19))
    m.load(0x801, prg[2:])
    m.reu_load(0, p)
    m.load(s['n'], len(p).to_bytes(2, 'little'))
    m.load(s['vadj'], b'\1')
    m.load(s['reutop'], bytes([top]))
    m.load(s['depth'], bytes([depth]))
    m.load(s['tick'], b'\x60')                  # (no keys, no picture)
    # what it is to leave alone: the reader and side.asm, vfy.asm's place, and where each chunk began (dtbuild.py, side.asm)
    keep = [(0xad00, 0xec0), (0xd000, 0xd00)]
    mark = bytes((i * 7 ^ i >> 5) & 255 for i in range(4096))
    for a, k in keep:
        m.load(a, mark[:k])
    m.reu_load(0xf000, mark)
    m.call(s['pack'])
    for a, k in keep:
        assert bytes(m.s.mem[a + i] for i in range(k)) == mark[:k], 'the packer wrote to the place at $%04x' % a
    assert m.reu_read(0xf000, 4096) == mark, "the packer wrote to the chunks' places in the REU"
    if m.s.p & 1:
        return None, None, 0
    g = lambda k, n=2: int.from_bytes(bytes(m.s.mem[s[k] + i] for i in range(n)), 'little')
    return g('outbeg', 3), m.reu_read(g('outbeg', 3), g('total')), g('exl') | g('exh', 1) << 8


def plan(ps, bl):
    """each block of a tape: number, address, flags and the next one's speed, length, how long a pilot's pulse is, how much pilot"""
    out = []
    for h, k, at in bl:
        near = min((4 * x + 8 for _, x in [*tape.SPEEDS.values(), tape.SHOW]), key=lambda x: abs(x - sum(ps[at - 100:at - 4]) / 96))
        n = at
        while n > 0 and abs(ps[n - 1] - near) < 40 and at - n < 60000:
            n -= 1
        out.append((h[1] | h[2] << 8, h[3] | h[4] << 8, h[6], k, near, (at - n) * near / 985248))
    return out


class Back:
    def __init__(self, d, src, typ, true=False, ntsc=False, machine='x64sc', reu=512, extra=(), play=None, blank=1):
        self.simpack = False
        prg, self.s = dtbuild.program()
        self.prg, self.tap = os.path.join(d, 'vaultasette.prg'), os.path.join(d, 'rec.tap')
        open(self.prg, 'wb').write(prg)
        self.tap = play or self.tap
        if not play:
            empty(self.tap, ntsc, blank)
        port = free_port()
        ex = ['-drive8type', str(typ), '-8', src] + (['-drive8truedrive'] if true else ['+drive8truedrive', '-trapdevice8'])
        ex += ['-reu', '-reusize', str(reu)] if reu else ['+reu']
        ex += ['-1', self.tap, '-remotemonitor', '-remotemonitoraddress', 'ip4://127.0.0.1:%d' % port, '-autostartprgmode', '1']
        if machine == 'x128':
            ex.append('-go64')
        self.tv = TestVice(self.prg, ntsc=ntsc, extra=ex + list(extra), machine=X64SC.replace('x64sc', machine))
        self.v = self.tv.v
        self.v.resume()                         # (the text monitor wants a running machine)
        self.rs = socket.create_connection(('127.0.0.1', port), timeout=30)     # (kept open: VICE stops when it closes)

    def deck(self, k):
        """a key on the deck: 0 stop, 1 play, 3 rewind, 4 record; the machine left running"""
        self.v.resume()
        self.rs.sendall(b'tapectrl %d\n' % k)
        time.sleep(0.5)
        self.rs.sendall(b'x\n')
        time.sleep(0.3)

    def monitor(self, cmd):
        """a command of VICE's text monitor, and the machine on"""
        self.v.resume()
        self.rs.sendall(cmd.encode() + b'\n')
        time.sleep(.3)
        self.rs.sendall(b'x\n')
        time.sleep(.3)

    def still(self, where):
        """the motor is off, and stays so while a key on the deck is down"""
        assert self.v.read(1, 1)[0] & 0x20 and self.v.read(0xc0, 1)[0], 'the motor runs at ' + where

    def regs(self, **kw):
        if not hasattr(self.v, 'regname'):
            self.v.registers()
        ids = {n: i for i, n in self.v.regname.items()}
        self.v.cmd(0x32, bytes([0, len(kw), 0]) + b''.join(bytes([3, ids[r], x & 255, x >> 8]) for r, x in kw.items()))

    def dma(self, cmd, at, n, c64=0x5000):
        """the program's own REU routine, called from where it stands"""
        self.v.write(self.s['xc'], bytes([c64 & 255, c64 >> 8, at & 255, at >> 8 & 255, at >> 16, n & 255, n >> 8]))
        self.regs(PC=self.s['reu'], A=cmd)
        Back.until(self, self.s['rgo@x'])

    def pack(self):
        """at pack: the program's own packer in the simulator, its stream put where the C64 has it"""
        g = lambda k, m=2: int.from_bytes(self.v.read(self.s[k], m), 'little')
        n, p = g('n'), b''
        while len(p) < n:
            k = min(16384, n - len(p))
            self.dma(0x91, len(p), k)
            p += bytes(self.v.read(0x5000, k))
        at, z, ahead = packed(open(self.prg, 'rb').read(), self.s, p, g('reutop', 1), g('depth', 1))
        if z is None:
            self.v.write(self.s['err'], b'\2')
            return self.regs(PC=self.s['rgo@x'], FL=0x23)
        for i in range(0, len(z), 1024):        # (one transfer can't go past 512 KB: the REU's address comes round there)
            self.v.write(0x5000, z[i:i + 1024])
            self.dma(0x90, at + i, len(z[i:i + 1024]))
        for k, v, m in (('outbeg', at, 3), ('total', len(z), 2), ('exl', ahead, 2)):
            self.v.write(self.s[k], v.to_bytes(m, 'little'))
        self.regs(PC=self.s['rgo@x'], FL=0x22)

    def until(self, *labels, timeout=None):
        n = {self.v.checkpoint(self.s[l] if isinstance(l, str) else l): l for l in labels}
        pk = self.v.checkpoint(self.s['pack']) if self.simpack and self.s['rgo@x'] not in labels else -1
        try:
            while True:
                hit = self.v.run(timeout=timeout or LIMIT)
                for k, l in n.items():
                    if k in hit:
                        return l
                if pk in hit:
                    self.pack()
        except socket.timeout:
            raise RuntimeError('stuck: PC $%04x\n%s' % (self.v.registers()['PC'], text(self.v))) from None
        finally:
            for k in [*n] + [pk] * (pk >= 0):
                self.v.delete(k)

    def key(self, c):
        self.until('getin')
        self.v.feed(c.encode('latin1'))
        self.until('getin@x')

    def line(self, t, there=False):
        """a line typed (there: the program already waits for it)"""
        there or self.until('input')
        self.v.feed(t.encode('latin1') + b'\r')
        self.until('input@e')

    def space(self):
        """the tape is set: SPACE, then RECORD and PLAY when asked; stopped as it goes on"""
        self.until('waitrec@l')
        self.v.feed(b' ')
        self.until('waitrec@w')
        n = self.v.checkpoint(self.s['waitrec@x'])      # (there before the key: the program goes on at once)
        self.deck(4)
        for _ in range(100):
            if self.v.registers()['PC'] == self.s['waitrec@x']:
                break
            self.v.resume()
            time.sleep(0.1)
        else:
            raise RuntimeError('RECORD not seen\n' + text(self.v))
        self.v.delete(n)

    def presses(self):
        """keys while it packs, in each pass: the picture and how far it is, then the picture off again"""
        byte = lambda a: self.v.read(self.s[a] if isinstance(a, str) else a, 1)[0]
        for last in (0, 1):
            n = self.v.checkpoint(self.s['tick'])
            self.v.condition(n, '@cpu:$%04x == $%02x' % (self.s['final'], last))
            self.v.run(timeout=100)
            self.v.delete(n)
            assert (self.v.registers()['PC'], byte('final')) == (self.s['tick'], last), text(self.v)
            for on in (1, 0, 1, 0):
                self.v.write(0xc0, b'\0')       # (as when the deck's keys were all up for a moment: the KERNAL puts the motor on)
                self.v.feed(b' ')
                for _ in range(3):              # (the first of these takes the key)
                    self.until('tick', timeout=30)
                self.still('tick, pass %d' % (last + 1))
                got = byte('shown'), byte(0xd011) >> 4 & 1
                assert got == (on, on), 'pass %d: shown, picture: %s, not %d' % (last + 1, got, on)
                if on:
                    scr = text(self.v).upper()
                    assert 'PASS %d' % (last + 1) in scr and 'BACKING UP' in scr, scr
        self.pressed = 8

    def whole(self):
        """the memory it is to come back with (from $0200, up to the page the mover runs in; and the restorer under the ROMs)"""
        ram = self.v.banks()['ram']
        return bytes(self.v.read(0x200, 0xcd00)) + bytes(self.v.read(0xcf00, 0x3000, ram))

    def close(self):
        self.tv.close()


def run(a):
    """what, the disk, o: self, speed, leave, image, side, name, true, ntsc, machine"""
    what, img, o = a
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    kind, tracks, size = tape.kind_of(len(img))
    src = os.path.join(d, 'src' + ('.d81' if 'image' in o else ('.d64', '.d71', '.d81', '.d2m')[kind]))
    if 'image' in o:
        f = os.path.join(d, 'img')
        open(f, 'wb').write(img)
        nm = 'disk.' + 'd64 d71 d81 dnp'.split()[kind]
        if 'short' in o:                            # (the file ends early, and the directory does not say so)
            open(f, 'wb').write(img[:-256 * o['short']])
        subprocess.run([C1541, '-format', 'work,01', 'd81', src, '-attach', src, '-write', f, nm], check=True, capture_output=True)
        if 'fname' in o:                            # (one that c1541 would not take)
            x, at = bytearray(open(src, 'rb').read()), 256 * (39 * 40 + 3)
            nm = o['fname']
            x[at + 5:at + 21] = nm.upper().encode().ljust(16, b'\xa0')
            open(src, 'wb').write(x)
        if 'short' in o:
            x, n = bytearray(open(src, 'rb').read()), -(-len(img) // 254)
            at = 256 * (39 * 40 + 3)
            assert x[at + 2] == 0x82 and int.from_bytes(x[at + 30:at + 32], 'little') == -(-(len(img) - 256 * o['short']) // 254)
            x[at + 30:at + 32] = n.to_bytes(2, 'little')
            open(src, 'wb').write(x)
    else:
        TR.fd2000(src, tracks, img) if kind == 3 else open(src, 'wb').write(img)
    t = time.time()
    other = None
    if 'menu' in o:
        other = os.path.join(d, 'other.tap')
        tape.tap_write(other, tape.tape(disk(fill=.05, seed=8), 'turbo', None, tape.pack6502)[0], 'ntsc' in o)
    b = Back(d, src, 1581 if 'image' in o else (1541, 1571, 1581, 2000)[kind], 'true' in o, 'ntsc' in o, o.get('machine', 'x64sc'), o.get('reu', 512), extra=kern(o), play=other)
    b.simpack = 'sim' in o and 'plain' not in o
    nm_ = nm if 'image' in o else ''
    out = []
    try:
        if 'menu' in o:                             # (first a whole check, and then one that is given up: RUN/STOP)
            b.key('\x88')
            b.until('dorest')
            b.kept = b.whole()
            go = object.__new__(TR.Run)
            go.v, go.s = b.v, dtbuild.restorer()[1]
            go.play(b.deck)
            end = go.until('bye', 'bye2', 'taperr')
            wrong = back_to_menu(b, go) if end == 'bye' else 'the first check: ' + end
            assert not wrong, wrong
            b.deck(0)
            b.tap = os.path.join(d, 'rec.tap')
            empty(b.tap, 'ntsc' in o)
            b.monitor('attach "%s" 1' % b.tap)
            b.key('\x88')
            b.until('dorest')
            b.kept = b.whole()
            go = object.__new__(TR.Run)
            go.v, go.s = b.v, dtbuild.restorer()[1]
            go.until('askset@l')
            wrong = back_to_menu(b, go, '\3')
            assert not wrong, wrong
        for turn in range(1 + o.get('twice', 0)):
            if turn:                                # (a second one, with all that the first has left behind)
                assert end == 'back2', text(b.v)
                b.deck(0)
                b.key(' ')
                b.tap = os.path.join(d, 'rec2.tap')
                empty(b.tap, 'ntsc' in o)
                b.monitor('attach "%s" 1' % b.tap)
            b.key('\x86' if 'image' in o else '\x85')
            b.line('')
            if 'split' in o:                            # (as if the REU had room for one bank of pulses: a chunk in pieces)
                at = b.s['eblk'] + 1
                assert bytes(b.v.read(at - 1, 2)) == b'\xa2\5'
                b.v.write(at, b'\1')
            if 'image' in o:
                b.line(nm.upper())
            else:
                b.key('Y' if 'leave' in o else 'N')
            b.key('Y' if 'self' in o else 'N')
            b.key(str(o.get('speed', 2)))
            b.key({0: 'Y', 1: 'N', 2: '\r'}[o.get('plain', 0)])         # (2: RETURN, which is no on a machine as slow as these)
            b.line(str(o.get('side', 0)))
            b.line(o.get('name', ''))
            b.space()
            b.until('order')
            b.still('order')
            n = b.v.read(b.s['depth'], 1)[0], b.v.read(b.s['reutop'], 1)[0]
            n9 = n[1]
            assert n == (32, 9 if o.get('reu', 512) > 512 else 8), 'places a match, the REU\'s end: %s' % (n,)
            if 'keys' in o:
                b.presses()
            end = b.until(*['back2', 'gomenu'] + ['pack'] * ('plain' in o))     # (one that is not to be packed: never there)
        out.append(text(b.v))
    finally:
        b.close()
    ps = tape.tap_read(b.tap)
    try:
        got, dh, bl = tape.untape(ps, tape.unpack)
    except (ValueError, AssertionError) as e:
        got, dh, bl = b'', None, []
        out.append('the tape: %r (%d pulses)' % (e, len(ps)))
    # the kind of tape asked for: the restorer's blocks (and the KERNAL's file) on a self-extracting one only
    kinds = any(h[6] & tape.REST for h, _, _ in bl), sum(1 for x in ps[:40000] if abs(x - 384) <= 8) > 27000
    if kinds != (('self' in o),) * 2:
        end = 'the wrong kind of tape'
        out.append('restorer, KERNAL file: %s' % (kinds,))
    # its pilots against their nominal length
    off = 0
    for h, _, at in bl:
        q = ps[at - 100:at - 4]
        near = min((4 * x + 8 for _, x in [*tape.SPEEDS.values(), tape.SHOW]), key=lambda x: abs(x - sum(q) / 96))
        off = max(off, abs(sum(q) / 96 - near))
    if off > 3:
        end = 'pulses off by %.1f cycles' % off
        out.append(end)
    gone = free(img[:size]) if 'leave' in o else set()
    if 'bad' in o:                              # (those are to come as zeros, and to be counted)
        b_ = [i for i in range(size // 256) if img[size + i] != 1]
        img = bytearray(img[:size])
        for i in b_:
            img[256 * i:256 * i + 256] = bytes(256)
        img = bytes(img)
        if len(b_) != o['bad'] or '%d UNREADABLE' % len(b_) not in out[0]:
            end = 'unreadable sectors not counted'
    if 'part' in o:                             # (bytes of the longest stream)
        n = [0]
        for h, k, _ in bl:
            n = n + [0] if h[3] | h[4] << 8 == 0x29e0 else n[:-1] + [n[-1] + k]
        if not o['part'][0] <= max(n[1:], default=0) <= o['part'][1]:
            end = 'streams of %s bytes' % n[1:]
            out.append(end)
    if 'short' in o:
        img = img[:-256 * o['short']] + bytes(256 * o['short'])
        if '%d UNREADABLE' % o['short'] not in out[0]:
            end = 'missing sectors not counted'
    if bl and dh and not {'split', 'machine'} & set(o):     # (block for block as the model makes it, but for its number on tape)
        prg, s = dtbuild.program()
        pk = lambda p: (None, 0) if 'plain' in o else packed(prg, s, p, n9, 32)[1:]
        sp = [*tape.SPEEDS][o.get('speed', 2) - 1]
        mp, _ = tape.tape(got, sp, dtbuild.boot(sp) if 'self' in o else None, pk, unused=gone)
        A, B = plan(ps, bl), plan(mp, tape.untape(mp, tape.unpack)[2])
        off_ = [(x, y) for x, y in zip(A, B) if x[:5] != y[:5] or not -.02 < x[5] - y[5] < .3]
        # (the first chunk of all may go out in two runs: with 2 seconds of pilot at the first block that would begin past
        # $58000, or $77000 if it is not packed: writer.asm eblk; nowhere else)
        one = next((i for i, x in enumerate(A) if x[2] & tape.CHUNK), 0) + 1
        far = [(x, y) for x, y, (_, _, at) in zip(A[:one], B, bl) if at - round(x[5] * 985248 / x[4]) >= (0x67000 if 'plain' in o else 0x48000) - 300]
        if far and off_ == far[:1] and off_[0][0][:5] == off_[0][1][:5] and 1.9 < off_[0][0][5] < 2.1:
            off_ = []
        if len(A) != len(B) or off_:
            end = 'not the tape of the model'
            out.append('%s: %d blocks for %d; %s' % (end, len(A), len(B), off_[:4]))
    if dh:                                  # (the disk's block: every byte, by the rules)
        nm, i2 = tape.bam(got, kind)
        nm = o['name'].upper().encode().ljust(16, b'\xa0')[:16] if o.get('name') else nm
        nm = nm_.upper().encode().ljust(16, b'\xa0') if 'image' in o else nm      # (an image file: the file's name)
        f = nm.split(b'\xa0')[0]
        f = bytes(0x2e if c in b',:*?="@' or not i and c in b'$#' else c for i, c in enumerate(f)) or b'D'
        w = b'DT\2' + bytes([bool(gone), kind, tracks]) + (size // 256 & 0xffff).to_bytes(2, 'little') + b'\0\0' + tape.screen(nm) + i2 + nm + f.ljust(20, b'\0')
        if bytes(dh[:26]) + bytes(dh[28:]) != w[:26] + w[28:] or dh[26:28] != i2 and 'image' not in o:
            end = 'the disk\'s block'
            out.append('%s:\n%s, not\n%s' % (end, bytes(dh).hex(), w.hex()))
    diff = [i for i in range(size // 256) if i not in gone and got[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]
    return '%-22s %-34s %d blocks, %4.0f s of tape, %d sectors compared, %d differ, pulses within %.1f cycles, %.0f s' % (
        what, ' '.join('%s=%s' % (k, v) if v != 1 else k for k, v in o.items()), len(bl), sum(ps) / 985248, size // 256 - len(gone), len(diff), off, time.time() - t), \
        end == 'back2' and not diff and size > 0, out, d, b.tap, img, gone


def back_to_menu(b, go, key=' '):
    """the restorer left with a key: the backup program again, all of it as it was. (what is wrong with it, or '')"""
    go.press(key)
    b.until('menu@k')
    now = b.whole()
    bad = [0x200 + i for i, x in enumerate(b.kept) if now[i] != x and not 0x277 <= 0x200 + i < 0x318 and not 0x31a <= 0x200 + i < 0x800
           and not 0xcf00 <= 0x200 + i < b.s['blob'] and i < 0xfd00
           and not b.s['blobw'] <= 0x200 + i < b.s['over'] and not b.s['vkeep'] <= 0x200 + i < b.s['oldzp'] and 0x200 + i != b.s['blob'] + b.s['blobimg'] + go.s['rmode'] - 0x800]
    # (but its keys, its picture, the mover, the packer's room and its buffers, and what the restorer was asked to do)
    scr = text(b.v)
    r = b.v.registers()
    if bad:
        return 'the program came back changed at %s' % ' '.join('$%04x' % x for x in bad[:12])
    if 'F7   CHECK A TAPE' not in scr or r['SP'] < 0xf0:
        return 'no menu: SP $%02x %s' % (r['SP'], scr)
    return ''


def kern(o):
    return ('-kernal', KERNAL) if 'jd' in o else ()


def restored(target, img, kind, gone):
    got = open(target, 'rb').read()
    return [i for i in range(len(img) // 256) if i not in gone and got[256 * i:256 * i + 256] != img[256 * i:256 * i + 256]]


def again(o, how, d, tapf, img, gone):
    """the recorded tape back to a disk: how 'load' (the KERNAL's LOAD of a self-extracting one), 'f5' (the program) or 'f7' (a check only)"""
    kind, tracks, size = tape.kind_of(len(img))
    target = os.path.join(d, 'target' + ('.d64', '.d71', '.d81', '.d2m')[kind])
    TR.fd2000(target) if kind == 3 else open(target, 'wb').write(TR.blank(kind, tracks))
    t, out = time.time(), []
    if how == 'load':
        r = TR.Run(tapf, target, 'ntsc' in o, 'true' in o)
        go = r
    else:
        reu = 0 if how == 'f7' and 'menu' not in o else 512
        r = Back(d, target, (1541, 1571, 1581, 2000)[kind], 'true' in o, 'ntsc' in o, machine=o.get('machine', 'x64sc'), reu=reu, play=tapf, extra=kern(o))
        r.key('\x87' if how == 'f5' else '\x88')
        r.until('dorest')
        r.kept = r.whole()
        go = object.__new__(TR.Run)
        go.v, go.s = r.v, dtbuild.restorer()[1]
        go.play(r.deck)
    try:
        if how == 'f7':
            end, errs = go.until('bye', 'bye2', 'taperr'), go.v.read(go.s['errs'], 1)[0]
            out.append(text(go.v))
        else:
            end, errs = TR.answer(go, {}, out)
        if how != 'load' and end == 'bye':
            if reu:
                wrong = back_to_menu(r, go)
            else:                                   # (no REU: nowhere to have kept it)
                go.press(' ')
                wrong = '' if r.until(0xfce2) == 0xfce2 else 'no reset'
            if wrong:
                end = wrong
                out.append(wrong)
    finally:
        r.close()
    diff = restored(target, img, kind, gone) if how != 'f7' else []
    return '; %s: %d differ, %d tape errors, %.0f s' % (how, len(diff), errs, time.time() - t), end == 'bye' and not errs and not diff, out


def noreu():
    """no REU: said, and F1 does nothing"""
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=0))
    b = Back(d, src, 1541, reu=0)
    try:
        b.key('\x85')
        b.until('getin')
        s = text(b.v)
        return 'no REU', '512 KB REU' in s and 'DRIVE (' not in s, [s], d
    finally:
        b.close()


def scpu():
    """a SuperCPU has no tape lines: said, and F1, F3, F5 and F7 do nothing"""
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=0))
    b = Back(d, src, 1541, machine='xscpu64')
    try:
        for k in '\x85\x86\x87\x88':
            b.key(k)
        b.until('getin')
        s = text(b.v)
        n = b.v.read(b.s['depth'], 1)[0]        # (a fast machine: the longer search)
        return 'a SuperCPU: %d places a match' % n, 'SWITCH THE SUPERCPU OFF' in s and 'DRIVE (' not in s and n == 255, [s], d
    finally:
        b.close()


def longname():
    """an image file's name that is too long is asked for again, and the next one is not read with what is left of it"""
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    src = os.path.join(d, 'src.d64')
    open(src, 'wb').write(disk(fill=0))
    b = Back(d, src, 1541)
    try:
        b.key('\x86')
        b.line('')
        b.line('A NAME THAT IS MUCH TOO LONG')
        b.line('DISK.D64,A')                    # (it would be opened to write to)
        b.line('XY')
        b.until('gomenu')
        n = bytes(b.v.read(b.s['fname'], 17)).split(b'\0')[0]
        return 'a name too long: then %s' % n, n == b'XY', [text(b.v)], d
    finally:
        b.close()


def job(a):
    try:
        if a[0] == 'no REU':
            return noreu()
        if a[0] == 'a long name':
            return longname()
        if a[0] == 'a SuperCPU':
            return scpu()
        s, ok, out, d, tapf, img, gone = run(a)
        if ok:
            for how in a[2].get('then', '').split():
                s2, ok2, out2 = again(a[2], how, d, tapf, img, gone)
                s, ok, out = s + s2, ok and ok2, out + out2
        return s, ok, out, d
    except Exception as e:
        return '%s %s: %s: %s' % (a[0], a[2], type(e).__name__, e), False, [], ''


SMALL = dict(fill=.012, seed=21)
def titled(img, name):
    """the disk with this name"""
    return img[:357 * 256 + 0x90] + name.ljust(16, b'\xa0') + img[357 * 256 + 0xa0:]


FEW = lambda kind, tracks, *only, **kw: lambda: disk(kind, tracks, 1, only=only, bam=True, **kw)
JOBS = {                                # (sim: packed in the simulator, by the same code; the others pack in VICE)
    'data': ('1541, 8 sectors', lambda: disk(blank=(0x4b, 1), **SMALL), {'then': 'f7 f5'}),
    'self': ('1541, 8 sectors', lambda: disk(**SMALL), {'self': 1, 'then': 'load f5'}),
    'menu': ('1541, 8 sectors', lambda: disk(**SMALL), {'self': 1, 'menu': 1, 'then': 'load f7 f5'}),
    'leave': ('1541, 4 tracks', FEW(0, 35, 1, 17, 25, 35), {'leave': 1, 'sim': 1, 'speed': 3, 'then': 'f5'}),
    'ntsc': ('1541, 3 tracks', lambda: titled(FEW(0, 35, 2, 24, 31)(), b''), {'leave': 1, 'sim': 1, 'self': 1, 'ntsc': 1, 'speed': 4, 'then': 'load'}),
    '1571': ('1571, 6 tracks', FEW(1, 70, 1, 35, 36, 54, 70), {'leave': 1, 'sim': 1, 'speed': 4, 'then': 'f5'}),
    '1581': ('1581, 4 tracks', FEW(2, 80, 1, 41, 80), {'leave': 1, 'sim': 1, 'self': 1, 'speed': 4, 'then': 'load'}),
    'nat': ('native, 25 tracks', lambda: natdisk(), {'leave': 1, 'sim': 1, 'speed': 4, 'then': 'f5'}),
    'image': ('a D64 as a file', lambda: disk(fill=.03, seed=5), {'image': 1, 'sim': 1, 'speed': 4}),
    'imagerr': ('a D64 with error bytes', lambda: disk(fill=.03, seed=6) + b'\1' * 683, {'image': 1, 'sim': 1, 'speed': 4, 'fname': '$1 disk.d64'}),
    'imageshort': ('a D64 cut short', lambda: disk(fill=.6, seed=6), {'image': 1, 'sim': 1, 'speed': 4, 'short': 270}),
    'twice': ('1541, twice', lambda: titled(FEW(0, 35, 1, 17, 25, 35)(), b'\xc1b:c,d*e?f="@/\xda['), {'leave': 1, 'sim': 1, 'self': 1, 'speed': 4, 'twice': 1, 'then': 'f5'}),
    'errors': ('1541, 3 bad sectors', lambda: baddisk(), {'leave': 1, 'sim': 1, 'true': 1, 'speed': 4, 'bad': 3}),
    'true41': ('1541, 1 track', FEW(0, 35, 3), {'leave': 1, 'sim': 1, 'true': 1, 'self': 1, 'speed': 4, 'then': 'load'}),
    'true71': ('1571, 2 tracks', FEW(1, 70, 35, 36), {'leave': 1, 'sim': 1, 'true': 1, 'speed': 4, 'then': 'f5'}),
    'true81': ('1581, 1 track', FEW(2, 80, 80), {'leave': 1, 'sim': 1, 'true': 1, 'speed': 4, 'then': 'f5'}),
    'keys': ('1541, 8 sectors', lambda: disk(**SMALL), {'self': 1, 'keys': 1}),
    'keys128': ('1541, 8 sectors', lambda: disk(**SMALL), {'keys': 1, 'machine': 'x128', 'speed': 4}),
    'c128': ('1541, 8 sectors', lambda: disk(**SMALL), {'machine': 'x128', 'speed': 4, 'then': 'f5'}),
    'scpu': ('a SuperCPU', None, {}),
    'dense': ('a dense part, 512 KB', lambda: dense(), {'leave': 1, 'sim': 1, 'speed': 4, 'part': (51200, 53000)}),
    'dense128': ('a dense part, on a C128', lambda: dense(), {'leave': 1, 'sim': 1, 'speed': 4, 'machine': 'x128', 'part': (51200, 53000), 'then': 'f5'}),
    'dense1m': ('a dense part, 1 MB', lambda: dense(), {'leave': 1, 'sim': 1, 'speed': 4, 'reu': 1024, 'part': (37889, 48000), 'then': 'f5'}),
    'dense16m': ('a dense part, 16 MB', lambda: dense(), {'leave': 1, 'sim': 1, 'self': 1, 'speed': 4, 'reu': 16384, 'part': (37889, 48000), 'then': 'load'}),
    'split': ('1541, 5 tracks', FEW(0, 35, 1, 2, 3, 4, 35), {'leave': 1, 'sim': 1, 'speed': 4, 'split': 1, 'then': 'f5'}),
    'plain': ('1541, 6 tracks', FEW(0, 35, 1, 2, 3, 17, 25, 35), {'leave': 1, 'plain': 2, 'then': 'f7 f5'}),
    'plainself': ('1541, 6 tracks', FEW(0, 35, 1, 2, 3, 17, 25, 35), {'leave': 1, 'plain': 1, 'self': 1, 'then': 'load f5'}),
    'plainall': ('1541, all of it', lambda: disk(fill=.7, seed=4), {'plain': 1, 'self': 1, 'speed': 3, 'then': 'load'}),
    'plainsafe': ('1541, nothing packs', lambda: disk(fill=1, seed=5), {'plain': 1, 'speed': 1, 'then': 'f5'}),
    'plainnat': ('native, 25 tracks', lambda: natdisk(), {'leave': 1, 'plain': 1, 'speed': 4, 'then': 'f5'}),
    'plainimage': ('a D64 as a file', lambda: disk(fill=.3, seed=5), {'image': 1, 'plain': 1, 'speed': 4}),
    'plain16m': ('1541, 5 tracks, 16 MB', FEW(0, 35, 1, 2, 3, 4, 35), {'leave': 1, 'plain': 1, 'self': 1, 'speed': 4, 'reu': 16384, 'then': 'load'}),
    'plain128': ('1541, 5 tracks, C128', FEW(0, 35, 1, 2, 3, 4, 35), {'leave': 1, 'plain': 2, 'speed': 4, 'machine': 'x128', 'then': 'f5'}),
    'plainntsc': ('1571, 6 tracks', FEW(1, 70, 1, 35, 36, 54, 70), {'leave': 1, 'plain': 1, 'self': 1, 'ntsc': 1, 'speed': 4, 'then': 'load'}),
    'plainones': ('1541, ones', lambda: ones(), {'plain': 1, 'speed': 4, 'then': 'f5'}),
    'plain81': ('1581, 3 tracks', FEW(2, 80, 1, 40, 80), {'leave': 1, 'plain': 1, 'speed': 3, 'then': 'f5'}),
    'plaintwice': ('1541, twice', FEW(0, 35, 1, 17, 25, 35), {'leave': 1, 'plain': 1, 'speed': 4, 'twice': 1, 'then': 'f5'}),
    'noreu': ('no REU', None, {}),
    'longname': ('a long name', None, {}),
}


if KERNAL:                              # (true drives: VICE's own ones need the C64's KERNAL)
    JOBS.update({'jdkeys': ('1541, 8 sectors', lambda: disk(bam=True, **SMALL), {'leave': 1, 'true': 1, 'jd': 1, 'keys': 1, 'speed': 4}),
                 'jd41': (*JOBS['true41'][:2], {'leave': 1, 'sim': 1, 'true': 1, 'jd': 1, 'then': 'f7 f5'}),
                 'jd71': (*JOBS['true71'][:2], {'leave': 1, 'sim': 1, 'true': 1, 'jd': 1, 'then': 'f5'}),
                 'jd81': (*JOBS['true81'][:2], {'leave': 1, 'sim': 1, 'true': 1, 'jd': 1, 'then': 'f5'})})
LONG = {                                # (packed by the C64 itself at 1 MHz: with DT_LIMIT=1500 and ten minutes or so)
    'full': ('1541, 11 tracks', FEW(0, 35, *range(1, 12)), {'leave': 1, 'speed': 4, 'then': 'f5'}),
}


def baddisk():
    """a D64 with error bytes: three of its used sectors can't be read. (on a true drive: VICE 3.10's virtual one looks
    for track 42's error past the end of the 35-track table, fsimage-dxx.c:367, and says what it finds there)"""
    img = FEW(0, 35, 3)()
    err, used = bytearray(b'\1' * 683), [i for i in range(683) if i not in free(img) and i // 256 != 1]
    for i in (used[0], used[1], used[-1]):
        err[i] = 5
    return img + bytes(err)


def dense():
    """200 sectors and some that pack to about 45,000 bytes: more than a 512 KB REU has room for, less than they are"""
    img = bytearray(FEW(0, 35, *range(1, 11))())
    r, left = random.Random(9), free(bytes(img))
    for i in range(683):
        if i not in left and not 357 <= i < 376:
            img[256 * i + 2:256 * i + 256] = bytes(r.choice(b'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/$%!?#&()[]:;.,<>=*@"\'-_ ' * 2 + bytes(range(76))) for _ in range(254))
    return bytes(img)


def ones():
    """a disk of hardly anything but one bits, the longest there is on tape: 8 pulses a byte. (no two blocks the same)"""
    img = bytearray(disk(fill=0))
    for i in range(683):
        if not 357 <= i < 376:                  # (not track 18)
            img[256 * i:256 * i + 256] = i.to_bytes(2, 'big') + b'\xff' * 254
    return bytes(img)


def natdisk():
    """a partition with 64 sectors of its first track in use, and some of its last"""
    img = bytearray(disk(3, 25, .002, 6, bam=True))
    r, at = __import__('random').Random(9), {p: i for i, p in enumerate(tape.places(3, 25))}
    from test_model import bamat
    for s in list(range(20)) + [254, 255]:
        img[256 * at[25, s]:256 * at[25, s] + 256] = r.randbytes(256)
        q, bit = bamat(3, 25, s, at)
        img[q] &= ~bit & 255
    return bytes(img)


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--show', action='store_true')
    ap.add_argument('names', nargs='*', help=' '.join([*JOBS, *LONG]))
    a = ap.parse_args()
    J = [(w, f() if f else b'', o) for w, f, o in ({**JOBS, **LONG}[n] for n in a.names or JOBS)]
    bad = 0
    with ProcessPoolExecutor(14) as p:
        for s, ok, out, d in p.map(job, J):
            print(s, 'ok' if ok else 'WRONG (%s)' % d, flush=True)
            if a.show or not ok:
                print('\n---\n'.join(out))
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(J)) if bad else 0)
