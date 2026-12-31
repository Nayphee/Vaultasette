#!/usr/bin/env python3
"""dtbuild.py: Vaultasette's programs from src/

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, '..', '..', 'tools'), os.path.join(HERE, '..', '..', 'native', 'tools')]
import gg6502, tape
SRC, OUT = os.path.join(HERE, '..', 'src'), os.path.join(HERE, '..', 'build')


def scr(t):
    """screen codes, for the set with small letters"""
    return [ord(c) - 96 if 'a' <= c <= 'z' else ord(c) if 'A' <= c <= 'Z' else ord(c) - 64 if '@' <= c <= '_' else ord(c) for c in t]


def runs(b):
    """four or more of the same: $fe, how many, the code"""
    out = []
    for m in re.finditer(rb'(?s)(.)\1*', bytes(b)):
        n = len(m.group(0))
        out += [254, n, m.group(1)[0]] if n > 3 else list(m.group(0))
    return out


def small(src):
    """the messages' (text "...") letters, small and capital, to petscii's"""
    return re.sub(r'(?m)^(\w*\s+text )"([^"]*)"', lambda m: '%s"%s"' % (m.group(1), m.group(2).swapcase()), src)


def texts(src):
    """at row,column,"text": its place, its screen codes, $ff. done: the end. petsc "text": petscii,
    screen "text": screen codes, codes "text": those and $ff
    at row,column,"text",colour: the colour in the place's top four bits; r after it: reversed.
    {5d}: that screen code, {43*22}: so many of it, {>38}: spaces to that column"""
    out = []
    for l in src.split('\n'):
        m = re.match(r'(\w*)\s+at (\d+),(\d+),"([^"]*)"(?:,(\d+)(r?))?\s*$', l)
        p = re.match(r'(\w*)\s+(petsc|codes|screen) "([^"]*)"\s*$', l)
        if m:
            a = 0x400 + 40 * int(m.group(2)) + int(m.group(3)) + (int(m.group(5) or 0) << 12)
            b = []
            for t in re.findall(r'\{[^}]*\}|[^{]+', m.group(4)):
                if t[:2] == '{>':
                    b += [32] * (int(t[2:-1]) + 1 - int(m.group(3)) - len(b))
                    continue
                g = re.match(r'\{(\w\w)(?:\*(\d+))?\}', t)
                b += [int(g.group(1), 16)] * int(g.group(2) or 1) if g else scr(t)
            b = [x | 0x80 for x in b] if m.group(6) else list(b)
            assert int(m.group(3)) + len(b) <= 40 and not {254, 255} & set(b), l
            b = runs(b)
            l = '%s\n        word %d\n' % (m.group(1), a) + '        byte ' + ','.join(map(str, b + [255]))
        elif p:
            b = [ord(c) for c in p.group(3)] if p.group(2) == 'petsc' else scr(p.group(3)) + [255] * (p.group(2) == 'codes')
            l = '%s\n        byte ' % p.group(1) + ','.join(map(str, b))
        elif re.match(r'\s+done\s*$', l):
            l = '        word 0'
        out.append(l)
    # word a,b: low byte first
    return re.sub(r'(?m)^(\w*\s+)word ([^;\n]+)', lambda m: m.group(1) + 'byte ' + ','.join(
        '<%s,>%s' % (x.strip(), x.strip()) for x in m.group(2).split(',')), '\n'.join(out))


def read(*f):
    return '\n'.join(open(os.path.join(SRC, x)).read() for x in f)


def defined(src):
    """the global names a source defines, in order"""
    return [m.group(1).lower() for m in re.finditer(r'(?m)^([A-Za-z]\w*)', src)]


def assemble(src):
    seen, twice = set(), set()                  # (gg6502 takes the last of two equates in some places
    for n in defined(src):                      # and the first in others, and says nothing)
        (twice if n in seen else seen).add(n)
    if twice:
        sys.exit('build: defined twice: ' + ', '.join(sorted(twice)))
    try:
        return gg6502.assemble(src)
    except gg6502.AsmError as e:
        m = re.match(r'line (\d+)', str(e))
        ls = src.split('\n')
        k = int(m.group(1)) if m else 1
        lab = next((ls[i] for i in range(k - 1, -1, -1) if re.match(r'[A-Za-z]\w*(?!\s*=)\b', ls[i])), '')
        sys.exit('build: %s\n  %s\n  in %s' % (e, ls[k - 1], lab.split()[0] if lab else '?'))


def decoder():
    r = subprocess.run([sys.executable, os.path.join(HERE, '..', '..', 'tools', 'ggasm.py'), '--zp', '$55', '--work', '$2c00', '--delta'],
                       capture_output=True, text=True, check=True).stdout
    r = '\n'.join(l for l in r.split('\n') if not re.match(r'\*\s*=\s*\$', l))
    # its own names out of the way of the program's: all but its entry
    names = {n for n in defined(r) if not n.startswith('ggunpack')}
    return '\n'.join(re.sub(r'(?<![\w@$#])([A-Za-z]\w*)|(?<=#)([A-Za-z]\w*)', lambda m: 'gg_' + m.group(0) if m.group(0).lower() in names else m.group(0),
                            l.split(';')[0]) for l in r.split('\n'))


def drive():
    """the fast writer's code for the drive (from $0500)"""
    sums = '\n'.join('''u%d      bvc u%d
        rol a
        eor rbyte
        tax
        adc s2
        sta s2
        txa
        clv''' % (i, i) for i in range(5))
    prg, s = assemble(read('drive.asm').replace(';bits', recbits()).replace(';sums', sums))
    assert len(prg) - 2 <= 512, 'the drive\'s code is %d bytes' % (len(prg) - 2)
    drive.syms = s
    return prg[2:] + bytes(-(len(prg) - 2) % 32)


