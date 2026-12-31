/* c64sim.c - a fast 6510 (documented opcodes, NMOS cycle counts) with an REU,
 * for native/tools/c64sim.py. Banking by $01; ROMs are not here: running or
 * reading where one would be stops the run. Also stops on: a breakpoint, an
 * undocumented opcode, BRK, and (when asked) a read of RAM never written.
 * Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE. */
#include <stdint.h>
#include <string.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t q64;
typedef struct {
    u8 mem[65536], io[4096], stop[65536], written[65536];
    u8 a, x, y, sp, p; u16 pc;
    q64 cycles, dma, commands, ioacc; u32 reusize, badaddr; int strict, reason, profile, u64, c128;
    int zr, cpu, machine, polarity, fixed, badfast, force, unlocked, chamopen; q64 rast;   /* (see speed) */
    u8 r[16]; u8 autoload[7];
    q64 prof[65536];
    u8 reu[1 << 24];
} S;
enum { OK, STOPPED, LIMIT, BADOP, ROMRUN, ROMREAD, UNINIT, DMABAD };
int state_size(void) { return sizeof(S); }
static inline int bank(S *s) { return (s->mem[1] | ~s->mem[0]) & 7; }
static inline int io_in(S *s) { int b = bank(s); return (b & 3) && (b & 4); }
/* cpu: 0 a 6510, 1 a 65C02, 2 a 65816, 3 a 65CE02. machine: 0 as u64 and c128 say (or a fixed speed), 2 a SuperCPU,
 * 4 a Chameleon, 5 a card switched by bit 7 of $00 (polarity: the bit's value for fast), 6 a MEGA65, 7 a C65 */
