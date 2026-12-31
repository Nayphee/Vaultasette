# Building and testing Vaultasette

What is in `source/`:

| | |
|---|---|
| `vaultasette/src`, `vaultasette/tools` | this program: its source, and what builds and tests it |
| `vaultasette/DESIGN.md` | the tape's format, and how and why it works as it does |
| `tools`, `src`, `native` | from greygoo 1.3: the assembler, the unpacker, and the packer that runs on the C64. `LICENSE-greygoo` is theirs |

It needs Python 3.9 or later. From `vaultasette/`:

```
python3 tools/dtbuild.py
python3 tools/dtdisk.py
```

The first writes both programs to `build/`, the same byte for byte as the
ones in this release. The second makes the disk with them, with VICE's
`c1541`.

## The tests

They need VICE's `x64sc`, `x128`, `xscpu64` and `c1541` (3.11 was used), and
a C compiler for the simulator. Without a VICE on the path, or to choose
another:

- `VICE_X64SC`: its `x64sc`; the others are looked for beside it
- `VICE_DATA`: its data folder, if it doesn't find that by itself

Each takes the names of its cases, and without any runs them all. They run
up to 14 emulators at a time, without a window if VICE was built so.

| | |
|---|---|
| `test_model.py`, `test_sim.py` | the tape format, and routines of both programs on every input that matters; the packer byte for byte against its model (no VICE) |
| `test_backup.py` | backups, read back from the tape by a second decoder, checked and restored by the C64 |
| `test_restore.py`, `test_drives.py`, `test_parts.py` | restoring: kinds of disk, drives, partitions (`test_drives.py --long`: a whole 1581 image as well) |
| `test_read.py`, `test_fast.py` | the programs that read and write in the drive. Run them on the VICE that `latchvice.py` builds too: its drives hold a byte until it is read, as real ones do |
| `test_sides.py` | backups of several sides, each a tape of its own: cut short, run out, with a hole; read back, and restored from them |
| `test_tape.py` | tapes with faults, the wrong speed and noise; the end of a side; a deck's switch that sticks or flickers, SPACE held down |
| `test_paths.py` | wrong answers, no disk, a drive switched off, RUN/STOP, RESTORE |
| `test_screens.py` | every page of both programs, each letter's place and colour, against `tools/screens.txt` |
| `test_notes.py` | the notes program |

`test_backup.py full` packs eleven tracks at 1 MHz by itself: set `DT_LIMIT`
to 1500.

With `DT_KERNAL` set to a JiffyDOS KERNAL image (none is in here)
`test_backup.py`, `test_fast.py`, `test_drives.py` and `test_tape.py` have
some cases more, and `test_read.py` runs all of its own on it. Without it
they are left out, and nothing says so.

With `DT_FORM=1` the tapes that `test_restore.py` and `test_tape.py` make
have release 1.0's block numbers.

`pictures.py` draws `screens/` anew. It needs Pillow.
