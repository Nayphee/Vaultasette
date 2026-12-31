#!/usr/bin/env python3
"""test_sim.py: single routines in the simulator, on every input that matters

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import itertools, random, sys
import dtbuild, tape
import c64sim

prg, S = dtbuild.program()


class Turned(Exception):
    pass


class Done(Exception):
    pass


def machine():
    m = c64sim.Machine()
    m.load(0x801, prg[2:])
    return m


def by(m, k, n=1):
    return int.from_bytes(bytes(m.s.mem[S[k] + i] for i in range(n)), 'little')


def imgkind():
    """every length in blocks from 0 to 65,535: only an image's is taken, as the right one"""
    want = {}
    for k, t in ((0, 35), (0, 40), (0, 42), (1, 70), (2, 80)):
        n = sum(tape.spt(k, x) for x in range(1, t + 1))
        for size in (n * 256, n * 257):
            want[-(-size // 254)] = k, t
    for t in range(1, 256):
        b = -(-65536 * t // 254)
        if b < 65536:
            assert b not in want or t == 3      # (three tracks are a 40-track D64's 196,608 bytes: taken as that)
            want.setdefault(b, (3, t))
    m, bad = machine(), 0
    near = {b + d for b in want for d in (-1, 0, 1)} | set(random.Random(1).sample(range(65536), 400))
    for b in sorted(x for x in near if 0 <= x < 65536):
        m.load(S['val'], b.to_bytes(2, 'little'))
        m.call(S['imgkind'])
        got = None if m.s.p & 1 else (by(m, 'dkind'), by(m, 'trks'))
        if got != want.get(b):
            bad += 1
            bad < 6 and print('imgkind: %d blocks: %s, not %s' % (b, got, want.get(b)))
    return len(near), bad


def spt():
    m, bad, n = machine(), 0, 0
    for k, tr in ((0, 42), (1, 70), (2, 80), (3, 255)):
        for t in range(1, tr + 1):
            m.call(S['spt'], a=t, x=k)
            n += 1
            bad += m.s.a != tape.spt(k, t) & 255
    return n, bad


def partsize():
    """a CMD partition's tracks from what the drive says: an HD's and an FD's in blocks of 512 bytes, a RAMLink's in pages; one
    a little larger or smaller than whole tracks too. in both programs"""
    im, R, _, _ = dtbuild.restorer()
    r = c64sim.Machine()
    r.load(0x800, im)
    n = bad = 0
    for m, s in ((machine(), S), (r, R)):
        for pages, per in ((0, 128), (1, 256)):
            m.load(s['ramdos'], bytes([0xa9, 0x52 if pages else 0x48, 0xc9, 0x52, 0x60]))      # (its answer: "r" or "h")
            for t in range(1, 256):
                for d in (0, 1, -1):
                    size = t * per + d
                    m.load(s['pinfo'] + 27, size.to_bytes(3, 'big'))
                    m.call(s['getpart@ok'])
                    n += 1
                    bad += m.s.mem[s['ptrk']] != min(255, size // per)
    return n, bad


def headers():
    """the loader and a block's header: which one it loads, where to and how much, which one says that a block was missed, and
    which are passed over; with the disk's block looked for, with any tape's first, and in the middle of a tape"""
    im, s, _, _ = dtbuild.restorer()
    m, rnd, n, bad, seen = c64sim.Machine(), random.Random(3), 0, 0, {}
    m.load(0x800, im)
    m.load(s['prst'], b'\xa9\1\x60')           # (the two ways out: 1, a pilot looked for again; 2, on to the block's data)
    m.load(s['irqa'], b'\xa9\2\x60')
    for anyd, anyid, idok, sumok in itertools.product((0, 1), repeat=4):
        for d in [0, 1, 2, 255, 256, 1023, 1024, 32767, 32768, 65280, 65534, 65535] + [rnd.randrange(65536) for _ in range(20)]:
            for at in (0x28c0, 0x28c1, 0x29c0, 0x38c0, 0x9000, 0x2ac0, 0x27ff, 0x07c0, 0xf500):
                for fl in (0, 2, 0x84, 0x86, 0x44, rnd.randrange(256)):
                    want, i = rnd.randrange(65536), rnd.randrange(256)
                    seq = (want + d) & 0xffff
                    h = [i if idok else (i + rnd.randrange(1, 256)) & 255, seq & 255, seq >> 8, at & 255, at >> 8, rnd.choice([*range(1, 18)] * 2 + [0, 255]), fl]
                    gap, low = rnd.random() < .1, rnd.choice((0x0c, 0x28))
                    x = 0xa5 if sumok else 0xa4
                    for b in h:
                        x ^= b
                    m.load(s['hbuf'], bytes(h + [x]))
                    m.load(s['want'], want.to_bytes(2, 'little'))
                    for k, v in (('id', i), ('anyid', anyid), ('anyd', anyd), ('lerr', 0)):
                        m.load(s[k], bytes([v]))
                    m.load(s['minpg'], bytes([low]))
                    m.s.io[0xd0d] = 0x81 | gap << 1     # (timer a's bit is always there)
                    m.call(s['hbyte@all'], x=8)
                    if not sumok or gap:
                        w = 'none'
                    elif anyd:
                        w = 'load' if fl & 0x80 and at == 0x28c0 else 'none'
                    elif not idok and not anyid:
                        w = 'none'
                    else:
                        w = 'load' if not d else 'missed' if d < 1024 else 'none'
                    if w == 'load' and not (h[5] and low <= at >> 8 and (at >> 8) + h[5] <= 0xff):       # (nowhere a block goes)
                        w = 'missed'
                    g = 'load' if m.s.a == 2 else 'missed' if m.s.mem[s['lerr']] else 'none'
                    if g == 'load':
                        g += '' if (m.s.mem[s['dptr'] + 1] | m.s.mem[s['dptr'] + 2] << 8, m.s.mem[s['dpages']]) == (at, h[5]) and (
                            not anyd or (m.s.mem[s['id']], m.s.mem[s['anyd']], m.s.mem[s['want']] | m.s.mem[s['want'] + 1] << 8) == (h[0], 0, seq)) else ' wrongly'
                    n, bad, seen[w] = n + 1, bad + (g != w), seen.get(w, 0) + 1
                    if g != w and bad < 6:
                        print('headers: %s any=%d,%d id=%d sum=%d on by %d: %s, not %s' % (bytes(h).hex(), anyd, anyid, idok, sumok, d, g, w))
    print('headers: %s' % seen)
    return n, bad + (len(seen) < 3)


def pbit():
    """a partition's bit in the list: byte n / 8, bit n AND 7, each of the 256 its own"""
    st = dtbuild.boot()
    m, bad = c64sim.Machine(), 0
    m.load(0x2b00, st['over'])
    s = dtbuild.restorer()[1]
    for n in range(256):
        m.call(s['pbit'], n)
        bad += (m.s.x, m.s.a) != (n >> 3, 1 << (n & 7))
    return 256, bad


def findkind():
    """every answer a drive can give to each block that is asked for: one that can't be read (20 to 29) is there, any other
    error says it is not. in both programs"""
    im, R, _, _ = dtbuild.restorer()
    r = c64sim.Machine()
    r.load(0x800, im)
    say, n, bad = (0, 0x20, 0x21, 0x23, 0x27, 0x66, 0x74), 0, 0
    ask = lambda e: e < 0x30
    for m, s in ((machine(), S), (r, R)):
        for c in itertools.product(say, (0, 0x21, 0x66, 0x74), (0, 0x21, 0x74), (0, 0x80), say, (0, 0x20, 0x66), (0, 0x20, 0x66)):
            has = dict(zip(((1, 255), (40, 39), (18, 0), 'two', (53, 0), (42, 0), (40, 0)), c))
            has[1, 2] = 0

            def blk(m):
                e = has[m.s.mem[s['kt']], m.s.mem[s['ks']]]
                m.s.a = e
                m.s.p = m.s.p & 0xfe | (e >= 0x20)

            def buf(m):
                m.load(s['ibuf'], bytes([0, 0, 0, c[3]] + [0] * 4 + [77]))
                m.s.p &= 0xfe
            m.call(s['findkind'], traps={s['blkcmd']: blk, s['getbuf']: buf})
            a, b = ask(c[0]), ask(c[1])
            if not a and not b and c[2]:
                want = None
            elif a or b:
                want = (3, 77) if a else (2, 80)
            elif c[3] and ask(c[4]):
                want = 1, 70
            else:
                want = 0, 42 if not c[5] else 40 if not c[6] else 35
            got = None if m.s.p & 1 else (m.s.x, m.s.a)
            n += 1
            if got != want:
                bad += 1
                bad < 6 and print('findkind: %s: %s, not %s' % (c, got, want))
    return n, bad


def status():
    """what a drive says, whole and with each of the other 255 characters in its first one's place (a 1571 and a 1581 do that
    now and then): "ok" is still ok, an error still one; and what was left in the buffer from before counts for nothing.
    in both programs"""
    im, R, _, _ = dtbuild.restorer()
    r = c64sim.Machine()
    r.load(0x800, im)
    says = ['%02d%s' % x for x in (
        (0, ', OK,00,00'), (1, ', FILES SCRATCHED,03,00'), (1, ',FILES SCRATCHED,00,00'), (2, ', PARTITION SELECTED,05,00'), (20, ', READ ERROR,18,01'),
        (25, ', WRITE ERROR,19,00'), (26, ', WRITE PROTECT ON,18,00'), (29, ', DISK ID MISMATCH,18,00'), (30, ', SYNTAX ERROR,00,00'),
        (51, ',OVERFLOW IN RECORD,00,00'), (52, ', FILE TOO LARGE,00,00'), (60, ', WRITE FILE OPEN,00,00'), (62, ', FILE NOT FOUND,00,00'),
        (65, ', NO BLOCK,19,01'), (66, ', ILLEGAL TRACK OR SECTOR,77,00'), (70, ', NO CHANNEL,00,00'), (72, ', DISK FULL,00,00'),
        (73, ', CBM DOS V3.0 1571,00,00'), (74, ', DRIVE NOT READY,00,00'), (77, ', SELECTED PARTITION ILLEGAL,00,00'))] + ['']
    n = bad = 0
    for m, s in ((machine(), S), (r, R)):
        for say in says:
            for c in range(256):
                got = (bytes([c]) + say[1:].encode() if say else b'') + b'\r'
                if say and c == 13:
                    continue
                at = [0]

                def put(m):
                    m.s.a = got[at[0]]
                    at[0] += 1

                def ok(m):
                    m.s.p &= 0xfe

                def st(m):
                    m.s.a, m.s.p = 0, m.s.p | 2

                def clr(m):                     # (the KERNAL's leaves neither)
                    m.s.a, m.s.x = 0, 3
                m.load(s['stbuf'], b'00, OK,00,00\0'.ljust(40, b'K') if c & 1 else bytes([0xcc] * 40))
                m.call(s['status'], traps={0xffcc: clr, 0xffc6: ok, 0xffcf: put, 0xffb7: st})
                err, num = m.s.p & 1, m.s.mem[s['stnum']]
                digit = 48 <= c < 58
                if not say:                     # (nothing said: no "ok" either)
                    want = err
                elif say[2:6] == ', OK':
                    want = not err and num == 0
                elif digit:
                    want = num == (c - 48) * 16 + int(say[1]) and err == (num >= 0x20)
                else:
                    want = err
                n += 1
                if not want or at[0] != len(got):
                    bad += 1
                    bad < 6 and print('status: %r: number %02x, error %d' % (got, num, err))
    return n, bad


def prmin():
    """seconds as minutes and seconds, to 65,535"""
    m, bad, out = machine(), 0, []
    some = sorted({x + d for x in range(0, 65536, 60) for d in (0, 1, 59)} & set(range(65536)))
    for t in some:
        out.clear()
        m.call(S['prmin'], a=t & 255, x=t >> 8, traps={0xffd2: lambda m: out.append(chr(m.s.a)), S['chrout']: lambda m: out.append(chr(m.s.a))})
        got = ''.join(out).lower()
        if got != '%d min %d s' % divmod(t, 60):
            bad += 1
            bad < 6 and print('prmin: %d: %r' % (t, got))
    return len(some), bad


def dense():
    """a stream longer than a 512 KB REU has room for: not packed there; in a larger one right, and past that place"""
    import test_backup as TB
    prg, _ = dtbuild.program()
    n, bad = 0, 0
    img = TB.dense()
    used = [i for i in range(683) if i not in TB.free(img)]
    p = b''.join(img[256 * i:256 * i + 256] for i in used)[:51200]
    for top in (8, 9):
        at, z, _ = TB.packed(prg, S, p, top)
        n += 1
        if (z is None) != (top == 8) or z and not (37888 < len(z) < 51200 and at + len(z) > 0x80000 and tape.unpack(z, len(p)) == p):
            bad += 1
            print('dense: %d banks: %s' % (top, z and len(z)))
    return n, bad


def packer():
    """the program's packer: as native's with 32 places a match; with 255 as native's model with this program's rule for
    them, byte for byte"""
    import ggnative, test_backup as TB
    from test_model import disk
    prg, _ = dtbuild.program()
    r, n, bad = random.Random(3), 0, 0
    words = [r.randbytes(r.randrange(2, 7)) for _ in range(40)]
    some = [b''.join(r.choice(words) for _ in range(1500))[:4000], bytes(3000) + bytes(range(256)) * 4, disk(0, 35, .02, 3, only=(1, 2, 3))[:5000], bytes((i * i >> 5) & 255 for i in range(4000))]
    # and two whose chains are far longer than 32 places, the best of them far back: short matches; and long ones, where a
    # match of 16 bytes ends the search soon
    few = [bytes(r.choice(b'abcd') for _ in range(30)) for _ in range(24)]
    some += [bytes(r.choice(b'abcd') for _ in range(3000)), b''.join(r.choice(few)[:r.randrange(8, 31)] for _ in range(170))]

    def candidates(data, dist, i, maxl, limit, stats):
        out, best, j, left = [], 1, i, limit
        while dist[j] and left:
            j -= dist[j]
            left -= 1
            k = 2
            while k < maxl and data[j + k] == data[i + k]:
                k += 1
            if k > best:
                best = k
                out.append((k, i - j))
                if k >= maxl:
                    break
                if k >= 16:
                    left = min(left, 31)
        return out
    ggnative.candidates = candidates
    size = {}
    for p in some:
        for d in (32, 255):
            want = ggnative.crunch(p, type('S', (ggnative.P,), {'CHAIN': d}))[0]
            got = TB.packed(prg, S, p, 8, d)[1]
            n += 1
            size[d] = size.get(d, []) + [len(want)]
            k = len(want)                       # (the C64's has the zeros too that the unpacker reads past the end)
            if got[:k] != bytes(want) or any(got[k:]) or len(got) > k + 3:
                bad += 1
                print('packer: %d places: %d bytes, not the %d of the model' % (d, len(got or b''), len(want)))
    assert all(x > y for x, y in zip(size[32][-2:], size[255][-2:])), 'the last two do not need more than 32 places: %s' % size
    return n, bad


def names():
    """a disk's name as an image file's: every character in every place. one the drive takes as it stands (OPEN "name,P,W"): no
    sign with a meaning in it, and "$" (the directory) or "#" (a buffer) not first; what is no trouble is left alone"""
    m, n, bad = machine(), 0, 0
    for k, v in (('leave', 0), ('dkind', 0), ('trks', 35), ('secs', 683)):
        m.load(S[k], v.to_bytes(2 if k == 'secs' else 1, 'little'))
    for at in range(16):
        for c in range(256):
            nm = bytearray(b'ABCDEFGHIJKLMNOP')
            nm[at] = c
            m.load(S['dh_pnam'], nm)
            m.call(S['mkhdr'], traps={S['totsec']: lambda m: None})
            got = m.read(S['dh_file'], 20)
            if c == 0xa0:
                want = bytes(nm[:at]) or b'D'
            else:
                nm[at] = 0x2e if c in b',:*?="@' or at == 0 and c in b'$#' else c
                want = bytes(nm)
            n += 1
            if got[:16] != want.ljust(16, b'\0'):
                bad += 1
                bad < 6 and print('names: %r: %r, not %r' % (bytes(nm), got, want))
    return n, bad


def byhand():
    """the start on machines of every speed: a backup is offered only where the program has the processor at 1 MHz for the tape"""
    n, bad = 0, 0
    for what, kw in (('a C64', {}), ('a C128', {'c128': 1}), ('an Ultimate', {'u64': 1}), *(('%d MHz, set by hand' % k, {'fixed': k}) for k in (2, 3, 4, 8, 20, 48, 64))):
        for at in range(0, 312 * 63, 2801):     # (from anywhere in a frame)
            m = c64sim.Machine(strict=False)
            m.load(0x801, prg[2:])
            for k, v in kw.items():
                setattr(m.s, k, v)
            if 'u64' not in kw:
                m.s.io[0x31] = 255
            m.s.rast = at << 8

            def menu(m):
                raise Done
            try:
                m.call(S['init'], traps={S['menu']: menu, S['rstkey']: lambda m: None})
            except Done:
                pass
            n += 1
            got, want = (by(m, 'reuok'), by(m, 'depth')), (int('fixed' not in kw), 255 if 'u64' in kw or kw.get('fixed', 1) >= 4 else 32)
            if got != want:
                bad += 1
                bad < 9 and print('byhand: %s: backups, places a match: %s, not %s' % (what, got, want))
    return n, bad


def hours():
    """what packing can take: every number of blocks, 342 an hour, rounded up"""
    m, bad = machine(), 0
    for n in range(1, 65536):
        m.load(S['secs'], n.to_bytes(2, 'little'))
        m.call(S['hours'])
        bad += by(m, 'pkh') != n // 342 + 1 or by(m, 'secs', 2) != n
    return 65535, bad


def room():
    """a chunk that would not pack, with as many pulses as one can have, where a side ends: all that goes to tape is one run
    of blocks, each with the next number, and the chunk is all there on one side (in one go, or two if it begins one)"""
    n, bad = 0, 0
    speeds = [(name, *tape.SPEEDS[name]) for name in tape.SPEEDS]
    cases = [(o, z, 0) for o, z in ((.5, 51456), (.77, 51456), (.79, 51456), (1, 51456), (1, 52000), (.77, 9000))] + [(1, 51456, k) for k in (1, 2, 3)] + [(1, 52000, 3)]
    for ones, size, sp in cases:                # (a part that is not packed may be ones from end to end, at any speed)
        for left in (3600, 10):                 # (seconds left on the side: it fits, or it does not)
            r, m, seq, plays = random.Random(size), machine(), 700, []
            p = bytes(sum((r.random() < ones) << b for b in range(8)) for _ in range(size))
            m.reu_load(0, p)
            f = lambda k, v, w=1: m.load(S[k], v.to_bytes(w, 'little'))
            m.load(S['desc'], bytes(32))
            m.load(S['map'], bytes(256))
            for k, v, w in (('ds_at', 0xff00 - size, 2), ('slenz', size, 2), ('sbeg', 0, 3), ('stored', 128, 1), ('cnum', 3, 2), ('seqb', seq - 48, 2), ('last', 0, 1),
                            ('selfx', 0, 1), ('spd', sp, 1), ('spb', 18 * sp, 1), ('spm', speeds[sp][1] - 2, 1), ('side', 90, 1), ('sideu', 5396 - left, 2), ('tid', 0x37, 1), ('newside', 0, 1)):
                f(k, v, w)
            f('turbo', 0)
            m.load(S['sktime'], b'\x60')

            def play(m):
                e = by(m, 'eptr', 3) - 0x10000
                b = m.reu_read(0x10000, e)
                plays.append(b[:b.index(255)])
                m.load(S['sideu'], (by(m, 'sideu', 2) + by(m, 'units', 2) // 240 + 1).to_bytes(2, 'little'))      # (as play does)
                if m.s.mem[0x100 + (m.s.sp + 1 & 255)] == 0xfe:     # (jumped to, as the last thing: back to us)
                    raise Done

            def turn(m):
                raise Turned
            try:
                try:
                    m.call(S['wrchunk'], traps={S['play']: play, S['turn']: turn})
                    raise SystemExit('room: wrchunk did not end with play')
                except Turned:                  # (as side.asm does, once the side's end has been read back)
                    f('sideu', 0, 2)
                    f('newside', 1)
                    m.call(S['wrchunk'], traps={S['play']: play, S['turn']: turn})
            except Done:
                pass
            # (codes to pulses: 18 a speed, in sets of six: pulses of 2, 3 and 4 halves and more)
            h = speeds[sp][2]
            got, sides = [], []
            for b in plays:
                bl = list(tape.Tape([tape.pulse(c % 18 % 6, 2 + c % 18 // 6, h) for c in b]).blocks())
                got += [(x[1] | x[2] << 8, x[6], d) for x, d, _ in bl]
                sides.append(len(bl))
            n += 1
            data = b''.join(d for _, fl, d in got if not fl & tape.SIDE)[32:]        # (after its descriptor)
            want = 1 if left == 3600 else 2
            nums = [seq] * (want == 2) + list(range(seq, seq + len(got) - (want == 2)))      # (the side's end has the chunk's own number)
            if [x[0] for x in got] != nums or data != p or not want <= len(plays) <= 2 * want - 1 or want == 2 and (sides[0] != 1 or not got[0][1] & tape.SIDE):
                bad += 1
                print('room: %s, %d bytes, %.0f%% ones, %d s left: blocks %s in %s turns' % (speeds[sp][0], size, 100 * ones, left, [x[0] for x in got], sides))
    return n, bad


if __name__ == '__main__':
    wrong = 0
    all_ = (imgkind, spt, partsize, pbit, headers, findkind, status, prmin, names, byhand, hours, room, packer, dense)
    want = [f for f in all_ if not sys.argv[1:] or f.__name__ in sys.argv[1:]]
    assert want, 'one of: ' + ' '.join(f.__name__ for f in all_)
    for f in want:
        n, bad = f()
        print('%s: %d cases, %d wrong' % (f.__name__, n, bad))
        wrong += bad + (n == 0)
    sys.exit(1 if wrong else 0)
