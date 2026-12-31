#!/usr/bin/env python3
"""test_read.py: the fast reader (src/fread.asm, src/dread.asm) on VICE's true drives: the backup program reads a whole disk,
and each sector it takes is compared with the disk's; which way each came; what it does with bad sectors, and when a transfer or
the drive goes wrong. (its chunks are not packed: it goes on to the next)

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import argparse, os, random, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import tape, test_backup as TB
from test_model import disk, free

KERNAL = os.environ.get('DT_KERNAL')
D1541 = os.environ.get('DT_1541')           # another ROM for the 1541, to try
FEW = lambda *t: dict(only=t)
CASES = {   # drive, kind, tracks, what is on it, options
    '1541': ('1541', 0, 35, {}, {}),
    '1541-II': ('1542', 0, 35, {}, {'seed': 3}),
    '1570': ('1570', 0, 35, {}, {'seed': 4}),
    '1571, one side': ('1571', 0, 35, {}, {'seed': 5}),
    '1571, two sides': ('1571', 1, 70, {}, {'seed': 6}),
    '1571CR, two sides': ('1573', 1, 70, {}, {'machine': 'x128'}),
    'NTSC': ('1541', 0, 35, {}, {'ntsc': 1}),
    'NTSC, 1571': ('1571', 1, 70, {}, {'ntsc': 1}),
    'C128': ('1541', 0, 35, {}, {'machine': 'x128'}),
    'two drives': ('1541', 0, 35, {}, {'two': '1541'}),
    'two drives, a 1571': ('1571', 0, 35, {}, {'two': '1571'}),
    'unused blocks left': ('1541', 0, 35, FEW(1, 9, 18, 24, 35), {'leave': 1}),
    'unused blocks left, 1571': ('1571', 1, 70, FEW(1, 18, 35, 36, 52, 70), {'leave': 1}),
    'write protected': ('1541', 0, 35, FEW(3, 18), {'ro': 1}),
    # (a D64's codes: 2 no header, 3 no sync, 4 no data block, 5 its sum, 9 the header's, 11 another disk's id)
    'bad sectors': ('1541', 0, 35, FEW(2, 17, 26), {'leave': 1, 'errs': (2, 3, 4)}),
    'bad sectors, 2': ('1541', 0, 35, FEW(3, 20, 35), {'leave': 1, 'errs': (5, 9, 11)}),
    'a code wrong on the way': ('1541', 0, 35, FEW(*range(1, 13)), {'leave': 1, 'spoil': 40, 'slow': 'twice'}),
    'a sector wrong each time': ('1541', 0, 35, FEW(2, 17, 19), {'leave': 1, 'spoil': 9999, 'slow': 1, 'only': (17, 5)}),
    'a header wrong on the way': ('1541', 0, 35, FEW(*range(1, 13)), {'leave': 1, 'head': 30, 'slow': 'twice'}),
    'two codes wrong, the sum right': ('1541', 0, 35, FEW(2, 17, 19), {'leave': 1, 'spoil': 1, 'pair': 1, 'only': (17, 5)}),
    'an edge lost': ('1541', 0, 35, FEW(*range(1, 13)), {'leave': 1, 'edge': 12, 'slow': 'some'}),
    'the C64 stands still at times': ('1541', 0, 35, FEW(*range(1, 13)), {'leave': 1, 'still': 40}),
    'its code never answers': ('1541', 0, 35, FEW(2, 3, 4, 5, 20), {'leave': 1, 'hang': 1, 'slow': 'all', 'tried': 3}),
    'another ROM': ('1541', 0, 35, FEW(2, 30), {'leave': 1, 'rom': 7, 'slow': 'all'}),
    'disk taken out': ('1541', 0, 35, FEW(2, 3, 17, 30), {'leave': 1, 'out': 'disk'}),
    'drive switched off': ('1541', 0, 35, FEW(2, 3, 17, 30), {'leave': 1, 'out': 'drive'}),
    'three tracks bad': ('1541', 0, 35, FEW(2, 3, 4, 5, 20), {'leave': 1, 'id': (3, 4, 5), 'slow': 'those', 'tried': 6}),
    '294 turns a minute': ('1541', 0, 35, {}, {'rpm': 29400}),
    '306 turns a minute': ('1541', 0, 35, {}, {'rpm': 30600}),
}
STARTS = 'starts, 1541', 'starts, 1571'
SECS = .140                                 # (a sector, on a full disk: .135 on 2026-12-25)


def pause(b, at, x=0x40):
    """a tenth of a second in which only the drive runs (x: 1.8 ms each), as with an Ultimate's menu open; then on at the address"""
    b.v.write(0x7e8, bytes([8, 0x48, 0x8a, 0x48, 0xa2, x]) + b'\xa9\0\x38\xe9\1\xd0\xfb\xca\xd0\xf6\x68\xaa\x68\x28\x4c' + at.to_bytes(2, 'little'))
    b.regs(PC=0x7e8)
    b.until(at)


