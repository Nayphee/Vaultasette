#!/usr/bin/env python3
"""build.py: native/src to a program. The sources are gg6502's syntax plus
blocks repeated a slot: ;%each ... ;%end (slots 0 to K-1), ;%rest (1 to
K-1) and ;%near (offsets 1 to 15), with {s} or {o} for the number.

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, '..', '..', 'tools'), os.path.join(HERE, '..', '..')]
import gg6502, ggnative
SRC = os.path.join(HERE, '..', 'src')


def expand(text, P):
    for k in ('K', 'CHAIN', 'LOOK', 'DENSE', 'PRUNE'):
        text = text.replace('{%s}' % k, str(getattr(P, k)))
    out, block, rng = [], None, None
    for line in text.split('\n'):
        m = re.match(r';%(each|rest|near|end)\s*$', line)
        if not m:
            (out if block is None else block).append(line)
        elif m.group(1) == 'end':
            for k in rng:
                out += [l.replace('{s}', str(k)).replace('{o}', str(k)) for l in block]
            block = None
        else:
            assert block is None, 'nested blocks'
            block, rng = [], {'each': range(P.K), 'rest': range(1, P.K), 'near': range(1, 16)}[m.group(1)]
    assert block is None, 'an open block'
    return '\n'.join(out)


def source(files, P=ggnative.P):
    return '\n'.join(expand(open(os.path.join(SRC, f)).read(), P) for f in files)


def costs():
    c = ggnative.cost_table(ggnative.P.U)
    return 'costs\n' + '\n'.join('        byte ' + ','.join(map(str, c[i:i + 16])) for i in range(0, 256, 16)) + '\n'


def assemble(src):
    try:
        return gg6502.assemble(src)
    except gg6502.AsmError as e:
        m = re.match(r'line (\d+)', str(e))
        ls = src.split('\n')
        k = int(m.group(1)) if m else 1
        lab = next((ls[i] for i in range(k - 1, -1, -1) if re.match(r'[A-Za-z]\w*(?!\s*=)\b', ls[i])), '')
        sys.exit('build: %s\n  %s\n  in %s' % (e, ls[k - 1], lab.split()[0] if lab else '?'))


ENGINE = ['prep.asm', 'price.asm', 'search.asm', 'coder.asm', 'pack.asm']


def engine(org=0x1000, P=ggnative.P):
    """the engine alone, for the tests: (image, symbols)"""
    src = source(['defs.asm'], P) + '\n*=$%04x\n' % org + source(ENGINE, P) + '\n' + costs() + 'progress rts\ntick rts\nengend\n'
    prg, syms = assemble(src)
    if syms['engend'] > 0x5000:
        sys.exit('build: the code reaches $%04x' % syms['engend'])
    return prg[2:], syms


def texts(src):
    """text "...": its PETSCII bytes"""
    def one(m):
        return m.group(1) + 'byte ' + ','.join(str(ord(c)) for c in m.group(2))
    return re.sub(r'(?m)^(.*?)text "([^"]*)"', one, src)


def template(v):
    """the self-extractor before the stream, with the 18 field bytes v (see ui.asm, fill)"""
    import ggsfx
    w = lambda k: v[k] | v[k + 1] << 8
    defs = 'ggzp = $55\nggilen = 18\nggwork = $e000\n'
    ini = [0x80, 0xff, v[10], v[11], 0, 0, v[12], v[13], 0, 0xe0, v[14], v[15], 0x85, 0x01, 0x58, 0x4c, v[16], v[17]]
    dec = (defs + 'ggstream = $%04x\nggend = $%04x\n*=$e700\n' % (w(8), w(6)) + open(os.path.join(SRC, 'sfxdec.asm')).read()
           + ggsfx.variant(open(ggsfx.decoder_path(0)).read(), True) + '\nggini   byte ' + ','.join(map(str, ini)) + '\n')
    d, ds = assemble(dec)
    assert len(d) - 2 <= 768, 'the unpacker is over 3 pages'
    stub = ('ggdec = %d\nggturb = %d\nggbord = %d\n' % (ds['ggdec'], ds['ggturb'], ds['ggbord'])
            + 'f_cnt = %d\nf_pag = %d\nf_src = %d\nf_dst = %d\n' % (v[0], v[1], w(2), w(4)) + open(os.path.join(SRC, 'sfx.asm')).read())
    st, _ = assemble(stub)
    return st[2:] + d[2:]


def fields():
    """(the template, [(place in it, field)]): found by changing each field"""
    base = [0x40 + k for k in range(18)]
    t0 = template(base)
    out = []
    for k in range(18):
        for new in (0x97, 0x2b):
            v = list(base)
            v[k] = new
            t = template(v)
            assert len(t) == len(t0)
            at = [i for i in range(len(t)) if t[i] != t0[i]]
            assert at and all(t[i] == new and t0[i] == base[k] for i in at), k
            assert new == 0x97 or at == found, k
            found = at
        out += [(i, k) for i in found]
    assert len({i for i, _ in out}) == len(out)
    return t0, sorted(out)


def program(P=ggnative.P):
    """the whole packer: (the .prg, symbols, the template, its fields)"""
    t, f = fields()
    rows = lambda name, b: name + '\n' + '\n'.join('        byte ' + ','.join(map(str, b[i:i + 16])) for i in range(0, len(b), 16)) + '\n'
    src = (source(['defs.asm'], P) + '\nsfxlen = %d\nsfxend = $%04x\nf_count = %d\n*=$0801\n' % (len(t), 0x801 + len(t), len(f))
           + '        byte $0b,$08,$0a,$00,$9e,$32,$30,$36,$31,$00,$00,$00\n' + texts(source(['ui.asm', 'turbo.asm'] + ENGINE, P)) + '\n' + costs())
    src += rows('sfx', t) + ''.join(''.join('%s\n' % l for l in ['f_tab%s' % c]) + '        byte ' + ','.join(
        {'l': '<sfx+%d' % i, 'h': '>sfx+%d' % i, 'v': str(k)}[c] for i, k in f) + '\n' for c in 'lhv')
    # every REU command (sta rcmd / bit $d020), for the C128's speed switch: found in the assembled code
    n = len(re.findall(r'(?m)^\s+sta rcmd\n\s+bit \$d020$', src))
    assert n == len(re.findall(r'(?m)^[^;\n]*st[axy] (?:rcmd|\$df01)', src)), 'an REU command without its I/O read'
    tab = lambda at: 'dma_n = %d\ndmal byte %s\ndmah byte %s\nprogend\n' % (n, ','.join('<%d' % a for a in at), ','.join('>%d' % a for a in at))
    prg, syms = assemble(src + tab([0] * n))
    code = prg[2:]
    at = [0x801 + m.start() for m in re.finditer(re.escape(bytes([0x8d, 1, 0xdf, 0x2c, 0x20, 0xd0])), code) if 0x801 + m.start() != syms['dmaplain']]
    assert len(at) == n, (len(at), n)
    prg, syms = assemble(src + tab(at))
    if syms['progend'] > 0x5000:
        sys.exit('build: the program reaches $%04x' % syms['progend'])
    return prg, syms, t, f


if __name__ == '__main__':
    prg, syms, t, f = program()
    out = os.path.join(HERE, '..', 'build')
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, 'ggpack.prg'), 'wb').write(prg)
    with open(os.path.join(out, 'ggpack.lbl'), 'w') as fh:
        for k, v in sorted(syms.items(), key=lambda t: t[1]):
            if '@' not in k:
                fh.write('al C:%04x .%s\n' % (v & 0xffff, k))
    print('ggpack.prg: %d bytes, to $%04x (the self-extractor %d bytes, %d fields); engine %d bytes' % (
        len(prg), syms['progend'], len(t), len(f), len(engine()[0])))