static int speed(S *s) {
    static const u8 u[16] = { 1, 2, 3, 4, 6, 8, 10, 12, 14, 16, 20, 24, 32, 40, 48, 64 };
    if (s->fixed) return s->fixed;
    switch (s->machine) {
    case 2: return s->force ? 20 : 1;
    case 4: return s->io[0xf3] & 0x80 ? 8 : 1;
    case 5: return (s->mem[0] >> 7) == s->polarity ? 4 : 1;
    case 6: return s->force ? 40 : 1;
    case 7: return s->io[0x31] & 0x40 ? 3 : 1;
    }
    return s->u64 ? u[s->io[0x31] & 15] : s->c128 && s->io[0x30] & 1 ? 2 : 1;
}
int cur_speed(S *s) { return speed(s); }
static int line(S *s) { return (s->rast >> 8) / 63 % 312; }
static u8 rd(S *s, u16 a);
static void wr(S *s, u16 a, u8 v);
static u8 ram(S *s, u16 a) {
    if (s->strict && !s->written[a] && !s->reason) { s->reason = UNINIT; s->badaddr = a; }
    return s->mem[a];
}
static void dma(S *s) {
    u8 c = s->r[1]; u32 len = s->r[7] | s->r[8] << 8; if (!len) len = 65536;
    u16 h = s->r[2] | s->r[3] << 8; u32 e = s->r[4] | s->r[5] << 8 | (s->r[6] & 0xff) << 16;
    int hs = !(s->r[10] & 0x80), es = !(s->r[10] & 0x40), err = 0, t = c & 3; u32 mask = s->reusize - 1;
    u8 keep[7]; memcpy(keep, s->r + 2, 7);
    int page = len == 256;                  /* (badfast 2: only whole pages come back wrong) */
    s->commands++;
    while (len) {
        u8 m, v; e &= mask;
        if (h >= 0xd000 && h < 0xe000 && io_in(s)) { if (!s->reason) { s->reason = DMABAD; s->badaddr = h; } }
        s->cycles++; s->dma++;
        if (t == 0) { s->reu[e] = ram(s, h); }
        else if (t == 1) { s->mem[h] = s->reu[e] ^ (s->badfast && (s->badfast == 1 || page) && speed(s) > 1 && len == 1); s->written[h] = 1; }
        else if (t == 2) { s->cycles++; s->dma++; m = ram(s, h); v = s->reu[e]; s->mem[h] = v; s->reu[e] = m; }
        else { m = ram(s, h); v = s->reu[e]; if (m != v) err = 1; }
        h += hs; e += es; len--;
        if (err) break;
    }
    if (err && len) s->cycles++;
    s->r[0] |= (err ? 0x20 : 0) | (len ? 0 : 0x40);
    if (!len) len = 1;
    if (c & 0x20) memcpy(s->r + 2, keep, 7);
    else { s->r[2] = h; s->r[3] = h >> 8; s->r[4] = e; s->r[5] = e >> 8; s->r[6] = e >> 16; s->r[7] = len; s->r[8] = len >> 8; }
}
static u8 rd(S *s, u16 a) {
    if (a < 0xa000) return a < 2 ? s->mem[a] : ram(s, a);
    if (a >= 0xd000 && a < 0xe000 && io_in(s)) {
        s->ioacc++;
        if (a >= 0xdf00) {
            int k = a & 31; u8 v;
            if (!s->reusize || k > 10) return 0xff;
            v = s->r[k];
            if (k == 0) { v = (v & 0xe0) | 0x10; s->r[0] = 0; }
            if (k == 6) v |= 0xf8 & ~((s->reusize - 1) >> 16);
            return v;
        }
        if (a == 0xd012) return line(s);
        if (a == 0xd011) return (s->io[0x11] & 0x7f) | (line(s) >> 8 << 7);
        if (s->machine == 4 && s->chamopen && a >= 0xd0f0 && a < 0xd100) return a == 0xd0fe ? 1 : s->io[a & 0xfff];
        if (s->machine == 7 && s->unlocked == 2 && a == 0xd031) return s->io[0x31];
        if (s->machine == 2 && a == 0xd0bc) return 0;
        if (a == 0xd031 && s->u64) return s->io[0x31];
        if (a == 0xd030 && s->c128) return s->io[0x30] | 0xfc;
        if (a == 0xd0bc) return 0xff;
        if (a < 0xd400 && (a & 63) >= 0x2f) return 0xff;     /* (no such registers, there or in the mirrors, whatever is written) */
        return s->io[a & 0xfff];
    }
    { int b = bank(s);
      if ((a < 0xc000 && (b & 3) == 3) || (a >= 0xe000 && (b & 2))) { if (!s->reason) { s->reason = ROMREAD; s->badaddr = a; } return 0xea; } }
    return ram(s, a);
}
static void wr(S *s, u16 a, u8 v) {
    if (a >= 0xd000 && a < 0xe000 && io_in(s)) {
        s->ioacc++;
        if (a >= 0xdf00) {
            int k = a & 31;
            if (!s->reusize || k > 10 || k == 0) return;
            s->r[k] = v;
            if (k == 1 && (v & 0x90) == 0x90) { if (s->c128 && s->io[0x30] & 1 && !s->reason) { s->reason = DMABAD; s->badaddr = 0xd030; } dma(s); }
            return;
        }
        if (s->machine == 2 && (a == 0xd07a || a == 0xd07b)) s->force = a & 1;
        if (s->machine == 4) {
            if (a == 0xd0fe) { if (v == 0x2a) s->chamopen = 1; else if (v == 0xff) s->chamopen = 0; else if (!s->reason) { s->reason = DMABAD; s->badaddr = a; } return; }
            if (a >= 0xd0f0 && !s->chamopen) return;
        }
        if (s->machine == 7) {
            if (a == 0xd02f) { s->unlocked = v == 0xa5 ? 1 : v == 0x96 && s->unlocked == 1 ? 2 : 0; return; }
            if (a == 0xd031 && s->unlocked != 2) return;
        }
        s->io[a & 0xfff] = v; return;
    }
    if (s->machine == 6 && a == 0 && (v & 0xfe) == 0x40) { s->force = v & 1; return; }
    s->mem[a] = v; s->written[a] = 1;
}
#define NZ(v) (s->p = (s->p & 0x7d) | ((v) & 0x80) | ((v) ? 0 : 2))
#define ZP(k) ((u8)(k))
int run(S *s, q64 limit) {
    q64 end = s->cycles + limit; int first = 1;
    s->reason = OK;
    for (;;) {
        u16 pc = s->pc, ea = 0; u8 op, m = 0, v; int cy = 2, cross = 0; q64 c0 = s->cycles;
        if (!first && s->stop[pc]) { s->reason = STOPPED; return STOPPED; }
        first = 0;
        if (s->cycles >= end) return s->reason = LIMIT;
        { int b = bank(s); if ((pc >= 0xa000 && pc < 0xc000 && (b & 3) == 3) || (pc >= 0xe000 && (b & 2)) || (pc >= 0xd000 && pc < 0xe000 && io_in(s))) { s->badaddr = pc; return s->reason = ROMRUN; } }
        op = s->mem[pc];
#define B1 s->mem[(u16)(pc + 1)]
#define B2 s->mem[(u16)(pc + 2)]
#define IMM m = B1; pc += 2;
#define EZP ea = B1; pc += 2; cy = 3;
#define EZX ea = ZP(B1 + s->x); pc += 2; cy = 4;
#define EZY ea = ZP(B1 + s->y); pc += 2; cy = 4;
#define EAB ea = B1 | B2 << 8; pc += 3; cy = 4;
#define EAX { u16 b_ = B1 | B2 << 8; ea = b_ + s->x; cross = (b_ ^ ea) >> 8 != 0; pc += 3; cy = 4; }
#define EAY { u16 b_ = B1 | B2 << 8; ea = b_ + s->y; cross = (b_ ^ ea) >> 8 != 0; pc += 3; cy = 4; }
#define EIX { u8 z_ = B1 + s->x; ea = rd(s, z_) | rd(s, ZP(z_ + 1)) << 8; pc += 2; cy = 6; }
#define EIY { u16 b_ = rd(s, B1) | rd(s, ZP(B1 + 1)) << 8; ea = b_ + s->y; cross = (b_ ^ ea) >> 8 != 0; pc += 2; cy = 5; }
#define RD m = rd(s, ea); cy += cross;
#define ADC(q) { unsigned t_ = s->a + (q) + (s->p & 1); if (s->p & 8) { s->reason = BADOP; return BADOP; } s->p = (s->p & 0x3c) | (t_ > 255) | ((~(s->a ^ (q)) & (s->a ^ t_) & 0x80) >> 1); s->a = t_; s->p |= (s->a & 0x80) | (s->a ? 0 : 2); }
#define CMP(r_, q) { unsigned t_ = (r_) - (q); s->p = (s->p & 0x7c) | ((r_) >= (q)) | (t_ & 0x80) | ((t_ & 255) ? 0 : 2); }
#define BR(cond) { if (cond) { u16 t_ = pc + 2 + (int8_t)B1; cy = 3 + (((pc + 2) ^ t_) >> 8 != 0); pc = t_; } else pc += 2; }
#define ALU(base, OPX) case base + 9: IMM OPX break; case base + 5: EZP RD OPX break; case base + 0x15: EZX RD OPX break; case base + 0xd: EAB RD OPX break; \
        case base + 0x1d: EAX RD OPX break; case base + 0x19: EAY RD OPX break; case base + 1: EIX RD OPX break; case base + 0x11: EIY RD OPX break;
#define RMW(base, OPX) case base + 6: EZP m = rd(s, ea); OPX wr(s, ea, m); cy = 5; break; case base + 0x16: EZX m = rd(s, ea); OPX wr(s, ea, m); cy = 6; break; \
        case base + 0xe: EAB m = rd(s, ea); OPX wr(s, ea, m); cy = 6; break; case base + 0x1e: EAX m = rd(s, ea); OPX wr(s, ea, m); cy = 7; break;
#define ASL { v = m >> 7; m <<= 1; s->p = (s->p & 0xfe) | v; NZ(m); }
#define LSR { v = m & 1; m >>= 1; s->p = (s->p & 0xfe) | v; NZ(m); }
#define ROL { v = m >> 7; m = m << 1 | (s->p & 1); s->p = (s->p & 0xfe) | v; NZ(m); }
#define ROR { v = m & 1; m = m >> 1 | (s->p & 1) << 7; s->p = (s->p & 0xfe) | v; NZ(m); }
#define PUSH(q) { s->mem[0x100 | s->sp] = (q); s->written[0x100 | s->sp] = 1; s->sp--; }
#define PULL s->mem[0x100 | ++s->sp]
        switch (op) {
        ALU(0x00, s->a |= m; NZ(s->a);) ALU(0x20, s->a &= m; NZ(s->a);) ALU(0x40, s->a ^= m; NZ(s->a);)
        ALU(0x60, ADC(m);) ALU(0xa0, s->a = m; NZ(m);) ALU(0xc0, CMP(s->a, m);) ALU(0xe0, m = ~m; ADC(m);)
        RMW(0x00, ASL) RMW(0x40, LSR) RMW(0x20, ROL) RMW(0x60, ROR) RMW(0xe0, m++; NZ(m);) RMW(0xc0, m--; NZ(m);)
        case 0x0a: m = s->a; ASL s->a = m; pc++; break; case 0x4a: m = s->a; LSR s->a = m; pc++; break;
        case 0x2a: m = s->a; ROL s->a = m; pc++; break; case 0x6a: m = s->a; ROR s->a = m; pc++; break;
        case 0x85: EZP wr(s, ea, s->a); break; case 0x95: EZX wr(s, ea, s->a); break; case 0x8d: EAB wr(s, ea, s->a); break;
        case 0x9d: EAX wr(s, ea, s->a); cy = 5; break; case 0x99: EAY wr(s, ea, s->a); cy = 5; break;
        case 0x81: EIX wr(s, ea, s->a); break; case 0x91: EIY wr(s, ea, s->a); cy = 6; break;
        case 0x86: EZP wr(s, ea, s->x); break; case 0x96: EZY wr(s, ea, s->x); break; case 0x8e: EAB wr(s, ea, s->x); break;
        case 0x84: EZP wr(s, ea, s->y); break; case 0x94: EZX wr(s, ea, s->y); break; case 0x8c: EAB wr(s, ea, s->y); break;
        case 0xa2: IMM s->x = m; NZ(m); break; case 0xa6: EZP RD s->x = m; NZ(m); break; case 0xb6: EZY RD s->x = m; NZ(m); break;
        case 0xae: EAB RD s->x = m; NZ(m); break; case 0xbe: EAY RD s->x = m; NZ(m); break;
        case 0xa0: IMM s->y = m; NZ(m); break; case 0xa4: EZP RD s->y = m; NZ(m); break; case 0xb4: EZX RD s->y = m; NZ(m); break;
        case 0xac: EAB RD s->y = m; NZ(m); break; case 0xbc: EAX RD s->y = m; NZ(m); break;
        case 0xe0: IMM CMP(s->x, m) break; case 0xe4: EZP RD CMP(s->x, m) break; case 0xec: EAB RD CMP(s->x, m) break;
        case 0xc0: IMM CMP(s->y, m) break; case 0xc4: EZP RD CMP(s->y, m) break; case 0xcc: EAB RD CMP(s->y, m) break;
        case 0x24: EZP goto bit; case 0x2c: EAB bit: RD s->p = (s->p & 0x3d) | (m & 0xc0) | ((m & s->a) ? 0 : 2); break;
        case 0xe8: s->x++; NZ(s->x); pc++; break; case 0xca: s->x--; NZ(s->x); pc++; break;
        case 0xc8: s->y++; NZ(s->y); pc++; break; case 0x88: s->y--; NZ(s->y); pc++; break;
        case 0xaa: s->x = s->a; NZ(s->a); pc++; break; case 0xa8: s->y = s->a; NZ(s->a); pc++; break;
        case 0x8a: s->a = s->x; NZ(s->a); pc++; break; case 0x98: s->a = s->y; NZ(s->a); pc++; break;
        case 0xba: s->x = s->sp; NZ(s->x); pc++; break; case 0x9a: s->sp = s->x; pc++; break;
        case 0x18: s->p &= ~1; pc++; break; case 0x38: s->p |= 1; pc++; break; case 0x58: s->p &= ~4; pc++; break; case 0x78: s->p |= 4; pc++; break;
        case 0xb8: s->p &= ~0x40; pc++; break; case 0xd8: s->p &= ~8; pc++; break; case 0xf8: s->p |= 8; pc++; break; case 0xea: pc++; break;
        case 0x3a: if (s->cpu) { s->a--; NZ(s->a); } pc++; break;
        case 0xe2: if (!s->cpu) goto bad; if (s->cpu == 2) s->p |= B1; if (s->cpu == 3) { s->a = 0x55; NZ(s->a); } pc += 2; break;
        case 0xa3: if (s->cpu == 3) { s->zr = B1; NZ(s->zr); pc += 2; break; } if (s->cpu != 1) goto bad; pc++; break;
        case 0x6b: if (s->cpu == 3) { s->a = s->zr; NZ(s->a); } else if (s->cpu != 1) goto bad; pc++; break;
        case 0x4b: if (s->cpu != 3) goto bad; s->zr = s->a; pc++; break;
        case 0x48: PUSH(s->a) pc++; cy = 3; break; case 0x08: PUSH(s->p | 0x30) pc++; cy = 3; break;
        case 0x68: s->a = PULL; NZ(s->a); pc++; cy = 4; break; case 0x28: s->p = PULL & 0xcf; pc++; cy = 4; break;
        case 0x10: BR(!(s->p & 0x80)) break; case 0x30: BR(s->p & 0x80) break; case 0x50: BR(!(s->p & 0x40)) break; case 0x70: BR(s->p & 0x40) break;
        case 0x90: BR(!(s->p & 1)) break; case 0xb0: BR(s->p & 1) break; case 0xd0: BR(!(s->p & 2)) break; case 0xf0: BR(s->p & 2) break;
        case 0x4c: pc = B1 | B2 << 8; cy = 3; break;
        case 0x6c: ea = B1 | B2 << 8; pc = rd(s, ea) | rd(s, (ea & 0xff00) | ((ea + 1) & 255)) << 8; cy = 5; break;
        case 0x20: PUSH((u16)(pc + 2) >> 8) PUSH((pc + 2) & 255) pc = B1 | B2 << 8; cy = 6; break;
        case 0x60: { u8 lo = PULL; pc = (lo | PULL << 8) + 1; cy = 6; break; }
        case 0x40: { u8 lo; s->p = PULL & 0xcf; lo = PULL; pc = lo | PULL << 8; cy = 6; break; }
        default: bad: s->badaddr = op; return s->reason = BADOP;
        }
        s->cycles += cy;
        s->rast += (cy << 8) / speed(s);
        if (s->profile) s->prof[s->pc] += s->cycles - c0;
        if (s->reason) return s->reason;        /* (pc stays at the instruction that did it) */
        s->pc = pc;
    }
}