def run(k):
    drive, kind, tracks, on, o = CASES[k]
    t = time.time()
    img = disk(kind, tracks, on.get('fill', 1), o.get('seed', 2), only=on.get('only'), bam=True)
    n, pl = len(img) // 256, tape.places(kind, tracks)
    at = {p: i for i, p in enumerate(pl)}
    if 'pair' in o:                             # (a sector of one byte: two codes that go wrong the same way leave its sum alone)
        i = 256 * at[o['only']]
        img = img[:i + 2] + b'\x37' * 254 + img[i + 256:]
    gone, bad, tail = free(img) if 'leave' in o else set(), {}, b''
    if 'errs' in o:                             # (each kind of bad sector)
        r = random.Random(7)
        bad = {at[x, r.randrange(tape.spt(kind, x))]: e for x, e in zip(on['only'], o['errs'])}
        tail = bytes(bad.get(i, 1) for i in range(n))
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    src = d + '/s.d' + ('64', '71')[kind]
    open(src, 'wb').write(img + tail)
    if 'ro' in o:
        os.chmod(src, 0o444)
    ex = ['-kernal64' if 'machine' in o else '-kernal', KERNAL] if KERNAL else []
    ex += ['-drive8rpm', str(o['rpm'])] if 'rpm' in o else []
    ex += ['-dos1541', D1541] if D1541 else []
    if 'two' in o:
        open(d + '/9.d64', 'wb').write(disk(0, 35, .5, 9))
        ex += ['-drive9type', o['two'], '-9', d + '/9.d64', '-drive9truedrive']
    b = TB.Back(d, src, drive, True, 'ntsc' in o, o.get('machine', 'x64sc'), extra=ex)
    v, s, f = b.v, b.s, TB.dtbuild.program.reader
    byte = lambda a: v.read(a, 1)[0]
    got, slow, wrong, spoilt, hurt, held, chunks = {}, [], [], 0, [], 0, 0
    try:
        begin(b, o)
        ck = lambda a: v.checkpoint(a)
        have, over, kern = ck(s['rdchunk@is']), ck(s['order']), ck(s['rdsec@t'])
        harm = ck(f['frdat']) if {'spoil', 'edge', 'out'} & set(o) else -1
        put = ck(f['frput@s']) if 'hang' in o else -1
        rom = ck(f['frput']) if 'rom' in o else -1
        ids = ck(f['frjob']) if 'id' in o else -1
        head = ck(f['frpkt@is']) if 'head' in o else -1
        more, again = ck(f['frtrk@r']), 0
        rest = {ck(f[x]): f[x] for x in ('frdat', 'frpkt@w', 'frpkt', 'frjob@n', 'frpkt@is')} if 'still' in o else {}
        goes, tried = ck(f['frtrk']) if 'tried' in o else -1, 0
        r, way, asks, presses = random.Random(k), 'fast', -1, 0
        clock = harm < 0 and 'still' not in o
        if clock:
            v.track()
        a0 = None
        while True:
            hit = v.run(timeout=TB.LIMIT)
            if clock:
                a0 = a0 or v.clock()
            if kern in hit:
                way = 'slow'
            if harm in hit and spoilt < o.get('spoil', 0) + o.get('edge', 0) and (o['only'] == (byte(f['ftrk']), byte(f['frsc'])) if 'only' in o else not r.randrange(5)):
                x = f['frh2'] if 'spoil' in o else f['frh1']
                c = ck(x)                       # (at one of the 64 turns of its loop)
                for _ in range(r.randrange(1, 50)):
                    v.run(timeout=20)
                if 'spoil' in o:                # (a code with a bit turned over)
                    y, to = byte(x + 1), byte(x + 1) ^ 1 << r.randrange(5)
                    if 'pair' in o:             # (to one that is none, and once more)
                        to = 0
                    v.write(x + 1, bytes([to]))
                    if 'pair' in o:
                        v.run(timeout=20)
                        assert byte(x + 1) & 31 == y & 31, 'not the same byte'
                        v.write(x + 1, bytes([to]))
                else:                           # (CLK turned over: an edge more, and the next one is none)
                    v.write(0xdd00, bytes([byte(0xdd00) & 0x17 ^ 0x10]))
                v.delete(c)
                spoilt += 1
                hurt.append((byte(f['ftrk']), byte(f['frsc'])))
            if harm in hit and 'out' in o and len(got) > 25 and not hurt:
                hurt.append((byte(f['ftrk']), byte(f['frsc'])))
                b.until(f['frh2'])              # (in the middle of a sector)
                for c in have, over, kern, harm:
                    v.delete(c)
                b.monitor('detach 8') if o['out'] == 'disk' else v.resource('Drive8Type', 0)
                b.until('getin')                # (at the message by now: the machine ran on)
                assert 'THE DRIVE IS OFF, OR HAS NO DISK' in TB.text(v), TB.text(v)
                pc = v.registers()['PC']        # (what the chunk has by now, from the REU)
                for i in range(byte(s['nd'])):
                    p = byte(s['dt'] + i), byte(s['ds'] + i)
                    if p not in got:
                        b.dma(0x91, 0x20000 + 256 * i, 256)
                        got[p] = 1
                        if bytes(v.read(0x5000, 256)) != img[256 * at[p]:256 * at[p] + 256]:
                            wrong.append(p)
                b.regs(PC=pc)
                if o['out'] == 'disk':
                    b.monitor('attach "%s" 8' % src)
                else:
                    v.resource('Drive8Type', 1541)
                    b.monitor('attach "%s" 8' % src)
                    time.sleep(1)               # (it starts)
                v.feed(b'\r')
                have, over, kern, asks = ck(s['rdchunk@is']), ck(s['order']), ck(s['rdsec@t']), ck(s['rdsec@k'])
                way = 'fast'
                continue
            if head in hit and len(hurt) < o['head'] and not r.randrange(5):
                p = byte(f['ftrk']), byte(f['frh'] + 2)     # (as if it were another one that is wanted)
                els = [i for i in range(21) if i != p[1] and byte(f['frst'] + i) == 1]
                if els:
                    v.write(f['frh'] + 2, bytes([r.choice(els)]))
                    hurt.append(p)
                    spoilt += 1
            if asks in hit:                     # (not ready yet)
                presses += 1
                assert presses < 50, TB.text(v)
                v.feed(b'\r')
            if more in hit:
                again += byte(f['frgo']) == 1
            for c in hit:
                if c in rest and spoilt < o['still'] and not r.randrange(20):
                    x = rest.pop(c)
                    v.delete(c)
                    if x == f['frdat']:         # (in the middle of a sector)
                        c = ck(f['frh1'])
                        for _ in range(r.randrange(1, 60)):
                            v.run(timeout=20)
                        v.delete(c)
                        pause(b, f['frh1'])
                    else:
                        pause(b, x)
                    rest[ck(x)] = x
                    spoilt += 1
                    break
            if goes in hit:
                tried += 1
            if ids in hit and byte(s['wk']) in o['id'] and byte(f['frgo']) == 2:     # (as if all its headers were another disk's)
                v.write(f['frid'], bytes([byte(f['frid']) ^ 1]))
            if put in hit:
                v.write(f['rdcode'], b'\xa9\1\x4c\x69\xf9')
            if rom in hit:
                x = f['fsig'] + o['rom']
                v.write(x, bytes([byte(x) ^ 1]))
                v.delete(rom)
                rom = -1
            if have in hit:
                p = tuple(v.read(s['wk'], 2))
                held += p in got                # (the one a chunk had no room for is the next one's first)
                x = bytes(v.read(s['secbuf'], 256))
                got[p] = got.get(p, 0) + 1
                if x != (bytes(256) if at[p] in bad else img[256 * at[p]:256 * at[p] + 256]):
                    wrong.append(p)
                if way == 'slow' and got[p] == 1:
                    slow.append(p)
                way = 'fast'
            if over in hit:
                chunks += 1
                v.write(0x5000, r.randbytes(0x5400))    # (the packer's tables)
                if byte(s['last']):
                    break
                b.regs(PC=s['mainr'], SP=v.registers()['SP'] + 2)
        secs = (v.clock() - a0) / (1022730 if 'ntsc' in o else 985248) if clock else 0
        took = '%.1f s of the C64\'s time' % secs if clock else 'faults'
        nbad = int.from_bytes(v.read(s['nbad'], 2), 'little')
        v.legs = False
    finally:
        b.close()
    want = {p for i, p in enumerate(pl) if i not in gone}
    miss = want ^ set(got)
    if o.get('slow') == 'twice':                # (those spoilt in both goes, and no others)
        o = dict(o, slow=len({p for p in hurt if hurt.count(p) > 1} & set(slow)))
    if o.get('slow') == 'those':
        o = dict(o, slow=len([p for p in got if p[0] in o['id']]))
    limit = len(got) if o.get('slow') == 'all' else len(slow) if o.get('slow') == 'some' else o.get('slow', len(bad))
    ok = not wrong and not miss and held <= chunks - 1 and nbad == len(bad) and len(slow) == limit and {at[p] for p in slow} >= set(bad)
    ok = ok and spoilt >= min(1, o.get('spoil', 0) + o.get('edge', 0) + o.get('head', 0) + o.get('still', 0)) and ('out' not in o or hurt)
    ok = ok and tried == o.get('tried', 0)      # (tracks it was tried on)
    clean = not {'errs', 'spoil', 'head', 'edge', 'hang', 'rom', 'id', 'out'} & set(o)
    if clean and again:
        ok, k = False, k + ', %d second goes' % again
    if clean and clock and len(got) >= 683 and secs > SECS * len(got):
        ok, k = False, k + ', slow'
    return '%-26s %d sectors compared, %d differ, %d missed; %d by the KERNAL, %d unreadable%s; %s, %.0f s here' % (
        k, len(got), len(wrong), len(miss), len(slow), nbad, ', %d spoilt' % spoilt if spoilt else '', took, time.time() - t), ok, 'by the KERNAL: %s\nwrong: %s\nmissed: %s\ntried on %d tracks' % (slow[:20], wrong[:20], sorted(miss)[:20], tried)


