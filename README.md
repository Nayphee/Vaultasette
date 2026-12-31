# Vaultasette 1.2

Backs up a disk to cassette on a C64. It reads a drive, a CMD partition or
a disk image file, packs it with greygoo at speed 0 (or leaves it as it
is) and writes a turbo tape. The tape holds the data only, or restores
itself: LOAD and RUN it, and it asks for a disk to write to while the tape
goes on loading.

![The pages of the program](screens/vaultasette-screens.png)

| | |
|---|---|
| `vaultasette.d64` | a disk with the program (`VAULTASETTE`) and eleven pages of notes on how to use it (`NOTES`) |
| `vaultasette.prg`, `notes.prg` | the same two as files |
| `screens/` | pictures of their pages |
| `source/` | the source, how to build and test it, and how it works |

To start it from the disk: `LOAD"VAULTASETTE",8`, then `RUN`.

**Before you trust it with a disk you can't replace:** the drive programs
that read and write a 1541 or 1571 fast have run in the emulator only, not
yet on a real drive in the form they have here. Check each tape with F7,
and keep the disk. [What it was tested on](#what-it-was-tested-on) has the
rest.

## What it needs

| | to back up | to restore |
|---|---|---|
| C64, or a C128 in C64 mode | yes | yes |
| REU, 512 KB or more | yes | no |
| datasette | yes | yes |
| disk drive | yes | yes |

- **PAL or NTSC.** A tape made on one loads on the other.
- **An REU of more than 512 KB** saves tape on a disk that hardly packs:
  a part whose packed data is over 37,888 bytes doesn't fit in 512 KB, and
  goes on tape as it is.
- **JiffyDOS** works for everything but one thing: a self-restoring tape
  starts with the KERNAL's own tape LOAD, and JiffyDOS has none. Switch to
  the C64's own KERNAL for that, or load this program from disk and press
  F5.
- **Not with a SuperCPU switched on.** It can't reach the cassette port,
  and the program says so.
- **Not with a turbo set by hand.** A tape is written by counting cycles.
  On a machine the program can't bring to 1 MHz itself (an Ultimate 64
  with its CPU speed fixed in the menu) it says so and offers no backup.

## What it backs up

| | |
|---|---|
| F1, a disk | 1541 (35 tracks; 40 or 42 if the drive can read them), 1571 (both sides), 1581 |
| F1, a CMD drive | one partition: native, 1541, 1571 or 1581 |
| F3, an image file | .d64 (35, 40 or 42 tracks, with or without error bytes), .d71, .d81, native .dnp up to 253 tracks |

On a CMD FD, HD or RAMLink it lists the partitions and asks for a number;
RETURN takes the one the drive is at. The drive is put back at that one
afterwards. It asks for image files too, so a file can be in any
partition. One partition a backup: there is no whole-drive mode.

It copies blocks, not the disk's surface: copy protection, and the id in
the sector headers, don't come with it. A block that can't be read goes on
tape as zeros, and the end of the backup says how many there were. If the
drive is switched off or its disk taken out, it says so, waits, and goes on
from there. (With a second drive on, a drive switched off in the instant
between a command and its answer can still stop the C64: the KERNAL waits
for it for ever.) An image file that ends early is filled up with zeros,
and those are counted.

A .d64 of 40 tracks and a .dnp of 3 are the same length. It takes such a
file as the .d64.

## Backing up

1. F1 or F3, the drive, the partition or the file.
2. **Leave out unused blocks?** Y saves tape and time, but deleted
   files, and anything kept outside the block map, are lost.
3. **A self-restoring tape?** Y adds 24 to 33 seconds of tape, by the
   speed.
4. **The speed.** After it the program shows the blocks to save and the
   most tape they can take.
5. **Pack it?** Y makes the tape shorter: how much depends on the disk. N
   puts the blocks on tape as they are, with no packing to wait for. If
   the program finds no turbo it says how many hours the packing can take,
   and RETURN means N. With a fast one RETURN means Y.
