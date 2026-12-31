#!/usr/bin/env python3
"""vicemon.py - a small client for VICE's binary monitor, for test scripts.

    from vicemon import Vice
    v = Vice(port=6571)
    v.read(0x0002, 2)            # bytes of the computer's memory (cpu view)
    v.write(0x2760, b'\\x01')
    v.resume()

Every command stops the emulated machine; resume() lets it run again.

For runs that must be the same every time, stop the machine by what it
does, not by the clock on the wall:

    n = v.checkpoint(0x19b1)     # stop whenever this address is executed
    hit = v.run()                # resume, wait for a stop: the checkpoints hit
    v.registers()                # {'PC': .., 'A': .., 'LIN': raster line, 'CYC': cycle in it, ..}

The last instruction run before a stop, and the emulated clock:

    v.track()                    # once, before the runs whose stops are asked
    v.last()                     # (clock at its start, {register id: value}, its bytes)
    v.clock()                    # that clock, in the computer's cycles

They are read from VICE's CPU history (the monitor's command $86), and
VICE 3.10 has a fault there: the command never answers, the emulator
spinning for ever, when the history's write position is on the buffer's
last entry (mon_cpuhistory_next() in src/monitor/mon_memmap.c wraps to the
first entry without its test for the oldest one, which is that first entry
just then). The buffer holds 50,701 instructions of all the CPUs together
as VICE comes, so a script that asks at every frame of a long load meets
that position in about one run in ten. No form of the command avoids it;
what a client can do is keep the position away from the end, and setting
the resource MonitorChisLines sets it to 0 (to its own value: the entries
are kept; to another value: they are cleared). So, once track() is called:

  - the buffer is made 5 * RING + 1 entries long;
  - run() lets the machine run in legs of at most LEG instructions of the
    computer's CPU (the monitor's command $71), the position set to 0
    before each. A leg can't fill the buffer: that would take more than
    16 instructions of the drives' CPUs for each one of the computer's.
    So at any stop of a run() the position is far below the end;
  - the entry that was the newest before the position is set is kept
    (the base): if a stop comes before any instruction has run in the
    leg, the history's answer is an older entry, known by its clock, and
    the base is the answer.

A leg that ends with no checkpoint hit isn't seen by the caller: run()
goes on with the next. What the machine does is the same as in one run;
VICE's log gets five lines for each leg. Without track(), run() is one
plain resume as before, and last() and clock() refuse.
"""
import os
import socket
import struct
import time

RING = 200000       # MonitorChisLines once tracked: 5 * RING + 1 entries, 24 bytes each
LEG = 60000         # the computer's instructions in one leg of a tracked run()
ANSWER = 30         # seconds VICE has for the history's answer (it takes a millisecond)


