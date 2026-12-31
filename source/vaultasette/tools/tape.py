#!/usr/bin/env python3
"""tape.py: the tape format on the PC (DESIGN.md), written from the design and
not from the 6502 code: disks to tapes and tapes back to disks, to check both
C64 programs with. Pulses are in cycles, a falling edge to the next.

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, '..', '..', 'tools'), os.path.join(HERE, '..', '..', 'native', 'tools')]

STOP, CHUNK, SIDE, LAST, REST, DISK = 4, 8, 16, 32, 64, 128
SPEEDS = {'safe': (2, 100), 'normal': (2, 80), 'fast': (3, 55), 'turbo': (4, 40)}
SHOW = (2, 124)
BUFTOP, PAY, MAXDATA, MAXSEC, SHOWN = 0xff00, 0x3300, 200, 2048, 256       # (SHOWN: that is one block)
GAP = 1970000                                   # a long pilot, cycles
KINDS = ('1541', '1571', '1581', 'native')
ROM = {'S': 384, 'M': 528, 'L': 688}            # the KERNAL's pulses


# ---- disks
def spt(kind, t):
    if kind == 3:
        return 256
    if kind == 2:
        return 40
    if kind == 1 and t > 35:
        t -= 35
    return 21 if t < 18 else 19 if t < 25 else 18 if t < 31 else 17


def kind_of(size):
    """(kind, tracks, bytes that are sectors) by an image file's size"""
    for k, t in ((0, 35), (0, 40), (0, 42), (1, 70), (2, 80)):
        n = sum(spt(k, x) for x in range(1, t + 1))
        if size in (n * 256, n * 257):          # (with a byte of error a sector)
            return k, t, n * 256
    if size % 65536 == 0 and 0 < size <= 255 * 65536:
        return 3, size // 65536, size
    raise ValueError('not a disk image: %d bytes' % size)


def places(kind, tracks):
    return [(t, s) for t in range(1, tracks + 1) for s in range(spt(kind, t))]


def crc16(b):
    c = 0xffff
    for x in b:
        c ^= x << 8
        for _ in range(8):
            c = (c << 1 ^ 0x1021 if c & 0x8000 else c << 1) & 0xffff
    return c


def cut(img, pl, unused=()):
    """the chunks: (first sector, sectors, [data sectors], [(u, v)] * 2: a blank one, a blank one on track 1)"""
    out, i, n = [], 0, len(img) // 256
    while i < n:
        a, data, blank = i, [], [None, None]
        while i < n and i - a < MAXSEC:
            s, one = img[256 * i:256 * i + 256], pl[i][0] == 1
            if i in unused:
                pass
            elif not unused and len(set(s[1:])) == 1 and blank[one] in (None, (s[0], s[1])):     # (left out: not written)
                blank[one] = s[0], s[1]
            elif len(data) == MAXDATA:
                break
            else:
                data.append(i)
            i += 1
        out.append((a, i - a, data, [b or (0, 0) for b in blank]))
    return out


def chain(img, pl, data):
    """the order of a chunk's data sectors: along their links, else the lowest left"""
    at, left, out = {pl[i]: i for i in data}, set(data), []
    cur = data[0] if data else None
    while left:
        out.append(cur)
        left.discard(cur)
        cur = at.get((img[256 * cur], img[256 * cur + 1]))
        if cur not in left:
            cur = min(left, default=None)
    return out


