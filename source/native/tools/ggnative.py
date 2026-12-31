#!/usr/bin/env python3
"""
ggnative.py - the packing algorithm of the C64 packer (native/src), exactly:
the PC reference that the 6502 code is checked against, byte for byte.

A shortest path over a sliding window of B positions with K states each.
Costs are 16-bit, in 1/U bit, from a table by probability. The prices come
from the coder's own probabilities at the window's start (in the last pass
averaged with where the pass before had them a little further on). The
output is a normal greygoo stream (format 5, speed 0, delta matches).

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE.
"""
import math, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, '..', '..', 'tools'), os.path.join(HERE, '..', '..')]
import greygoo as GG, ggcoder as G


class P:
    """the packer's fixed settings"""
    B = 255             # positions in the window (an index in it is a byte)
    LOOK = 64           # of them, looked at again by the next window
    K = 6               # states a position
    U = 8               # cost units a bit
    CHAIN = 32          # candidates tried a position
    MAXL = 255          # the longest token
    SNAP = 10           # log2 of the distance between the probabilities kept for the next pass
    DENSE = 16          # every length is tried up to here, then only the longest
    PASSES = 2
    FIRST = ()          # settings of the first passes, where they differ
    PRUNE = 64      # states this much dearer than the position's cheapest are left out


def cost_table(u):
    return [0] + [min(255, round(-u * math.log2(p / 256))) for p in range(1, 256)]


class Prices:
    """the tables made at each window's start"""

    def __init__(self, p, u):
        c = cost_table(u)
        g = lambda ctx, b: c[p.get(ctx, 128)] if b == 0 else c[256 - p.get(ctx, 128)]
        self.isM = {(a, b): (g(('isM', (a, b)), 0), g(('isM', (a, b)), 1)) for a in range(4) for b in range(4)}
        self.isRep = {h: (g(('isRep', h), 0), g(('isRep', h), 1)) for h in self.isM}
        self.isNear = {h: (g(('isNear', h), 0), g(('isNear', h), 1)) for h in self.isM}

        def tree(ctx, bits):
            v = [0] * (2 << bits)
            for node in range(1, 1 << bits):
                v[2 * node] = v[node] + g((ctx, node), 0)
                v[2 * node + 1] = v[node] + g((ctx, node), 1)
            return v
        self.lit = [0] * 512
        for node in range(1, 256):
            self.lit[2 * node] = self.lit[node] + g(('lit', 0, node), 0)
            self.lit[2 * node + 1] = self.lit[node] + g(('lit', 0, node), 1)
        self.dl = tree('dl', 8)
        self.slot = [tree(('os', k), 4)[16:] for k in range(4)]
        self.ml = [[(g(('ml', 0, m, node), 0), g(('ml', 0, m, node), 1)) for node in range(256)] for m in (0, 1)]

        def mant(tag, e, top):
            """the first 3 mantissa bits (top: e >= 3: their value; else all e) and the raw ones"""
            k = min(e, 3)
            r, c_ = 0, 0xfffe
            for i in range(k):
                b = 1 - ((top >> (k - 1 - i)) & 1)
                r += g((tag, e, c_ & 7), b)
                c_ = (2 * c_ + b) & 0xffff
            return r + (e - k) * u
        self.om = [[mant('om', e, t) for t in range(1 << min(e, 3))] for e in range(16)]
        self.len = {}
        for ctx in ('len', 'rlen'):
            tab = [0] * 256
            un = 0
            for e in range(8):
                stop = un + g((ctx, 'u', e), 0)
                for n in range(1 << e, 2 << e):
                    tab[n] = stop + mant((ctx, 'm'), e, (n - (1 << e)) >> max(0, e - 3))
                un += g((ctx, 'u', e), 1)
            self.len[ctx] = tab

    def literal(self, c, mb):
        if mb is None:
            return self.lit[256 + c]
        r, node = 0, 1
        for i in range(7, -1, -1):
            b, m = (c >> i) & 1, (mb >> i) & 1
            r += self.ml[m][node][b]
            node = 2 * node + b
            if b != m:
                break
        return r + self.lit[256 + c] - self.lit[node]

    def offset(self, cls, o):
        e = o.bit_length() - 1
        return self.slot[cls][e] + self.om[e][(o - (1 << e)) >> max(0, e - 3)]


def chains(data):
    """for each position, the distance back to the last place with the same two bytes (0: none)"""
    head, out = {}, [0] * len(data)
    for i in range(len(data) - 1):
        k = data[i] | data[i + 1] << 8
        j = head.get(k)
        out[i] = 0 if j is None else i - j
        head[k] = i
    return out


def candidates(data, dist, i, maxl, limit, stats):
    """the matches at i worth having, nearest first, each longer than the last"""
    out, best, j, left = [], 1, i, limit
    while dist[j] and left:
        j -= dist[j]
        left -= 1
        stats['steps'] += 1
        l = 2
        while l < maxl and data[j + l] == data[i + l]:
            l += 1
        if l > best:
            best = l
            out.append((l, i - j))
            if l >= maxl:
                break
    return out


def lengths(lo, hi, dense):
    for l in range(lo, min(hi, dense) + 1):
        yield l
    if hi > dense and hi >= lo:
        yield hi