6. **Minutes a side.** 45 for a C90. It stops before the side ends, has
   you [read its end back](#more-than-one-side), and asks for the next
   one, on as many cassettes as it takes. 0: no limit.
7. **Set the tape.** The screen shows the deck's keys, and lights the ones
   to press. The motor runs while any of them is down, so wind to where the
   backup is to start. STOP, then SPACE on the C64.
8. Only then it asks for RECORD and PLAY. Leave them down to the end: the
   motor stops while it reads and packs. Any key shows how far the packing
   is. When it says Done the motor is off, and the keys can wait.

If it asks for STOP and no key is down, the deck's switch is sticking
(there is one switch for all its keys). SPACE goes on.

F7 checks a tape without writing anything. Do that before you trust one.
With an REU, F5 and F7 come back to the menu when they are done, and
RUN/STOP leaves them before the tape starts. Without one the C64 resets.

| speed | bytes a second | a block that doesn't pack at all: a minute | edge noise it still read in the emulator |
|---|---|---|---|
| 1 Safe | 594 | 128 blocks | 16 cycles |
| 2 Normal | 738 | 157 | 12 |
| 3 Fast | 853 | 180 | 8 |
| 4 Turbo | 972 | 204 | 4 |

The noise is the spread (one sigma) of a random error on every pulse edge.
Start with Normal, and use Turbo only on a deck and tape you have checked.

### More than one side

What is written last on a side can lie on the tape's leader or past its
end, and nothing tells the C64 so while it records. So before the next side
goes in, the program reads the end of this one back:

1. It says how far to wind back: 6 minutes or so. SPACE, then PLAY.
2. It reads the side's last parts and checks each one. A part is up to 200
   blocks of the disk, and is good only if all of it is there.
3. It says which parts are good, and which one the next side begins with:
   the first that did not come back. That one and those after it are read
   from the disk and written again. If all of them are good it just goes on.

That plays 4 to 7 minutes of each side once more.

So it doesn't matter if a cassette is shorter than it says. If one runs out
while it is written, and you see it, press STOP on the deck and answer Y:
the reading back starts there. If you see it much later, that is no loss
either. If it hears nothing on the last 6 minutes it has you wind back
twice as far, as often as it takes.

- A part that did not come back right can be read once more, or left for
  the next side.
- RUN/STOP goes on without reading back. The next side then begins where
  this one was thought to end, and F7 is the only check.
- The end of the last side is read back too if it lies in the last 5
  minutes of the side, or past 25 minutes when you gave no length.
- Leave the disk in the drive to the end: parts may be read again.

To restore or check, put the sides in one after another as it asks. At the
end of a side that ran out it hears nothing more, and asks for the next one
after half a minute (100 seconds where a side has only begun). If it stops
with a tape error there, put in the next side as well: it goes on with the
part it wants.

### How much fits

| | at most (nothing packs), Normal | Turbo |
|---|---|---|
| a full .d64, 683 blocks | 5 minutes | 4 |
| a full .d81, 3,200 blocks | 21 | 16 |
| a full 16 MB partition, 65,280 blocks | 6 h 56 (5 C90s) | 5 h 20 (4 C90s) |

Halve it for a disk that packs to half. These are for a backup that isn't
packed, too. (One of nothing but $FF bytes is the exception: 17% longer at
Fast, 28% at Turbo.)

### How long it takes

Packing is the slow part, and it can be left out (**Pack it?** N): then a
backup takes the time to read the disk and to write the tape. Eleven full
parts (200 blocks each) of real disks:

| | a part | a full D64 | a full 16 MB partition |
|---|---|---|---|
| 1 MHz | 16 to 36 minutes, 25 on average | 1 to 2 hours | about 6 days |
| Ultimate 64 at 64 MHz | 1 to 6 minutes, 3 on average | 10 minutes, 20 at worst | about 16 hours |

(From the simulator. The Ultimate's are worked out with what it waits for
the REU, a sum that said 92 seconds for a job it did in 88; this program
has not been timed there.)

On a machine of four times a C64's speed or more it looks further back for
matches, 255 places instead of 32, and the tape is 1.2% shorter. The
program goes to top speed to pack on an Ultimate 64 (Turbo Control: U64
Turbo Registers), a Turbo Chameleon and a C128, and to 1 MHz for the disk
and the tape.

Reading the disk comes on top. A 1541, 1570 or 1571 is read by a small
program of its own, a track at a time. Every block is checked again when it
has reached the C64. One that does not come right, and any other drive, is
read through the KERNAL.

| time spent reading, every block (emulated) | drive program | KERNAL |
|---|---|---|
| 1541 disk, 683 blocks | 1 min 32 s | 9 min 17 s |
| the same, JiffyDOS in the C64 and the drive | 1 min 31 s | 3 min 39 s |
| 1571 disk, 1,366 blocks | 2 min 57 s | 18 min |

(The KERNAL's time for a 1571 disk is worked out from one side.)

## Restoring

LOAD and RUN a self-restoring tape, or press F5 for either kind. Once it
knows from the tape what the backup is, the tape stops, and it looks for
drives at numbers 8 to 30. It lists the first seven it finds, with what
each can take:

| | 1541 backup | 1571 | 1581 | CMD native |
|---|---|---|---|---|
| 1541, 1570 | disk | no | no | no |
| 1571 | disk, or image file | disk | no | no |
| 1581 | image file | image file | disk | image file, up to 12 tracks |
| CMD FD, HD, RAMLink, RAMDrive | partition, or image file | the same | the same | the same |
| SD2IEC | image file | image file | image file | image file |

- **+ and -** choose a drive (it starts on the first that will do), and
  RETURN takes it. A drive it doesn't know is offered for both.
- If none will do, it says what the backup needs. Switch such a drive on
  and press **S** to look again. Nothing is lost if you have none: the
  tape is as good as before, and with F5 RUN/STOP goes back to the menu.
- An image file gets the backup's name with .d64, .d71, .d81 or .dnp (a
  sign a drive would read as something else is written as a dot). It
  can be copied to an SD2IEC or a PC later, or backed up again with F3.
- Then it asks whether to format the disk first and, on a CMD drive with
  several partitions, which one. It offers those that fit the backup, by
  name.
- The disk is looked at before the tape goes on. If it is the wrong kind,
  too small or missing, RETURN tries again and S goes back to the drives.
  For an image file it looks at the free blocks first.
- Start the tape before the backup's beginning. Started later, it runs on
  to the next backup without a word.

The tape stops while it unpacks and writes, and goes on by itself: leave
PLAY down. A bar shows how much of the disk is written.

A 1541, 1570 or 1571 gets a small program of its own for the writing, and
each track is read back and compared. Any other drive, and a 1541 or 1571
that turns the program down, is written through the KERNAL.

| time spent writing, every block (emulated) | drive program | KERNAL |
|---|---|---|
| 1541 disk, 683 blocks | 1 min 50 s | 9 min 40 s |
| 1571 disk, 1,366 blocks | 3 min 26 s | 19 min |

(The KERNAL's times are worked out from eight tracks.)

A self-restoring tape resets the C64 at the end.

After a tape error: rewind a little, STOP, SPACE, then PLAY. It takes up
again at the part it wants. If the side has ended there, put in the next.

**Tapes and versions.** 1.2 restores and checks the tapes 1.0 and 1.1 made.
A data tape made by 1.2, packed or not, can be restored with 1.1 as well.
1.0 stops after its first part. A self-restoring tape brings its own
restorer, and needs none of them.

## What it was tested on

**In the emulator** (VICE 3.11): every kind of disk, drive and tape above,
PAL and NTSC, a C64 and a C128. Each tape was read back by a second decoder
on a PC and compared with the disk, and each restored disk with the
original. The programs that run in a 1541 or 1571 were also run on a VICE
changed to hold a byte from the disk until it is read, as real drives do.
For the sides, each one was recorded on a tape of its own, the tapes were
cut in the middle of a part, and the disk restored from what was left: from
drives, a partition and an image file, on up to four sides. Backups that
are not packed were made from a 1541, a 1571 and a 1581 disk, a native
partition and an image file, as data and as self-restoring tapes.
The JiffyDOS cases last ran before 1.0. What 1.1 and 1.2 add has not run
with it.

**On a real machine** (an Ultimate 64 with a datasette, and a JiffyDOS ROM
in its built-in 1541) two earlier builds had a full pass each, at Normal
speed: a data tape written, checked and restored, and a self-restoring tape
loaded with the C64's own KERNAL and restored to a drive picked from its
list. All 683 blocks came back the same both times, written the KERNAL's
way.

**Not yet on a real machine:**

- this build, reading a side's end back, and a backup that isn't packed
- the drive program that reads a disk fast
- the drive program that writes one fast. An earlier form of it failed on
  the Ultimate: it took its own good writing for bad, and the disk was
  written the KERNAL's way. That is fixed, and has not been back there.
- Fast and Turbo tapes
- a real 1570, 1571 or 1581, an SD2IEC, a CMD HD, a RAMLink or a RAMDrive.
  VICE has a CMD FD and HD of its own without their ROMs; for the rest the
  tests put in the answers such a drive gives by its documentation.

If a drive program does not work with a drive, the KERNAL's way is there
for it: slower, and the one that has been proven.

## Licence

Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence:
see LICENSE. The packer is greygoo 1.3's, by the same author and under the
same licence. The tapes you make are yours: no notice needs to go with them.
