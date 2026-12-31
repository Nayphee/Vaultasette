#!/usr/bin/env python3
"""c64sim.py: the C simulator (c64sim.c) from Python: a 6510 with an REU.

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import ctypes as C, os, random, subprocess
HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, '..', 'build')
REASONS = ['running', 'stopped', 'cycle limit', 'bad opcode', 'ran in ROM or I/O', 'read ROM', 'read RAM never written', 'DMA over I/O']


class State(C.Structure):
    _fields_ = [('mem', C.c_uint8 * 65536), ('io', C.c_uint8 * 4096), ('stop', C.c_uint8 * 65536), ('written', C.c_uint8 * 65536),
                ('a', C.c_uint8), ('x', C.c_uint8), ('y', C.c_uint8), ('sp', C.c_uint8), ('p', C.c_uint8), ('pc', C.c_uint16),
                ('cycles', C.c_uint64), ('dma', C.c_uint64), ('commands', C.c_uint64), ('ioacc', C.c_uint64), ('reusize', C.c_uint32), ('badaddr', C.c_uint32),
                ('strict', C.c_int), ('reason', C.c_int), ('profile', C.c_int), ('u64', C.c_int), ('c128', C.c_int), ('zr', C.c_int), ('cpu', C.c_int), ('machine', C.c_int), ('polarity', C.c_int),
                ('fixed', C.c_int), ('badfast', C.c_int), ('force', C.c_int), ('unlocked', C.c_int), ('chamopen', C.c_int), ('rast', C.c_uint64), ('r', C.c_uint8 * 16), ('autoload', C.c_uint8 * 7),
                ('prof', C.c_uint64 * 65536), ('reu', C.c_uint8 * (1 << 24))]


def library():
    src, so = os.path.join(HERE, 'c64sim.c'), os.path.join(BUILD, 'c64sim.so')
    if not os.path.exists(so) or os.path.getmtime(so) < os.path.getmtime(src):
        os.makedirs(BUILD, exist_ok=True)
        tmp = so + '.%d' % os.getpid()
        subprocess.check_call(['cc', '-O2', '-shared', '-fPIC', '-o', tmp, src])
        os.replace(tmp, so)
    lib = C.CDLL(so)
    lib.run.argtypes = [C.POINTER(State), C.c_uint64]
    lib.cur_speed.argtypes = [C.POINTER(State)]        # (the CPU's speed now, in MHz)
    assert lib.state_size() == C.sizeof(State)
    return lib


class Stop(Exception):
    pass


class Machine:
    def __init__(self, reu=512 * 1024, seed=1, strict=True):
        self.lib, self.s = library(), State()
        s = self.s
        rng = random.Random(seed)               # (memory as a machine leaves it: junk, and marked as never written)
        C.memmove(s.mem, rng.randbytes(65536), 65536)
        C.memmove(s.reu, rng.randbytes(1 << 20), 1 << 20)
        s.mem[0], s.mem[1] = 0x2f, 0x36
        s.sp, s.reusize, s.strict = 0xfd, reu, int(strict)
        s.r[7] = s.r[8] = 0xff
        for a in (0, 1):
            s.written[a] = 1

    def load(self, at, data):
        C.memmove(C.addressof(self.s.mem) + at, bytes(data), len(data))
        C.memset(C.addressof(self.s.written) + at, 1, len(data))

    def read(self, at, n):
        return C.string_at(C.addressof(self.s.mem) + at, n)

    def reu_load(self, at, data):
        C.memmove(C.addressof(self.s.reu) + at, bytes(data), len(data))

    def reu_read(self, at, n):
        return C.string_at(C.addressof(self.s.reu) + at, n)

    def run(self, limit=10 ** 11):
        r = self.lib.run(C.byref(self.s), limit)
        return r

    def call(self, at, a=0, x=0, y=0, c=0, limit=10 ** 11, traps=None, watch=None):
        """jsr at; traps {address: function(machine)}: KERNAL calls and the like (they return by rts);
        watch: the same, but the code there runs on"""
        s = self.s
        back = 0x0100 + s.sp                    # (an address nothing runs at)
        s.stop[0xffff] = 1
        for t in list(traps or ()) + list(watch or ()):
            s.stop[t] = 1
        s.mem[0x100 + s.sp], s.mem[0x100 + ((s.sp - 1) & 255)] = 0xff, 0xfe
        sp0, s.sp = s.sp, (s.sp - 2) & 255
        s.a, s.x, s.y, s.pc = a, x, y, at
        s.p = (s.p & ~1) | c
        t0 = s.cycles
        while True:
            r = self.run(limit - (s.cycles - t0))
            if r == 1 and s.pc == 0xffff:
                break
            if r == 1 and watch and s.pc in watch:
                watch[s.pc](self)
                continue
            if r == 1 and traps and s.pc in traps:
                traps[s.pc](self)
                lo, hi = s.mem[0x100 + ((s.sp + 1) & 255)], s.mem[0x100 + ((s.sp + 2) & 255)]
                s.sp = (s.sp + 2) & 255
                s.pc = (lo | hi << 8) + 1
                continue
            raise Stop('%s at $%04x (%s $%04x) a=%02x x=%02x y=%02x sp=%02x after %d cycles' % (
                REASONS[r], s.pc, 'address', s.badaddr, s.a, s.x, s.y, s.sp, s.cycles - t0))
        if s.sp != sp0:
            raise Stop('the stack is off by %d' % (s.sp - sp0))
        return s.cycles - t0


def selftest(n=200000, seed=5):
    """random documented instructions against tools/gg6502.py: registers, flags, memory, cycles"""
    import sys
    sys.path[:0] = [os.path.join(HERE, '..', '..', 'tools'), os.path.join(HERE, '..', '..')]
    import gg6502
    rng = random.Random(seed)
    ops = [(op, k) for k, op in gg6502.OPCODE.items() if k[0] not in ('brk', 'rti')]
    done = 0
    m = Machine(strict=False)
    while done < n:
        base = rng.randbytes(65536)
        m.load(0, base); m.s.mem[0], m.s.mem[1] = 0x2f, 0x30
        g = gg6502.CPU(); g.mem[:] = m.read(0, 65536)
        for _ in range(2000):
            op, (mn, mode) = rng.choice(ops)
            pc = rng.randrange(0x300, 0xf000)
            b = bytes([op, rng.choice([0x20, 0x80, 0xfe, 0xff, rng.randrange(2, 256)]), rng.randrange(1, 255)])
            for k in range(3):
                g.mem[pc + k] = b[k]
            m.load(pc, b)
            a, x, y, p, sp = (rng.randrange(256) for _ in range(5))
            p &= 0xc7
            g.a, g.x, g.y, g.sp, g.pc = a, x, y, sp, pc
            g.set_flags(p | 0x20)
            c0 = g.cycles
            g.step()
            m.s.a, m.s.x, m.s.y, m.s.sp, m.s.p, m.s.pc = a, x, y, sp, p, pc
            m.s.stop[g.pc] = 1
            c1 = m.s.cycles
            r = m.run(1)
            m.s.stop[g.pc] = 0
            got = (m.s.a, m.s.x, m.s.y, m.s.sp, m.s.pc, m.s.p & 0xc7, m.s.cycles - c1)
            want = (g.a, g.x, g.y, g.sp, g.pc, g.flags() & 0xc7, g.cycles - c0)
            if got != want:
                raise SystemExit('selftest: %s %s at $%04x: %s, gg6502 %s' % (mn, mode, pc, got, want))
            done += 1
            if g.mem[0] != 0x2f or g.mem[1] != 0x30:       # (the banking moved: a fresh memory)
                break
        if m.read(2, 65534) != bytes(g.mem[2:]):
            raise SystemExit('selftest: memory differs')
    print('c64sim selftest: %d instructions (%d opcodes) agree with gg6502' % (done, len(ops)))


if __name__ == '__main__':
    selftest()
