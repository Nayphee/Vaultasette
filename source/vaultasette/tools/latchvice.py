#!/usr/bin/env python3
"""latchvice.py: a VICE whose 1541 and 1571 hold a disk byte until it is read, as the drive's 6522 does with its port latch on
(the DOS has it on). VICE 3.10 gives the newest byte instead, so drive code that lets one go by unread works there and fails on
an Ultimate 64 and on a real drive.
  latchvice.py VICE-SOURCE NEW-FOLDER     copies the source with its build-headless, changes the copy and builds it (a minute or two)
  then: VICE_X64SC=NEW-FOLDER/build-headless/src/x64sc python3 tools/test_fast.py

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE."""
import os, re, shutil, subprocess, sys


def change(f, *subs):
    s = open(f).read()
    for find, put, n in subs:
        s, k = re.subn(find, put, s, flags=re.M)
        assert k == n, '%s: %r found %d times, not %d' % (f, find, k, n)
    open(f, 'w').write(s)


if __name__ == '__main__':
    src, new = sys.argv[1:]
    assert not os.path.exists(new), new + ' is there already'
    shutil.copytree(src, new, symlinks=True)
    change(new + '/src/drive/rotation.c',
           (r'^(\s*dptr->GCR_read = \(uint8_t\) ?\(?(?:rptr->)?last_read_data.*;)$',
            r'\1\n if (!latch_full[N]) { latch_byte[N] = dptr->GCR_read; latch_full[N] = 1; }'.replace('N', 'dptr->diskunit->mynumber'), 3),
           (r'^(#include "rotation.h")$', r'\1\nint latch_full[NUM_DISK_UNITS]; uint8_t latch_byte[NUM_DISK_UNITS];', 1))
    N = 'via2p->drive->diskunit->mynumber'      # (a latch for each drive: with one for all, two 1571s spoil each other's bytes)
    change(new + '/src/drive/iecieee/via2d.c',
           (r'^(static void store_pra\()', r'extern int latch_full[]; extern uint8_t latch_byte[];\n\1', 1),
           (r'^(\s*via2p->drive->GCR_write_value = byte;)$', r'\1\n latch_full[%s] = 0;' % N, 1),
           (r'^(\s*)byte = \(\(via2p->drive->GCR_read & ',
            r'\1uint8_t in = latch_full[N] && (via_context->via[VIA_ACR] & 1) ? latch_byte[N] : via2p->drive->GCR_read;\n\1latch_full[N] = 0;\n\1byte = ((in & '.replace('N]', N + ']'), 1))
    subprocess.run(['make', '-j%d' % max(2, (os.cpu_count() or 4) // 2)], cwd=new + '/build-headless', check=True, stdout=subprocess.DEVNULL)
    print(new + '/build-headless/src/x64sc')