def payload(img, pl, c):
    a, n, data, _ = c
    m = bytearray((n + 7) // 8)
    for i in range(a, a + n):
        if i not in set(data):
            m[(i - a) >> 3] |= 0x80 >> ((i - a) & 7)
    o = chain(img, pl, data)
    p = bytes(m) + bytes(img[256 * i] for i in o) + bytes(img[256 * i + 1] for i in o) + b''.join(img[256 * i + 2:256 * i + 256] for i in o)
    return p + bytes(max(0, 16 - len(p)))


# ---- pulses
def classes(data):
    """k zeros and a one: class k; five zeros: 5. what is left over is ended with a one"""
    out, r, end = [], 0, False
    for b in data:
        for i in range(7, -1, -1):
            end = False
            if b >> i & 1:
                out.append(r)
                r = 0
            else:
                r += 1
                if r == 5:
                    out.append(5)
                    r, end = 0, True
    return out if end else out + [r]


def pulse(k, m, h):
    return (m + 2 * k) * h + 8


def pilot(h, cycles):
    return [4 * h + 8] * max(128, round(cycles / (4 * h + 8))) + [10 * h + 8]


def block(tid, seq, at, data, flags, sp, lead=0):
    """a block; its data end on a page"""
    m, h = sp
    assert (at + len(data)) % 256 == 0 and data
    pages = (at + len(data) - 1 >> 8) - (at >> 8) + 1
    hd = [tid, seq & 255, seq >> 8, at & 255, at >> 8, pages, flags | m - 2]
    x = 0xa5
    for b in hd:
        x ^= b
    chk = 0
    for b in data:
        chk ^= b
    return (pilot(h, lead) + [pulse(k, 4, h) for k in classes(hd + [x])]
            + [pulse(k, m, h) for k in classes(b'\1' + bytes(data) + bytes([chk]))])


def rom_block(data, repeat):
    out, x = [], 0
    for b in data:
        x ^= b
    for b in [k | (0 if repeat else 0x80) for k in range(9, 0, -1)] + list(data) + [x]:
        out += [ROM['L'], ROM['M']]
        par = 1
        for i in range(8):
            v = b >> i & 1
            par ^= v
            out += [ROM['M'], ROM['S']] if v else [ROM['S'], ROM['M']]
        out += [ROM['M'], ROM['S']] if par else [ROM['S'], ROM['M']]
    return out + [ROM['L'], ROM['S']]           # (the end mark)


def rom_file(header, data, leader=0x6a00):
    s = [ROM['S']]
    return (s * leader + rom_block(header, False) + s * 79 + rom_block(header, True) + s * (79 + 0x1500)
            + rom_block(data, False) + s * 79 + rom_block(data, True) + s * 78)


def stage1(core, sp):
    """the core as stage 1 reads it: 4 pulses a byte, 2 bits each"""
    _, h = sp
    x = 0
    for b in core:
        x ^= b
    return pilot(h, GAP) + [(4 + 2 * (b >> s & 3)) * h + 8 for b in core + bytes([x]) for s in (6, 4, 2, 0)]


# ---- a disk to a tape
def screen(b):
    return bytes(0x20 if c in (0xa0, 0) else c & 0x3f if c < 0x80 else c & 0x7f | 0x40 if c < 0xe0 else 0x20 for c in b)


def bam(img, kind):
    """(the disk's name, its id), petscii"""
    pl = {0: 357, 1: 357, 2: 1560, 3: 1}[kind]
    s = img[256 * pl:256 * pl + 256]
    return (s[0x90:0xa0], s[0xa2:0xa4]) if kind < 2 else (s[4:0x14], s[0x16:0x18])


def tape(img, speed='normal', boot=None, packer=None, tid=0x37, unused=(), name=None, pid=None, fname=b'DISK', leader=0x6a00, form=int(os.environ.get('DT_FORM', 2)), sides=()):
    """the pulses, and what is on them: [(chunk, its bytes on tape, stored)]. boot: build.py's dict, for a
    self-extracting tape. packer: payload -> (stream, how far the output runs ahead). form: the format's number (1: up to 1.0,
    blocks numbered straight on). sides: the chunks that a new side begins with"""
    kind, tracks, size = kind_of(len(img))
    img, pl = img[:size], places(kind, tracks)
    sp = SPEEDS[speed]
    nm, i2 = bam(img, kind)
    nm, i2 = name or nm, pid or i2
    out, seq, log = [], 0, []
    if boot:
        out += rom_file(boot['header'], boot['data'], leader) + stage1(boot['core'], sp)
        rest = boot['rest']
        at = 0x800 + len(boot['core'])
        for k in range(0, len(rest), 4096):
            out += block(tid, seq, at + k, rest[k:k + 4096], 0, sp)
            seq += 1
        out += block(tid, seq, 0x2b00, boot['over'], REST, sp)
        seq += 1
    cs = cut(img, pl, unused)
    dh = bytearray(64)
    dh[0:4] = b'DT' + bytes([form, bool(unused)])
    dh[4], dh[5] = kind, tracks
    dh[6:8], dh[8:10] = (len(pl) & 0xffff).to_bytes(2, 'little'), len(cs).to_bytes(2, 'little')
    dh[10:26], dh[26:28], dh[28:44] = screen(nm), i2, nm
    dh[44:44 + len(fname)] = fname[:16]
    out += block(tid, seq, 0x28c0, bytes(dh), DISK | STOP, SHOW if boot else sp, 0 if boot else 5 * GAP)
    seq += 1
    base = seq
    for num, c in enumerate(cs):
        if form > 1:
            seq = base + 16 * num
        if num in sides:
            out += block(tid, seq, 0x3100, bytes(256), SIDE | STOP, sp, GAP) + [4 * sp[1] + 8] * 1000 + [90000]
            seq += form == 1
        p = payload(img, pl, c)
        z, ahead = packer(p)
        stored = z is None or len(z) >= len(p) or BUFTOP - len(z) < PAY + ahead + 8
        z = p if stored else z
        d = bytearray(32)
        for i, v in ((0, num), (2, c[0]), (4, c[1]), (8, len(z)), (10, BUFTOP - len(z)), (12, len(p)), (14, crc16(p)), (16, crc16(z))):
            d[i:i + 2] = (v & 0xffff).to_bytes(2, 'little')
        d[6], d[7], d[18:20], d[20:22] = len(c[2]), 128 if stored else 0, bytes(c[3][0]), bytes(c[3][1])
        show = SHOWN if boot and num == 0 else 0
        lead = 5 * GAP if num in sides else GAP
        out += block(tid, seq, 0x29e0, bytes(d), 0, SHOW if show else sp, lead)
        seq += 1
        at, k, lead = BUFTOP - len(z), 0, 0
        while k < len(z):
            e = min(len(z), k + 4096 - (at + k) % 256)
            fl = STOP | CHUNK | (LAST if num == len(cs) - 1 else 0) if e == len(z) else 0
            q = sp
            if k < show:
                q = SHOW
                if e >= show:
                    fl |= STOP
            out += block(tid, seq, at + k, z[k:e], fl, q, lead)
            lead = GAP if fl & STOP and e < len(z) else 0
            seq += 1
            k = e
        log.append((num, len(z), stored))
    out += [4 * sp[1] + 8] * 400
    return out, log


# ---- a tape back to a disk
class Tape:
    """reads the turbo blocks as a perfect loader would: by the nominal lengths, h from each pilot"""

    def __init__(self, pulses, cut=False):
        """cut: a block that is not whole is passed over (a tape that ran out, or was stopped, while it was written)"""
        self.p, self.i, self.worst, self.cut = pulses, 0, 0, cut

    def bits(self, m, h):
        while True:
            t = (self.p[self.i] - 8) / h - m
            self.i += 1
            k = min(5, max(0, round(t / 2)))
            self.worst = max(self.worst, abs(t - 2 * k) if t < 11 else 9)
            yield from ([0] * k + [1] if k < 5 else [0] * 5)

    def bytes(self, n, m, h):
        g, out = self.bits(m, h), bytearray()
        for _ in range(n):
            b = 0
            for _ in range(8):
                b = b * 2 + next(g)
            out.append(b)
        # (a last byte that ends in a one is known by the pulse after it)
        if out[-1] & 1:
            self.i += 1
        return bytes(out)

    def blocks(self):
        """(header, data, first pulse)"""
        p = self.p
        while True:
            n = 0
            while self.i < len(p):
                x = p[self.i]
                if n >= 80:
                    h = (sum(p[self.i - 64:self.i]) / 64 - 8) / 4
                    if abs(x - 10 * h - 8) < 2 * h and all(abs(y - 4 * h - 8) < h / 2 for y in p[self.i - 64:self.i]):
                        break
                n = n + 1 if 150 < x < 540 else 0
                self.i += 1
            else:
                return
            start, back = self.i, self.i + 1
            self.i += 1
            try:
                hd = self.bytes(8, 4, h)
            except IndexError:                  # (the tape ends in it)
                if self.cut:
                    return
                raise
            x = 0xa5
            for b in hd:
                x ^= b
            if x:
                self.i = back
                continue
            n = 256 * hd[5] - hd[3]
            try:
                d = self.bytes(n + 2, (hd[6] & 3) + 2, h)
            except IndexError:
                if self.cut:
                    return
                raise
            chk = 0
            for b in d[1:]:
                chk ^= b
            if d[0] != 1 or chk:
                if self.cut:
                    self.i = back
                    continue
                raise ValueError('a bad block at pulse %d (number %d)' % (start, hd[1] | hd[2] << 8))
            yield hd, d[1:-1], start


def untape(pulses, unpack, cut=False):
    """(the image, the disk's block, the blocks). unpack: (stream, length) -> payload. cut: the tapes one after another, as they
    were written: parts may come twice, and the first time not whole"""
    t = Tape(pulses, cut)
    dh = ds = None
    img, seq, tid, num, blocks, buf, done = bytearray(), None, None, 0, [], b'', False
    for hd, d, start in t.blocks():
        blocks.append((hd, len(d), start))
        s, at = hd[1] | hd[2] << 8, hd[3] | hd[4] << 8
        first = dh and b0 + 16 * num            # (the next chunk's first block)
        if cut and dh and hd[0] == tid and not done:
            if s < first or s != first and s != seq:
                continue                        # (there already, or not from its start)
        elif seq is not None and (s, hd[0]) != (seq, tid):
            raise ValueError('block %d where %d should be' % (s, seq))
        seq, tid = s + 1, hd[0]
        if hd[6] & DISK:
            dh, b0 = d, s + 1
            assert d[:3] == b'DT\2' and at == 0x28c0
            pl = places(d[4], d[5])
        elif dh is None:
            continue
        elif hd[6] & SIDE:                      # (its number is the next chunk's first)
            assert s == first and at == 0x3100, "a side's end out of place"
            seq = s
        elif at == 0x29e0:
            w = lambda i, d=d: d[i] | d[i + 1] << 8
            ds, buf, desc = d, b'', w
            assert w(0) == num and w(2) == (len(img) // 256) & 0xffff, 'the chunks are out of order'
        else:
            assert at == desc(10) + len(buf)
            buf += d
            if hd[6] & CHUNK:
                w = desc
                assert len(buf) == w(8) and crc16(buf) == w(16), "a stream's crc"
                p = buf if ds[7] & 128 else unpack(buf, w(12))
                assert len(p) == w(12) and crc16(p) == w(14), "a payload's crc"
                n, m = w(4), (w(4) + 7) // 8
                data = [i for i in range(n) if not p[i >> 3] & 0x80 >> (i & 7)]
                assert len(data) == ds[6]
                D, base = ds[6], len(img) // 256
                secs = {i: bytes([ds[q]]) + bytes([ds[q + 1]]) * 255 for i in range(n) for q in [20 if pl[base + i][0] == 1 else 18]}
                where = {pl[base + i]: i for i in data}
                left, cur = list(data), data[0] if data else None
                for k in range(D):
                    lt, ls = p[m + k], p[m + D + k]
                    secs[cur] = bytes([lt, ls]) + p[m + 2 * D + 254 * k:m + 2 * D + 254 * k + 254]
                    left.remove(cur)
                    cur = where.get((lt, ls))
                    if cur not in left:
                        cur = left[0] if left else None
                img += b''.join(secs[i] for i in range(n))
                num += 1
                seq = b0 + 16 * num
                done = bool(hd[6] & LAST)
    assert done and len(img) == 256 * len(pl), 'the tape ends early'
    return bytes(img), dh, blocks


def tap_write(path, pulses, ntsc=False):
    """a .tap: 8 cycles a unit, what rounding leaves carried on"""
    b, c = bytearray(), 0.0
    for x in pulses:
        c += x
        n = max(1, min(255, round(c / 8)))
        c -= 8 * n
        b.append(n)
    open(path, 'wb').write(b'C64-TAPE-RAW' + bytes([1, 0, int(ntsc), 0]) + len(b).to_bytes(4, 'little') + b)


def tap_read(path):
    d, out, i = open(path, 'rb').read(), [], 20
    end = min(len(d), 20 + int.from_bytes(d[16:20], 'little'))
    while i < end:
        if d[i]:
            out.append(d[i] * 8)
            i += 1
        else:
            out.append(int.from_bytes(d[i + 1:i + 4], 'little') if d[12] else 20000)
            i += 4 if d[12] else 1
    return out


# ---- the packer
_engine = None


def pack6502(p):
    """the C64's own packer in the simulator: (the stream, how far the output runs ahead)"""
    global _engine
    import build as B, c64sim
    if _engine is None:
        _engine = B.engine()
    im, sy = _engine
    m = c64sim.Machine()
    m.load(0x1000, im)
    m.reu_load(0, p)
    m.load(sy['n'], len(p).to_bytes(2, 'little'))
    m.load(sy['vadj'], b'\1')
    m.call(sy['pack'])
    if m.s.p & 1:
        return None, 0
    g = lambda k, i=0: m.s.mem[sy[k] + i]
    at = g('outbeg') | g('outbeg', 1) << 8 | g('outbeg', 2) << 16
    return m.reu_read(at, g('total') | g('total', 1) << 8), g('exl') | g('exh') << 8


def unpack(z, n):
    import greygoo
    return greygoo.decode(z, n)


if __name__ == '__main__':
    import argparse
    ap = argparse.ArgumentParser(description='a disk image to a .tap, or back (--read)')
    ap.add_argument('src')
    ap.add_argument('out')
    ap.add_argument('--speed', default='normal', choices=SPEEDS)
    ap.add_argument('--data', action='store_true', help='a data tape (else self-extracting)')
    ap.add_argument('--read', action='store_true')
    a = ap.parse_args()
    if a.read:
        img, dh, bl = untape(tap_read(a.src), unpack)
        open(a.out, 'wb').write(img)
        print('%s: %d bytes, %d blocks read' % (a.out, len(img), len(bl)))
    else:
        import dtbuild
        img = open(a.src, 'rb').read()
        ps, log = tape(img, a.speed, None if a.data else dtbuild.boot(a.speed), pack6502)
        tap_write(a.out, ps)
        print('%s: %d chunks, %d bytes packed, %.1f s of tape' % (a.out, len(log), sum(l[1] for l in log), sum(ps) / 985248))