class Vice:
    def __init__(self, host='127.0.0.1', port=6502, timeout=10):
        self.s = socket.create_connection((host, port), timeout=timeout)
        self.req = 0
        self.got = bytearray()      # what has arrived and isn't read yet
        self.legs = False           # track(): run() goes in legs
        self.ring = 0               # MonitorChisLines as set here
        self.near = False           # the history's position is low: one leg at most since it was 0
        self.armed = False          # a leg's count is pending in the monitor
        self.newest = None          # the last instruction's entry, once read at this stop
        self.base = None            # the newest entry when the position was last set to 0
        self.dead = False           # VICE didn't answer the history command: it never will

    def cmd(self, ctype, body=b''):
        self.req += 1
        rid = self.req
        self.s.sendall(struct.pack('<BBIIB', 2, 2, len(body), rid, ctype) + body)
        while True:
            rtype, err, got, data = self._packet()
            if got == rid:
                if err:
                    raise RuntimeError('monitor error %d for command $%02x' % (err, ctype))
                return data

    def _packet(self):
        """the next packet from the monitor. What has arrived of it stays in
        self.got if the wait times out: the next call goes on from there"""
        b = self.got
        while True:
            if len(b) >= 12:
                _, _, blen, rtype, err, got = struct.unpack_from('<BBIBBI', b)
                if len(b) >= 12 + blen:
                    data = bytes(b[12:12 + blen])
                    del b[:12 + blen]
                    return rtype, err, got, data
            chunk = self.s.recv(65536)
            if not chunk:
                raise RuntimeError('monitor closed the connection')
            b += chunk

    def read(self, addr, n, bank=0):
        d = self.cmd(0x01, struct.pack('<BHHBH', 0, addr, addr + n - 1, 0, bank))
        return d[2:2 + n]

    def write(self, addr, data, bank=0):
        self.cmd(0x02, struct.pack('<BHHBH', 0, addr, addr + len(data) - 1, 0, bank) + bytes(data))

    def resume(self):
        """let the machine run on, without waiting for a stop"""
        if self.armed:              # (a count of 0: no stop of a run()'s leg is left pending)
            self.cmd(0x71, struct.pack('<BH', 0, 0))
        else:
            self.cmd(0xaa)
        self._free()

    def _free(self):
        """the machine runs on with no leg to bound it: the history's position isn't known from here"""
        self.near, self.armed, self.newest, self.base = False, False, None, None

    def track(self):
        """from here on run() goes in legs, so last() and clock() can be asked at its stops
        (see the notes at the top). Call it once, before the first of those runs"""
        self.legs = True

    def checkpoint(self, addr, end=None, op=4, stop=True):
        """stop when addr (to end) is executed (op 4), written (2) or read (1);
        returns the checkpoint's number"""
        d = self.cmd(0x12, struct.pack('<HHBBBB', addr, addr if end is None else end, stop, 1, op, 0))
        return struct.unpack('<I', d[:4])[0]

    def condition(self, n, expr):
        """a condition on checkpoint n, in the monitor's syntax ("pc > $07ff")"""
        b = expr.encode()
        self.cmd(0x22, struct.pack('<IB', n, len(b)) + b)

    def run(self, timeout=60):
        """resume and wait until the machine stops: the numbers of the
        checkpoints that stopped it. socket.timeout if it hasn't stopped
        in timeout seconds (it runs on)"""
        self.s.settimeout(timeout)
        if not self.legs:
            self.resume()
            hit = []
            while True:
                rtype, err, got, data = self._packet()
                if rtype == 0x11 and data[4]:
                    hit.append(struct.unpack('<I', data[:4])[0])
                elif rtype == 0x62:
                    return hit
        end = time.monotonic() + timeout
        hit, stopped = [], False
        try:
            while not stopped:              # (a leg that ran out stops with no checkpoint's stop: the next)
                self._rewind()
                self.armed = True
                self.cmd(0x71, struct.pack('<BH', 0, LEG))
                while True:
                    left = end - time.monotonic()
                    if left <= 0:
                        raise socket.timeout('timed out')
                    self.s.settimeout(left)
                    rtype, err, got, data = self._packet()
                    if rtype == 0x11 and data[4]:
                        hit.append(struct.unpack('<I', data[:4])[0])
                        stopped = stopped or bool(data[9])      # (a checkpoint that stops, not one that only notes)
                    elif rtype == 0x62:
                        break
                self.armed = stopped        # (stopped by a checkpoint: the rest of the leg's count is pending)
        finally:
            self.s.settimeout(timeout)
        return hit

    def _rewind(self):
        """the history's write position to 0, before the machine runs a leg"""
        if self.near:
            e = self.newest or self._ask()
            if e is not None and (self.base is None or e[0] > self.base[0]):
                self.base = e               # (else nothing has run since the last time: the base stays)
            self.resource('MonitorChisLines', self.ring)    # its own value: the entries kept
        else:                               # the position isn't known: another size clears the history
            n = b'MonitorChisLines'
            d = self.cmd(0x51, bytes([len(n)]) + n)
            now = int.from_bytes(d[2:2 + d[1]], 'little')
            self.ring = RING + 1 if now == RING else RING
            self.resource('MonitorChisLines', self.ring)
            self.base, self.near = None, True
        self.newest = None

    def _ask(self):
        """the newest entry of the computer's CPU in VICE's history, or None. Only where the
        history's position is known to be low (self.near)"""
        was = self.s.gettimeout()
        self.s.settimeout(ANSWER)
        try:
            d = self.cmd(0x86, struct.pack('<BI', 0, 1))
        except socket.timeout:
            self.dead = True
            self.s.settimeout(1)
            raise RuntimeError(f"VICE didn't answer its CPU history command ($86) in {ANSWER} s. VICE 3.10 never"
                               " does when the history's write position is on the buffer's last entry"
                               " (mon_cpuhistory_next, src/monitor/mon_memmap.c): run() keeps the position"
                               " away from there, so this run filled the buffer in one leg; see vicemon.py's"
                               " notes") from None
        self.s.settimeout(was)
        out = self._entries(d)
        return out[-1] if out else None

    def last(self):
        """the last instruction the computer's CPU ran before this stop: (the clock at its
        start, {register id: value}, its bytes); registers() names the ids (self.regname).
        After track(), at a stop of run() (or after its timeout)"""
        if self.newest is None:
            if not self.legs:
                raise RuntimeError("vicemon: last() and clock() need track() before the run that stops here")
            if not self.near:
                raise RuntimeError("vicemon: last() and clock() can't be asked while the machine runs free"
                                   " (after resume() or reset(), or before any run()): stop it with run()")
            e = self._ask()
            if e is None or (self.base is not None and e[0] <= self.base[0]):
                e = self.base               # nothing has run since the position was set: the entry from before
            if e is None:
                raise RuntimeError("vicemon: no instruction has run since the history was cleared")
            self.newest = e
        return self.newest

    def clock(self):
        """the computer's clock, in cycles, at the start of the last instruction run (last())"""
        return self.last()[0]

    def registers(self):
        if not hasattr(self, 'regname'):
            d, self.regname, i = self.cmd(0x83, b'\x00'), {}, 2
            while i < len(d):
                n = d[i]
                self.regname[d[i + 1]] = d[i + 4:i + 4 + d[i + 3]].decode()
                i += n + 1
        d, out, i = self.cmd(0x31, b'\x00'), {}, 2
        while i < len(d):
            out[self.regname.get(d[i + 1], d[i + 1])] = d[i + 2] | d[i + 3] << 8
            i += d[i] + 1
        return out

    def feed(self, text):
        """type text at the keyboard (PETSCII bytes; \r is RETURN)"""
        b = bytes(text)
        self.cmd(0x72, bytes([len(b)]) + b)

    def joy(self, port, bits):
        """hold a stick: port 1 or 2, bits 1 up, 2 down, 4 left, 8 right, 16 fire
        (the port needs a joystick device first: resource JoyPort<n>Device 37;
        attached, it reads as everything held until joy(n, 0)).  Like every
        monitor command it stops a running machine: resume() after it, or
        the press is never seen running"""
        self.cmd(0xa2, struct.pack('<HH', port - 1, 0xff & ~bits))

    def history(self, n=1):
        """[last()]: as scripts written before last() and clock() asked for it. Only the last
        instruction is kept track of (the entries before a leg's start are out of order)"""
        if n != 1:
            raise ValueError("vicemon: only the last instruction run can be asked for: last()")
        return [self.last()]

    @staticmethod
    def _entries(d):
        """the history command's answer: [(clock, {register id: value}, opcode bytes)], oldest first"""
        cnt = struct.unpack('<I', d[:4])[0]
        i, out = 4, []
        for _ in range(cnt):
            size = d[i]
            j = i + 1
            nreg = struct.unpack('<H', d[j:j + 2])[0]
            j += 2
            regs = {}
            for _ in range(nreg):
                regs[d[j + 1]] = struct.unpack('<H', d[j + 2:j + 4])[0]
                j += 4
            clk = struct.unpack('<Q', d[j:j + 8])[0]
            il = d[j + 8]
            out.append((clk, regs, d[j + 9:j + 9 + il]))
            i += size + 1
        return out

    def resource(self, name, value):
        """set an integer resource"""
        n = name.encode()
        self.cmd(0x52, bytes([1, len(n)]) + n + bytes([4]) + struct.pack('<I', value))

    def banks(self):
        """{name: bank id} of the memory views"""
        d, out, i = self.cmd(0x82), {}, 2
        while i < len(d):
            n = d[i]
            out[d[i + 4:i + 4 + d[i + 3]].decode()] = d[i + 1] | d[i + 2] << 8
            i += n + 1
        return out

    def reset(self, hard=False):
        """reset the machine (soft: as the reset line; hard: power cycle). It runs on from the reset"""
        self.cmd(0xcc, bytes([1 if hard else 0]))
        if self.armed:              # (as resume(): no stop of a run()'s leg left pending)
            self.cmd(0x71, struct.pack('<BH', 0, 0))
        self._free()

    def delete(self, n):
        """remove a checkpoint"""
        self.cmd(0x13, struct.pack('<I', n))

    def setpc(self, addr):
        self.cmd(0x32, bytes([0, 1, 0, 3, 3, addr & 255, addr >> 8]))

    def snapshot(self, path):
        """save the whole machine to a file"""
        name = os.path.abspath(path).encode()
        self.cmd(0x41, bytes([1, 0, len(name)]) + name)

    def restore(self, path):
        """load a snapshot. Checkpoints set before no longer stop the
        machine afterwards (VICE 3.10): delete them and set them again"""
        name = os.path.abspath(path).encode()
        self.cmd(0x42, bytes([len(name)]) + name)

    def quit(self):
        if self.dead:
            return
        try:
            self.cmd(0xbb)
        except (RuntimeError, OSError):
            pass

    def close(self):
        self.s.close()