def crunch(data, S=P, stats=None):
    """(the stream, its tokens)"""
    n = len(data)
    st = stats if stats is not None else {}
    for k in ('steps', 'states', 'relax', 'taken', 'windows', 'cands'):
        st.setdefault(k, 0)
    diff = bytes((data[i + 1] - data[i]) & 255 for i in range(n - 1)) + b'\0'
    da, dd = chains(data), chains(diff)
    if n >= 2:
        dd[n - 2] = 0               # (its second byte is past the end)
    snaps = None
    S0 = S
    for ps in range(S0.PASSES):
        if ps < len(S.FIRST):
            S = type('S1', (S0,), S.FIRST[ps])
        else:
            S = S0
        enc = G.coders(0)[0]()
        m = G.Model(enc)
        cod = GG.Codec(m)
        new = {}
        cod.token(('L', data[0]))
        toks = [('L', data[0])]
        s = 1
        while s < n:
            st['windows'] += 1
            new[s >> S.SNAP] = dict(m.p)
            if snaps is None:
                pr = Prices(m.p, S.U)
            else:
                a = snaps[(s >> S.SNAP) + 1]
                pr = Prices({k: (m.p.get(k, 128) + a.get(k, 128)) >> 1 for k in set(m.p) | set(a)}, S.U)
            e = min(n, s + S.B)
            path = window(data, diff, da, dd, s, e, cod.hist, cod.reps[0], pr, S, st)
            stop = e if e == n else e - S.LOOK
            for pos, t in path:
                if pos >= stop:
                    break
                cod.token(t)
                toks.append(t)
            s = len(cod.out)
        new[n >> S.SNAP] = new[(n >> S.SNAP) + 1] = dict(m.p)      # (the last window can end in the next slot)
        st.setdefault('sizes', []).append(len(enc.finish()))
        snaps = new
    return enc.finish(), toks


FULL = 0xffff


def window(data, diff, da, dd, s, e, hist, rep, pr, S, st):
    """the cheapest tokens from s to e: [(position, token)]"""
    K = S.K
    W = e - s + 1
    cost = [[FULL] * K for _ in range(W)]
    key = [[None] * K for _ in range(W)]
    back = [[None] * K for _ in range(W)]
    worst = [FULL] * W

    def relax(j, c, k, bk):
        st['relax'] += 1
        if c >= 0xff00:             # (the 6502 looks at the high byte)
            c = 0xfeff
        if c >= worst[j]:
            return
        cj, kj = cost[j], key[j]
        for x in range(K):
            if kj[x] == k:
                if c >= cj[x]:
                    return
                break
        else:
            x = cj.index(worst[j])          # the first of the dearest
        st['taken'] += 1
        cj[x], kj[x], back[j][x] = c, k, bk
        worst[j] = max(cj)

    cost[0][0], key[0][0] = 0, (hist, rep)
    for q in range(W - 1):
        i = s + q
        mx = min(e - i, S.MAXL)
        c0 = data[i]
        low = min(cost[q])
        if low == FULL:
            continue
        bn = bm = None                      # the cheapest starts of near bytes and delta matches, and of new matches
        for x in range(K):
            c = cost[q][x]
            if c == FULL or c - low > S.PRUNE:
                continue
            st['states'] += 1
            h, r = key[q][x]
            mb = data[i - r]
            isM = pr.isM[h]
            relax(q + 1, c + isM[0] + pr.literal(c0, mb if h[1] else None), ((h[1], 0), r), (q, x, ('L', c0)))
            b1 = c + isM[1]
            b2 = b1 + pr.isRep[h][1]
            if mb == c0:
                l = 1
                while l < mx and data[i - r + l] == data[i + l]:
                    l += 1
                b = b2 + pr.isNear[h][0]
                for L in lengths(1, l, S.DENSE):
                    relax(q + L, b + pr.len['rlen'][L], ((h[1], 2), r), (q, x, ('R', L, 0)))
            b = b2 + pr.isNear[h][1]
            if bn is None or b < bn[0]:
                bn = (b, h[1], x)
            b = b1 + pr.isRep[h][0]
            if bm is None or b < bm[0]:
                bm = (b, h[1], x)
        b, h1, x = bn
        for o in range(1, min(15, i) + 1):
            if data[i - o] == c0:
                relax(q + 1, b + pr.slot[3][o], ((h1, 3), o), (q, x, ('N', o)))
        # delta matches: matches of the differences, one byte longer
        if mx >= 3:
            c = candidates(diff, dd, i, min(mx, S.MAXL) - 1, S.CHAIN, st)
            b += pr.slot[3][0]
            lo = 2
            for l, o in c:
                d = (c0 - data[i - o]) & 255
                if d == 0:
                    continue
                st['cands'] += 1
                bd = b + pr.dl[256 + d]
                for L in lengths(lo, l + 1, S.DENSE):
                    relax(q + L, bd + pr.len['len'][L - 1] + pr.offset(min((L - 1).bit_length() - 1, 2), o),
                          ((h1, 3), o), (q, x, ('D', L, o, d)))
                lo = l + 2
        b, h1, x = bm
        if mx >= 2:
            lo = 2
            for l, o in candidates(data, da, i, mx, S.CHAIN, st):
                st['cands'] += 1
                for L in lengths(lo, l, S.DENSE):
                    relax(q + L, b + pr.len['len'][L - 1] + pr.offset(min((L - 1).bit_length() - 1, 2), o),
                          ((h1, 1), o), (q, x, ('M', L, o)))
                lo = l + 1
    q = W - 1
    x = cost[q].index(min(cost[q]))
    path = []
    while q:
        q, x, t = back[q][x]
        path.append((s + q, t))
    path.reverse()
    return path


if __name__ == '__main__':
    d = open(sys.argv[1], 'rb').read()[2:]
    stats = {}
    out, toks = crunch(d, P, stats)
    assert GG.decode(out, len(d)) == d
    print('%d -> %d' % (len(d), len(out)), stats)