def starts(k, n=40):
    """a track that is gone on with (a chunk's start: the head is there, so the drive's job may start at once), from a snapshot,
    after many delays: the C64 is to see each start, and to get the first sector"""
    typ, t = k.split()[-1], time.time()
    d = tempfile.mkdtemp(prefix='dt-', dir=os.environ.get('DT_TMP'))
    kind = int(typ == '1571')
    src = d + '/s.d' + ('64', '71')[kind]
    open(src, 'wb').write(disk(kind, (35, 70)[kind], 1, 2, only=range(1, 13), bam=True))
    b = TB.Back(d, src, typ, True)
    v, s, f, r, missed = b.v, b.s, TB.dtbuild.program.reader, random.Random(k), 0
    try:
        begin(b, {'leave': 1})
        b.until('order')
        b.regs(PC=s['mainr'], SP=v.registers()['SP'] + 2)
        b.until(f['fjob'])
        v.snapshot(d + '/s.vsf')
        for i in range(n):
            if i:
                v.restore(d + '/s.vsf')
            v.write(0x7e8, bytes([0xa2, r.randrange(1, 256), 0xa0, r.randrange(1, 24), 0xca, 0xd0, 0xfd, 0x88, 0xd0, 0xfa, 0x4c]) + f['fjob'].to_bytes(2, 'little'))
            v.setpc(0x7e8)
            missed += b.until(f['frpkt@is'], f['frjob@x'], timeout=60) != f['frpkt@is']
    finally:
        b.close()
    return '%-26s %d starts with the head there already, %d missed, %.0f s here' % (k, n, missed, time.time() - t), not missed, ''


def begin(b, o):
    """to where the backup begins to read"""
    b.key('\x85')
    b.line('')
    b.key('Y' if 'leave' in o else 'N')
    b.key('N')
    b.key('4')
    b.key('Y')
    b.line('0')
    b.line('')
    b.space()
    b.until('rdchunk')


def job(k):
    try:
        return starts(k) if k in STARTS else run(k)
    except Exception as e:
        return '%-26s %s: %s' % (k, type(e).__name__, e), False, ''


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('names', nargs='*', help='; '.join([*CASES, *STARTS]))
    ap.add_argument('-j', type=int, default=12)
    a = ap.parse_args()
    names, bad = [k for k in [*CASES, *STARTS] if not a.names or k in a.names], 0
    with ProcessPoolExecutor(a.j) as p:
        for s, ok, said in p.map(job, names):
            print(s, 'ok' if ok else 'WRONG\n' + said, flush=True)
            bad += not ok
    sys.exit('%d wrong of %d' % (bad, len(names)) if bad or not names else 0)
