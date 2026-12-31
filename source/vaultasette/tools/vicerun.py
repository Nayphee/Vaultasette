"""Start a throwaway headless VICE for tests and connect to it.

Uses its own config file (SaveResourcesOnExit=0), so the user's vicerc is
never written. Set VICE_X64SC / VICE_DATA to point at another build.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from vicemon import Vice

X64SC = os.environ.get('VICE_X64SC') or shutil.which('x64sc') or 'x64sc'
DATA = os.environ.get('VICE_DATA')          # its data folder, if it does not find that by itself


def _die_with_parent():
    """(Linux) VICE gets SIGTERM when the test that started it dies, even
    killed: no emulators left running in warp"""
    try:
        import ctypes
        import signal
        ctypes.CDLL('libc.so.6').prctl(1, signal.SIGTERM)     # PR_SET_PDEATHSIG
    except Exception:
        pass


def free_port():
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
    p = s.getsockname()[1]
    s.close()
    return p


class TestVice:
    def __init__(self, autostart=None, ntsc=False, warp=True, extra=(), machine=X64SC, clock=False):
        """clock: the test asks for the last instruction or the clock at its stops (Vice.last(),
        Vice.clock()): runs are tracked (Vice.track())"""
        self.dir = tempfile.mkdtemp(prefix='vaultasette-vice-', dir=os.environ.get('DT_TMP'))
        cfg = os.path.join(self.dir, 'vicerc')
        open(cfg, 'w').write('[C64SC]\nSaveResourcesOnExit=0\nLogColorize=0\nLogToFile=0\n'
                             '[C128]\nSaveResourcesOnExit=0\nLogColorize=0\nLogToFile=0\n'
                             '[SCPU64]\nSaveResourcesOnExit=0\nLogColorize=0\nLogToFile=0\n')
        self.port = free_port()
        cmd = [machine, '-config', cfg, *(['-directory', DATA] if DATA else []), *(['-sounddev', 'dummy'] if os.environ.get('DT_SOUND') else ['+sound']),
               '-binarymonitor', '-binarymonitoraddress', f'ip4://127.0.0.1:{self.port}',
               '-ntsc' if ntsc else '-pal']
        if warp:
            cmd.append('-warp')
        cmd += list(extra)
        if autostart:
            cmd += ['-autostart', os.path.abspath(autostart)]
        self.log = open(os.path.join(self.dir, 'vice.log'), 'w')
        self.proc = subprocess.Popen(cmd, stdout=self.log, stderr=subprocess.STDOUT, cwd=self.dir,
                                     preexec_fn=_die_with_parent if sys.platform.startswith('linux') else None)
        for _ in range(100):
            try:
                self.v = Vice(port=self.port, timeout=30)
                if clock:
                    self.v.track()
                return
            except OSError:
                if self.proc.poll() is not None:
                    raise RuntimeError(f"VICE exited: see {self.dir}/vice.log")
                time.sleep(0.1)
        raise RuntimeError("could not connect to VICE")

    def close(self):
        """quit VICE and wait for it to be gone: it writes its disk images as it exits, so a file
        read back from an image after close() is there only once it has. Killed after a minute
        (at once if it has stopped answering: Vice.dead)"""
        try:
            self.v.quit()
        except Exception:
            pass
        try:
            self.proc.wait(timeout=1 if self.v.dead else 60)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.log.close()
        self.trim()

    def trim(self, keep=65536):
        """VICE's log cut down to its start and its end (a tracked run's legs are five lines each
        in it: megabytes by a long test's end)"""
        try:
            path = os.path.join(self.dir, 'vice.log')
            if os.path.getsize(path) > 4 * keep:
                with open(path, 'rb') as f:
                    head = f.read(keep)
                    f.seek(-keep, os.SEEK_END)
                    tail = f.read()
                with open(path, 'wb') as f:
                    f.write(head + b'\n\n[... cut by tests/vicerun.py ...]\n\n' + tail)
        except OSError:
            pass
