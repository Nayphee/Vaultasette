#!/usr/bin/env python3
"""dtdisk.py: build/vaultasette.d64 from the two programs in build/, with VICE's c1541; read back and compared

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, subprocess, sys, tempfile
from test_restore import C1541

B = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'build')
FILES = {'vaultasette': 'vaultasette.prg', 'notes': 'notes.prg'}


def c1541(*a):
    r = subprocess.run([C1541, *a], capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stdout + r.stderr)


with tempfile.TemporaryDirectory() as d:
    new = d + '/new.d64'
    c1541('-format', 'vaultasette,26', 'd64', new, *[x for n, f in FILES.items() for x in ('-write', os.path.join(B, f), n)])
    for n, f in FILES.items():
        c1541('-attach', new, '-read', n, d + '/' + n)
        if open(d + '/' + n, 'rb').read() != open(os.path.join(B, f), 'rb').read():
            sys.exit(n + ': not the same on the disk')
    b = open(new, 'rb').read()
open(os.path.join(B, 'vaultasette.d64'), 'wb').write(b)
print('vaultasette.d64: %s; both read back the same' % ', '.join('%s %d blocks' % (n, -(-os.path.getsize(os.path.join(B, f)) // 254)) for n, f in FILES.items()))