def recbits():
    """two bits from the C64, in both drive programs"""
    return '\n'.join('''r%d      lda dport
        bmi rab
        lsr a
        and #2
        %s r%d
        rol bt''' % (i, 'bne' if i & 1 else 'beq', i) for i in range(2))


def cut(src, a, b):
    """from the global label a to before b"""
    at = [re.search(r'(?m)^%s\b(?!\s*=)' % x, src).start() for x in (a, b)]
    assert at[0] < at[1], (a, b)
    return src[at[0]:at[1]]


def dread():
    """the fast reader's code for the drive (from $0500). it takes what the C64 sends, and finds a sync, as the writer's does"""
    # a page of the sector, from y: a bit each time that CLK goes down or up. the 1 that comes in behind a byte is its end
    send = '\n'.join('''q%(k)da     lda $0%(k)d00,y
        sec
        rol a
        sta bt
        lda #4
q%(k)db     ldx #0
        bcc q%(k)dc
        ldx #2
q%(k)dc     bit dport
        bmi abort
        beq q%(k)dc
        stx dport
        ldx #0
        asl bt
        bcc q%(k)dd
        ldx #2
q%(k)dd     bit dport
        bmi abort
        bne q%(k)dd
        stx dport
        asl bt
        bne q%(k)db
        iny
        bne q%(k)da''' % {'k': k} for k in (3, 4))
    w = read('drive.asm')
    prg, s = assemble(read('dread.asm').replace(';send', send).replace(';recv', cut(w, 'rab', 'write').replace(';bits', recbits())).replace(';sync', cut(w, 'sync', 'vfy')))
    assert len(prg) - 2 <= s['want'] - 0x500, 'the drive\'s reader is %d bytes' % (len(prg) - 2)
    dread.syms = s
    return prg[2:] + bytes(-(len(prg) - 2) % 32)


# the C64's cycles from an edge to the bit it asks for; from edge to edge at least; and where the drive takes its next byte
EDGE, NEXT, BYTE = 24, 28, 48


def rloop():
    """the fast reader's 40 bits, four bytes: an edge of CLK, then what there is to do while the drive answers, then the bit. a code's
    bits go straight into the address its nibble is read from. bytes 0 to 2 are finished under the next one's bits, the last at the end"""
    acc = lambda v, a: (['lda ' + v, 'ora ' + a, 'sta ' + a], 9)
    work = {}
    for n in range(4):
        at = 10 * n
        work[at + 5] = ['frh%d    lda frhi' % n, 'sta frv'], 7
        work[at + 6] = acc('frv', 'frbh')
        k = (n + 3) % 4
        work[at + 7] = ['lda fro%d+1' % k, 'clc', 'adc #4', 'sta fro%d+1' % k], 12
        if n < 3:
            work[at + 10] = ['frl%d    lda frlo' % n, 'sta frw'], 7
            work[at + 11] = acc('frw', 'frbl')
            work[at + 12] = ['lda frw', 'ora frv', 'sta frv'], 9
            work[at + 13] = ['lda frv', 'fro%d    sta frc' % n], 7
            work[at + 14] = ['lda frv', 'eor frck', 'sta frck'], 9

    def pad(k):
        assert k >= 0 and k != 1, k
        return ['bit frck'] * (k & 1) + ['nop'] * ((k - 3 * (k & 1)) // 2)
    out = ['frlp']
    for i in range(40):
        edge, first = ['stx $dd00', 'sty $dd00'][i & 1], (74 + i) % 8 == 0      # (74 bits come before: a byte of the drive's begins?)
        shift = ['asl a', 'rol fr%s%d+1' % ('hl'[(i - 1) % 10 > 4], (i - 1) // 10)] if i else []
        todo, k = work.get(i, ([], 0))
        out += shift + pad(BYTE - NEXT - 8) + [edge] if first else [edge] + shift
        out += todo + pad(EDGE - 4 - k - (0 if first or not i else 8)) + ['lda $dd00']
    out += ['asl a', 'rol frl3+1', 'frl3    lda frlo', 'sta frw', 'ora frbl', 'sta frbl', 'lda frw', 'ora frv', 'fro3    sta frc', 'eor frck', 'sta frck',
            'dec fcnt', 'beq frlx', 'jmp frlp', 'frlx    rts']
    return '\n'.join(l if re.match('fr(lp|lx|[hlo]\\d) ?', l) else '        ' + l for l in out)


def reader(m):
    """the fast reader for the C64 (at $ad00: not where the packer or anything else goes), and what is done at a side's end
    (side.asm), for the program with the names m"""
    import build as B
    d, w = dread(), read('fast.asm')
    own = pieces(w)
    code = [0] * 32
    for i, c in enumerate(GCR):
        code[c] = i
    code = [i if c in GCR else 255 for c, i in enumerate(code)]
    names = ('lba wk dkind pcur leave unused spt secbuf p0 p1 k_1571 t0 t1 xc xr xl reu stash fetch cnum clba nbad side sideu sidet seqb tid held last isimg'
             ' newside menu mainr mainw maind mvout dogo cbj moveit mvo mvx mover vpar sideov blob blobimg rmode pgdeck pgwork askat print prdec waitrec'
             ' clall opencmd status opimg rdsec nodrv').split() + ['vstart']
    prg, s = assemble(''.join('%s = %d\n' % (k, m[k]) for k in names) + texts(read('fread.asm')).replace(';loop', rloop()) + '\n'
                      + '\n'.join(own[k] for k in 'fjob frdy fsend frel fgcr memw memwr memrd fmw fmr fsig fjt fje ftrk'.split())
                      + '\nfrdec\n        byte %s\nrdend = %d\nrdcode\n' % (','.join(map(str, code)), 0x500 + len(d))
                      + '\n'.join('        byte ' + ','.join(map(str, d[i:i + 16])) for i in range(0, len(d), 16)) + '\n'
                      + texts(B.texts(small(read('side.asm')))) + '\nfrend\n')
    assert prg[:2] == b'\0\xad' and s['frend'] <= s['frwant'], 'the fast reader and side.asm reach $%04x' % s['frend']
    assert [s[k] for k in FIXED] == [m[k] for k in FIXED]
    return prg[2:] + bytes(-(len(prg) - 2) % 256), s


FIXED = {'frsec': 0, 'frnew': 3, 'frkrn': 6, 'skeep': 7, 'sktime': 10, 'sendck': 13, 'turn': 16, 'sfirst': 19, 'sidn': 21}  # (from $ad00)


def verify(vpar):
    """what reads a side's end back (vfy.asm), in place of the restorer's start: (from $2c00, to a page's end; its symbols)"""
    s = restorer()[1]
    names = ('nmi stuck anyid anyd ready paused id dh_mag dhseq byex askset mkcrc cls m_title print scron chunk chseq askplay qtime ev loadon lerr quiet dptr minpg'
             ' f_chunk pause m_check sound back gbk getkey clrmsg dec2 t0 t1 p0').split()
    prg, v = assemble('vpar = %d\n' % vpar + ''.join('%s = %d\n' % (k, s[k]) for k in names) + texts(read('vfy.asm')))
    assert prg[:2] == b'\0\x2c' and v['vend'] <= 0x3100 and all(v['vplace'] >> 8 == v['vplace'] + 7 >> 8 for _ in '1'), 'vfy.asm reaches $%04x' % v['vend']
    return prg[2:] + bytes(-(len(prg) - 2) % 256), v


GCR = 0x0a, 0x0b, 0x12, 0x13, 0x0e, 0x0f, 0x16, 0x17, 0x09, 0x19, 0x1a, 0x1b, 0x0d, 0x1d, 0x1e, 0x15


_rest = None


def restorer():
    """(the image from $0800, to a page's end; its symbols; the core's pages; what goes to $2b00 for its start)"""
    global _rest
    if _rest is None:
        d = drive()
        prg, s = assemble(read('abi.asm') + '\n*=$0800\n' + texts(read('core.asm', 'restore.asm', 'kind.asm', 'part.asm', 'fast.asm')) + '\n' + decoder()
                          + '\ndrvend = %d\ndrvcode\n' % (0x500 + len(d)) + '\n'.join('        byte ' + ','.join(map(str, d[i:i + 16])) for i in range(0, len(d), 16)) + '\nimgend\n*=$2b00\n' + texts(read('setup.asm')) + '\noverend\n')
        im, over = prg[2:2 + s['imgend'] - 0x800], prg[2 + 0x2300:]
        assert s['setup'] == s['startup'] == 0x2b00 and s['overend'] <= s['pay'] + 256, 'the start reaches $%04x' % s['overend']
        assert im[s['memrs'] - 0x800:][:3] == bytes([0x99]) + s['fres'].to_bytes(2, 'little'), 'memrs: $%04x' % s['memrd@c']
        over += bytes(-len(over) % 256)
        assert prg[:2] == b'\0\x08' and s['imgend'] <= s['dhdr'], 'the restorer reaches $%04x' % s['imgend']
        for t in ('ctab', 'ptab'):
            assert s[t] >> 8 == s[t] + 21 >> 8, '%s crosses a page' % t
        for t in ('nbt', 'npt'):                 # (their reads must not cost a cycle more)
            assert s[t] - 8 >> 8 == s[t] + 23 >> 8, '%s crosses a page' % t
        im += bytes(-len(im) % 256)
        _rest = im, s, (s['coreend'] - 0x800 + 255) >> 8, over
    return _rest


def boot(speed='normal', name=b'DISK BACKUP'):
    """a self-extracting tape's first parts"""
    im, s, pages, over = restorer()
    src = lambda lo: 'core = $0800\ns1lo = %d\ns1pages = %d\n' % (lo, pages) + texts(read('stage1.asm'))
    prg, y = assemble(src(0x2a8))
    lo = 0x300 - (y['s1low'] - 0x2a8)
    prg, y = assemble(src(lo))
    assert y['s1low'] == 0x300 and y['s1end'] <= 0x3fc, 'stage 1 reaches $%04x' % y['s1end']
    b = prg[2:]
    data, spare = b[:0x304 - lo], b[0x351 - lo:]
    hd = bytes([3, lo & 255, lo >> 8, 0x04, 0x03]) + name[:16].ljust(16) + spare
    return {'header': hd.ljust(192, b' '), 'data': data, 'core': im[:256 * pages], 'rest': im[256 * pages:], 'over': over, 'syms': s, 's1': y}


# ---- the backup program
def pieces(f):
    """native/src's f, or a text, cut at its global labels: {label: its text}"""
    out, cur = {}, None
    for l in (f if '\n' in f else open(os.path.join(HERE, '..', '..', 'native', 'src', f)).read()).split('\n'):
        m = re.match(r'([A-Za-z]\w*)\b', l)
        if m:
            cur = m.group(1)
            out[cur] = []
        if cur and not l.startswith(';'):
            out[cur].append(l)
    return {k: '\n'.join(v) for k, v in out.items()}


FROM_UI = ('chrin chrout setlfs setnam open close chkin chkout clrchn readst clall setnmi nonmi tick greys hide show border'
           ' prdec input getdec shown grey inlen').split()
ONCE = 'findfast findcard quicker meas reutest'.split()     # (turbo.asm's that run at the start only)


def some(f, names, **more):
    """those of native's f, one after another (more: lines after one of them). a piece that runs on into the next one there
    (no rts, jmp or data at its end) has to be followed by that one here too"""
    p = pieces(f)
    if 'tick' in p:                             # (the motor stays off while it packs)
        p['tick'], n = re.subn(r'^tick(?=\s)', 'tick    jsr motoff\n    ', p['tick'])
        assert n == 1
    for k, l in more.items():
        p[k] += '\n        ' + l
    order = list(p)
    for k, after in zip(names, names[1:] + [None]):
        last = [l.split(';')[0].rstrip() for l in p[k].split('\n') if l.split(';')[0].strip()][-1]
        ends = re.search(r'(?i)(^|\s)(rts|rti|jmp|byte|word|text)\b|=', last)
        assert ends or order[order.index(k) + 1] == after, '%s runs on into %s, not %s: %s' % (k, after, order[order.index(k) + 1], last)
    return '\n'.join(p[k] for k in names)


def engine(B):
    """native's packer, but that its stream may be longer in a larger REU (init.asm's more), and with a search of our own
    (walk.asm): it looks at as many places as depth says (more on a fast machine), though at no more than 32 once it has a
    match of 16 bytes: with 255, 1.15% less on tape than with 32 (without that end: 1.17%, in up to three times the time)"""
    s = B.source(B.ENGINE)
    a, b = re.search(r'(?m)^walk\s', s).start(), re.search(r'(?m)^mhand\s', s).start()
    s = s[:a] + read('walk.asm') + s[b:]
    for a, b in ((r'(?m)^(\s+lda outp\+2\n\s+cmp) #8\b', r'\1 reutop'),
                 (r'(?m)^(dhand\s+lda) jl\b(.*\n\s+sta rreu\n\s+lda) jh\b', r'\1 dist\2 dist+1'),
                 # (mkdist: the place before, + 1, as the pairs' table has it, not how far back it is; two bytes further on)
                 (r'(?m)^(\s+lda dist)\n\s+ora dist\+1\n\s+beq @put.*\n\s+lda jl\n\s+sec\n\s+sbc dist\n\s+pha\n\s+lda jh\n\s+sbc dist\+1\n\s+tax\n\s+pla\n(\s+jmp @two)$', r'\1\n        ldx dist+1\n\2'),
                 (r'(?m)^(\s+lda dbank\n\s+adc #0\n\s+ldx #2\n\s+jsr setreu)$', r'\1\n        lda #2\n        sta rreu')):
        s, n = re.subn(a, b, s)
        assert n == 1, (a, n)
    return s


def engdefs(B):
    """native's names; jl and jh, where the search fetches a place to, lie before t0 and t1 here"""
    s = B.source(['defs.asm'])
    for k, a, b in ('jl', '34', '3b'), ('jh', '35', '3c'), ('dist', '3b', '34'):
        s, n = re.subn(r'(?m)^(%s\s+= \$)%s\b' % (k, a), r'\g<1>' + b, s)
        assert n == 1, k
    return s


def once():
    """what runs at the start only. its REU commands go by way of rgo: a C128's patched ones (dmapatch) are written to all
    through the packing, when something else lies here"""
    s = '\n'.join([read('init.asm'), some('turbo.asm', ONCE, findfast='jmp slow'), some('ui.asm', ['findreu'])])
    s, n = re.subn(r'(?m)^(\s+)sta rcmd[^\n]*\n\s+bit \$d020[^\n]*', r'\1jsr rgo', s)
    assert n == 9 and 'rcmd' not in re.sub(';.*', '', s), 'an REU command at the start: %d' % n
    return s


def pulse_tables():
    """ta, tb, wt: the halves' delays and the length by code (writer.asm)"""
    # (a set its speed never uses is left as its m = 4 one)
    t = [tape.pulse(k, m if m == tape.SPEEDS[s][0] else 4, tape.SPEEDS[s][1]) for s in ('safe', 'normal', 'fast', 'turbo') for m in (2, 3, 4) for k in range(6)]
    t += [tape.pulse(k, m, tape.SHOW[1]) for m in (2, 3, 4) for k in range(6)] + [tape.ROM[x] for x in 'SML']
    a, b = [], []
    for x in t:
        n = round((x - 68) / 5)
        h = round((x / 2 - 6) / 5)
        a.append(h)
        b.append(n - h)
    assert min(a + b) >= 1 and max(a + b) < 256
    return t, a, b, [round(x / 16) for x in t]


def program():
    """(the .prg, its symbols)"""
    import build as B
    im, r, pages, over = restorer()
    assert pages == im[r['minpg'] - 0x800] - 8, 'core.asm: minpg'
    bt = boot()
    blob = bt['header'] + bt['data'] + im
    head = len(bt['header']) + len(bt['data'])
    rows = lambda name, v: name + '\n' + '\n'.join('        byte ' + ','.join(map(str, v[i:i + 16])) for i in range(0, len(v), 16)) + '\n'
    vf, program.verify = verify(0xcff0)
    abi = read('abi.asm')
    moved = {'dhdr': '$ca80', 'desc': '$cac0'}
    drop = 'core crchi crclo startup ibuf ot os inv secbuf ggwork pay buftop'.split()
    out = []
    for l in abi.split('\n'):
        l = re.sub(r'(?<== )(ggwork|crclo|crchi)\b', r'r_\1', l)
        m = re.match(r'(\w+)\s*=\s*([^;]*)', l)
        if m and m.group(1) in moved:
            out += ['r_' + l, '%s = %s' % (m.group(1), moved[m.group(1)])]
        else:
            out.append('r_' + l if m and m.group(1) in drop else l)
    t, ta, tb, wt = pulse_tables()
    pilots = {k: [round(c / (4 * tape.SPEEDS[k][1] + 8)) for c in (tape.GAP, 5 * tape.GAP)] for k in ('safe', 'normal', 'fast', 'turbo')}
    show = round(tape.GAP / (4 * tape.SHOW[1] + 8))
    g, big = [v[0] for v in pilots.values()], [v[1] for v in pilots.values()]
    src = (engdefs(B) + '\n' + '\n'.join(out)
           + '\nblobimg = %d\nblobdat = %d\ncorepg = %d\nimgpg = %d\nblobpg = %d\novpg = %d\nrmode = %d\nrstart = %d\nbyex = %d\nbye2 = %d\naskset = %d\n%s\nfrpg = {frpg}\nvfpg = %d\nvstart = $2c00\nc_show = 72\nc_rom = 90\n' % (
               head, len(bt['data']), pages, len(im) >> 8, (len(blob) + 255) >> 8, len(over) >> 8, r['rmode'], r['rstart'], r['byex'], r['bye2'], r['askset'],
               '\n'.join('%s = %d' % (k, 0xad00 + v) for k, v in FIXED.items()), len(vf) >> 8)
           + '*=$0801\n        byte $0b,$08,$0a,$00,$9e,$32,$30,$36,$31,$00,$00,$00\n'
           + texts(B.texts(small(read('backup.asm', 'look.asm', 'read.asm', 'kind.asm', 'part.asm', 'writer.asm')).replace(';%page', '{pad}') + rows('ta', ta) + rows('tb', tb) + rows('wt', wt)
                           + rows('gapl', [x & 255 for x in g + [show]]) + rows('gaph', [x >> 8 for x in g + [show]]) + rows('bigl', [x & 255 for x in big]) + rows('bigh', [x >> 8 for x in big])
                           + rows('sp_base', [0, 18, 36, 54]) + rows('sp_m', [tape.SPEEDS[k][0] - 2 for k in pilots])
                           + some('ui.asm', FROM_UI, tick='jmp progress')      # (there it runs on into its own progress: ours is in look.asm)
                           + '\n' + some('turbo.asm', [k for k in pieces('turbo.asm') if k not in ONCE]) + '\n' + engine(B))) + '\n' + B.costs())
    n = len(re.findall(r'(?m)^\s+sta rcmd[^\n]*\n\s+bit \$d020', src))
    assert n == len(re.findall(r'(?m)^[^;\n]*st[axy] (?:rcmd|\$df01)', src)), 'an REU command without its I/O read'
    tab = lambda at, rd=b'': 'dma_n = %d\ndmal byte %s\ndmah byte %s\ncodeend\n' % (n, ','.join('<%d' % a for a in at), ','.join('>%d' % a for a in at)) + texts(B.texts(small(once()))) + '\n' + rows('blobin', blob + bytes(-len(blob) % 256) + over + rd + vf) + 'progend\n'
    pad = lambda k: '        byte ' + ','.join(['0'] * k) if k else ''
    _, s = assemble(src.replace('{pad}', '').replace('{frpg}', '1') + tab([0] * n))
    assert s['t0'] == s['jl'] + 2 == s['jh'] + 1 and s['t1'] == s['t0'] + 1, 'the search needs t0 behind jh'
    p = pad(-s['loop0'] % 256)
    src = src.replace('{pad}', p)
    prg, s = assemble(src.replace('{frpg}', '1') + tab([0] * n))
    code = prg[2:s['codeend'] - 0x801 + 2]
    at = [0x801 + m.start() for m in re.finditer(re.escape(bytes([0x8d, 1, 0xdf, 0x2c, 0x20, 0xd0])), code) if 0x801 + m.start() != s['dmaplain']]
    assert len(at) == n, (len(at), n)
    rd, f = reader(s)
    prg, s = assemble(src.replace('{frpg}', str(len(rd) >> 8)) + tab(at, rd))
    assert reader(s)[0] == rd and s['over'] + len(over) == f['frsec'] and len(over) & 255 == 0
    program.reader = f
    assert s['vpar'] == 0xcff0 and s['goback'] - s['moveit'] <= s['vpar'] - s['mover'], 'the mover reaches vpar'
    assert s['sideov'] + len(vf) <= s['blob'] and s['vkeep'] + len(vf) <= s['oldzp']
    assert s['loop0'] & 255 == 0 and s['tb'] + 93 <= s['loop0'] + 256, 'the timed loop crosses a page'
    assert s['codeend'] <= 0x5000, 'the program reaches $%04x' % s['codeend']
    assert s['blob'] + len(blob) <= 0xff00, 'the restorer is too big'
    assert s['gbend'] - s['goback'] <= 192 and s['gbend'] - s['moveit'] < 0x1000 and s['gbk'] >= 0x800 + len(im) and (s['gbend'] <= s['gbk'] or s['goback'] >= s['gbk'] + 192), 'the way back does not fit'
    assert s['goback'] - s['moveit'] <= 256 and s['gbye'] - s['gbf'] <= 128, 'the mover is too big'
    return prg, s


def notes():
    """the notes program, from notes.asm and the pages in notes.txt"""
    pages, rows, wide, tit = [], 17, 38, 21
    for l in read('notes.txt').split('\n'):
        if l.startswith('= '):
            pages.append((l[2:], []))
        elif l and not pages:
            assert l[0] == ';', l
        elif pages:
            pages[-1][1].append(l)
    while pages[-1][1][-1] == '':               # (the file's last line end)
        pages[-1][1].pop()
    out = 'pages = %d\n' % len(pages)
    line = lambda v: '        byte ' + ','.join(map(str, v)) + '\n'
    text = ''
    for i, (t, ls) in enumerate(pages):
        assert len(t) <= tit - 2 and len(ls) <= rows, '%s: %d letters, %d lines' % (t, len(t), len(ls))
        ls += [''] * (rows - len(ls))
        text += 'pg%d\n' % i + line(c | 0x80 for c in scr(t.rjust(tit))) + line({'#': 1, '!': 7}.get(l[:1], 15) for l in ls)
        for l in ls:
            l = l[1:] if l[:1] in ('#', '!') else l
            assert len(l) <= wide and all(' ' <= c <= 'z' for c in l), 'notes.txt: %d letters: %s' % (len(l), l)
            text += line(scr(l.ljust(wide)))
    body = read('notes.asm') + 'name\n' + line(scr('Vaultasette notes')) + 'keys\n' + line(scr(' SPACE next  - back  C contents  Q quit '))
    prg, s = assemble(out + body + 'tab\n' + ''.join('        byte <pg%d,>pg%d\n' % (i, i) for i in range(len(pages))) + text)
    return prg, s, pages


def labels(path, s):
    with open(path, 'w') as fh:
        for k, v in sorted(s.items(), key=lambda t: t[1]):
            if '@' not in k:
                fh.write('al C:%04x .%s\n' % (v & 0xffff, k))


if __name__ == '__main__':
    im, s, pages, over = restorer()
    b = boot()
    print('restorer: %d bytes to $%04x, its start to $%04x (core %d, %d pages); stage 1 to $%04x, data %d' % (
        s['imgend'] - 0x800, s['imgend'], s['overend'], s['coreend'] - 0x800, pages, b['s1']['s1end'], len(b['data'])))
    os.makedirs(OUT, exist_ok=True)
    labels(os.path.join(OUT, 'restore.lbl'), s)
    prg, s = program()
    open(os.path.join(OUT, 'vaultasette.prg'), 'wb').write(prg)
    labels(os.path.join(OUT, 'vaultasette.lbl'), s)
    f = program.reader
    labels(os.path.join(OUT, 'reader.lbl'), f)
    n, y, pages = notes()
    open(os.path.join(OUT, 'notes.prg'), 'wb').write(n)
    print('notes.prg: %d bytes, %d pages' % (len(n), len(pages)))
    v = program.verify
    labels(os.path.join(OUT, 'verify.lbl'), v)
    print('side.asm to $%04x, vfy.asm to $%04x' % (f['frend'], v['vend']))
    print('vaultasette.prg: %d bytes; code to $%04x, loop at $%04x; reader to $%04x (the drive\'s part %d bytes)' % (len(prg), s['codeend'], s['loop0'], f['skeep1'], len(dread())))
