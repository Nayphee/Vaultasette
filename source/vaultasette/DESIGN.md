# Vaultasette: design

A C64 program that packs a disk (or a disk image file) with greygoo at
speed 0 and writes it to cassette in a turbo format after SlopLoad's (the
same author's tape loader). "The Ultimate" is an Ultimate 64.

## What it is to do

- C64 only. An REU can be expected (512 KB or more to back up, as for
  greygoo's own C64 packer). Turbo machines are supported.
- Reads a drive, or a .d64, .d71, .d81 or CMD native (.dnp) image file.
- Packs with greygoo at speed 0.
- Tape: an optimised SlopLoad loader, for speed and to save tape.
- Two kinds of tape: data only, or a self-extracting program that asks for
  the disk to write to while the tape is still loading.
- CMD drives: whoever runs it picks a partition to back up. One partition at
  a time, never a whole device.

Restoring needs no REU: any C64 with a datasette and a drive will do.

## Chunks

The disk is cut into chunks that each stand alone (their own matches and
probabilities), so one bad stretch of tape cannot spoil the rest, and a
stock C64 can unpack each one in place.

- A chunk covers up to 2048 sectors in the disk's order, of which up to
  200 hold data. **Blank** sectors (bytes 1-255 all alike, one pattern a
  chunk) are only a bit in a map: a nearly empty disk takes minutes, not
  hours, to pack at 1 MHz.
- The payload that is packed: the map (a bit a sector, 1 = blank), the
  data sectors' link tracks, their link sectors, then their 254-byte
  rests. The data sectors go in the order their links chain them, else
  the lowest not yet taken. The restorer finds that order again from the
  links, so it costs no tape.
- Measured on six disks with the real packer: track order 372,333 bytes;
  chained 369,119; chained with the links apart 364,370 (-2.1%). 100
  sectors a chunk: +2%. 250: too big for a 512 KB REU (and 200 for the
  memory of a C64 that unpacks it in place).
- A chunk that does not pack is stored as it is. So is every one if the
  user wants no packing (`plain`, from release 1.2): the descriptor says
  which it is, and the restorer always knew both.
- CRC-16 (CCITT, start $ffff) of the stream and of the payload.
- Track 1 has a blank pattern of its own in the descriptor: a 1541's
  format fills that track with `00 01 01...` and the others with
  `4b 01 01...` (a 1571 and a 1581 fill with 0).
- With unused blocks left out (bit 0 of the disk block's flags) the map
  means "not on this tape": the restorer leaves those blocks alone, and a
  used block that is blank travels as data.

## Pulses

A pulse is (m + 2k)h + 8 cycles for class k = 0 to 5. The loader counts
quanta of h, measured on each block's pilot, so a deck's speed and PAL or
NTSC need no setting; each class is read right to within h either way.
The 8 comes free from the order of the interrupt's first instructions.

Packed data is as good as random, so one fixed code fits it: class k = k
zeros and a one; class 5 = five zeros. (SlopLoad picks a key and a pulse
set a block, for unpacked programs.)

| speed | m | h | shortest | bytes a second (PAL, random data) |
|---|---|---|---|---|
| SAFE   | 2 | 100 | 208 | 594 |
| NORMAL | 2 |  80 | 168 | 738 |
| FAST   | 3 |  55 | 173 | 853 |
| TURBO  | 4 |  40 | 168 | 972 |
| (show) | 2 | 124 | 256 | 481: for blocks read with the screen on |

SlopLoad with the screen off: 670 at its speed 0 (+-76), 793 at 5 (+-56).
168 cycles is its shortest pulse too: what real decks carry.

## Blocks

Pilot (4h + 8), sync (10h + 8), an 8-byte header in the m = 4 set, a pad
byte $01, the data, an xor check. A code left unfinished at the end of the
header or the block is finished with a one. A block ends on a page.

Header: id, sequence (2), load address (2), pages, flags, check (all 8
xor to $a5). A one is written after leftover zeros, unless the last pulse
was a five-zero one that ended the data exactly. Flags: 0-1 m - 2; 2 a long pilot follows, the motor may stop;
3 a chunk's end; 4 the side's end; 5 the last block; 6 the restorer; 7 the
disk's own block.

**A header that is none.** What the loader passes over (the restorer's
bytes when F5 or F7 looks for the disk's block, blocks it already has
after a rewind) looks like a pilot and a sync here and there: 86 times in
the 7 KB of a restorer. The header's sum is one byte, so 1 in 256 of those
is "right". Up to 2026-12-24 the disk's block was known by its flag alone,
and F5 and F7 never found it on 48 of 64 self-restoring tapes at TURBO, 2
of 24 at FAST and 0 of 36 at NORMAL (tapes of the PC model, each with
another id; LOAD read them: it passes nothing over). Now its address has to be right too, and a block
only counts as missed if its number is at most 1,023 past the one wanted.

**A damaged header that fits.** The same one byte lets 1 in 256 damaged
headers through. If its address or its pages were what was hurt, the block
went wherever that said: over the loader, the restorer or page 0, and the
C64 hung (`test_tape.py "a header"`: 1.1's loader does, on all three). From
1.2 a block that begins below `minpg` ($0c00 while the restorer itself
loads, $2800 from then on), has no pages, or goes past $ffff is a tape
error.

**A gap.** A tape that stops in a block leaves noise in the rest of it, and
noise fits the check byte 1 time in 256. The crc of the whole chunk found
that, but only at the chunk's end, and then all of it had to be read again.
From 1.2 the loader looks at timer B's flag, as SlopLoad does from its
1.0-rc25 on: it runs out only after a pulse of more than 17 quanta, and the
longest there is has 14. A gap in a header makes it none, one in the data a
bad block.

**The check byte stays an xor.** SlopLoad's is a sum since 1.0-rc30, as its
two bits a pulse let a lost edge shift a run of equal bytes by whole pairs,
which an xor doesn't see (1 block in 8). Here a lost edge changes how many
bits there are. In 77,000 simulated blocks with one edge lost or one too
many (runs of one, two and eight bytes, and mixed ones) the xor passed 152
wrong ones and the sum 124: 0.2% each, and the chunk's crc is behind both.
So the format is the one of 1.1.

## Packing or not

`askpack` shows what packing can cost before it asks. `depth`, set once at
the start by timing the CPU against the raster, is 255 on a machine of four
times a C64's speed or more and 32 otherwise. That decides what RETURN
means and if the warning shows. The hours are the blocks over 342, rounded
up: 200 blocks took 36 minutes at 1 MHz at the most (the simulator, eleven
parts of real disks), so it is an upper bound. A C128 at 2 MHz gets the
warning with the same hours, though it takes less: that was not timed.
`test_sim.py hours` tries all 65,535 numbers of blocks.

## Tapes

- Data: long pilot, the disk's block, long pilot, chunks.
- Self-extracting: a KERNAL file (SlopLoad's stage 1 in it), the core, the
  restorer, its start-up part (2 KB to $2b00, flag 6 as well), the disk's
  block, a pilot of 2 seconds (the tape stops there while the drives are
  looked for), the first chunk's first block at the show speed (it loads
  while the questions are asked), a long pilot, the rest.
- A chunk: its descriptor block, its stream in blocks of 4 KB, a pilot of
  2 seconds (the motor stops there while the disk is written).
- A side's end: a block of 256 bytes to $3100 with the side flag, then a
  pilot to stop in. The chunk that did not fit starts the next side.
- Numbers (format 2, from release 1.1): a chunk's first block is the disk's
  own block + 1 + 16 x the chunk, whatever was written before it and on
  whatever tape; it has 15 at most. A side's end has the number of the chunk
  that comes next. So a chunk can be written again on the next side and be
  known for what it is. In format 1 the numbers ran straight on, the side's
  end took one too, and a side whose last chunks were lost could not be
  followed by another. The disk's block says which it is. The restorer
  reads both; 1.0's stops with an error at the second chunk of a format 2
  tape.

## As dense as it can be, and as safe

The aim: pack a disk as hard as the machine at hand can, then save it as
densely as is still reliable. What was measured (2026-12-24):

The packer, on 12 parts of real disks, against native/'s own settings (two
passes, 32 places looked at for a match): 156,239 bytes.

| | bytes | time at 64 MHz (simulator) |
|---|---|---|
| greygoo --speed 0 on the PC | -2.35% | |
| **255 places, 32 more once a match has 16 bytes** | **-1.15%** | **x 1.7** |
| 255 places | -1.17% | x 3.5, up to x 5 for a part that packs well |
| 1,024 places | -1.29% | |
| three passes; six | -0.03%; -0.06% | x 1.5; x 3 |

- So a machine of four times a C64's speed or more looks at 255 places
  (`depth`, set in `init.asm` by counting a loop against the raster: a
  turbo that can't be switched counts too). At 1 MHz it stays at 32: a
  third as long again, on top of two hours a disk, for 1.15%.
- The search is this program's own (`walk.asm`, in place of native's
  `walk`), with the same answers. A place in the chain is compared in full
  only if it has the two bytes a match one longer than the best so far
  would end in: nine in ten have not, and cost 13 accesses to the REU's
  registers, not 18, and 4 bytes, not 2 and all that match. The table has
  where the next place is, not how far back. 19 parts of nine real disks:
  every stream the same byte for byte, 10% less time at 1 MHz (18% on the
  slowest) and about 22% less at 64 MHz, where the wait for the REU and
  its registers is four fifths of it.
- Both checksums of a part are worked out at the packer's speed, and so is
  the restorer's of what it unpacked: 5 and 3 seconds less for a disk of
  320 blocks on an Ultimate.
- Half of what the PC still has over it is in parts that pack to 3 KB: a
  few hundred bytes each.
- The packer's room for a stream ended with a 512 KB REU, at 37,888 bytes;
  a full part that packs to more was stored. With a larger REU it goes on
  into the next bank (`more`, `reutop`). Of 31 full parts of real disks 4
  were such. An REU's address comes round to 0 at 512 KB within one
  transfer, so a page that lies across that place is fetched in two
  (`past`).

The tape:

- The pulse code is within 0.4% of what pulses of NORMAL's lengths can
  carry at best, and within 3% of TURBO's. What is left to choose is the
  lengths, and that is the speed the user picks.
- A chunk's blocks have 1% of pilots and headers. The 2 seconds at each
  stop are the KERNAL's own between a header and its file: a motor has to
  come up to speed. They stay.
- The first 10 seconds stay too: a cassette's leader takes no signal.
- The slow show part was 12 KB. One block does: the tape still runs while
  the questions are asked. 6 to 14 seconds less, by the speed.
- Packing the restorer (9.5 KB to 6) would save 4 seconds, but it takes 17
  to unpack at 1 MHz, and the tape would have to stop for that. Not done.

Ten real disks at NORMAL, before and after: data tapes 791 to 753 seconds
(-4.8%), self-restoring ones 1,149 to 1,051 (-8.6%).

## The writer

A chunk is first turned into pulses, a byte each, in the REU's banks 1 to
5 (at top speed). One loop then plays them at 1 MHz, screen and interrupts
off: a DMA of one byte a pulse, 68 + 5(ta + tb) cycles from two tables.
Measured in VICE: every pilot within 1 cycle of its nominal length.

A chunk has to be made whole before it goes out: only then is it known if
it fits the side. A packed one has 4.1 pulses a byte and always fits banks 1
to 5. A stored one can have up to 8 (many 1 bits), but then the packer's
banks 6 and 7 are free, and it may go on into those. (From 1.2 a part can
be all ones, with the packing left out: 411,648 pulses for a full one, and
banks 1 to 7 up to $7000 have room for 421,888.) Before 2026-12-25 it
went out in two parts; if the second did not fit the side, the blocks of the
first came again on the next side with other data under their numbers, and
the restore could not get past them. (`test_sim.py room`: with 77 to 79% of
1 bits, which only a 512 KB REU leaves unpacked.) The first chunk of all, or
of a side, may still go in two parts: a side is longer than that.

STOP on the deck is seen within a pulse. The program asks if the side has
run to its end. If not, the whole chunk is written again after RECORD and
PLAY, and the loader skips the cut one. If it has, the side's end is read
back.

## The end of a side

The C64 has no way to know that a tape has run out: the deck's keys stay
down, the motor line says nothing, and it can't read while it records. It
counts seconds against the minutes a side that were typed in, and cassettes
are longer or shorter than they say. A chunk written over the leader is
lost, and until 1.1 only a check of the finished backup showed it.

So `side.asm` has the end of each side read back before the next tape goes
in, and the next side begins with the first chunk that did not come through.

- `skeep` keeps 8 bytes a chunk in the REU's bank 0 from $f000 on: where the
  walk over the disk was, how many blocks could not be read, and the side's
  seconds as it went to tape. From those the program can go back to any
  chunk: a disk's blocks are read again, a file is opened again and skipped.
- `turn` takes chunks from the last one back until they come to 240 seconds
  (60 chunks at most, none before the side's first), and says how many
  minutes to wind.
- The restorer does the reading, as it will have to some day. It takes the
  program's place as for F7, with `vfy.asm` (1 KB, kept in the RAM under the
  I/O) in place of its start. Each chunk has to have its number and the
  stream's crc right. Nothing is unpacked: what was packed was right when it
  was written, and the crc says it is the same.
- It stops at the first chunk that is not there. Silence is the end: about
  40 seconds without a block after it was wound back, about 25 between two
  chunks. If nothing came at all it takes twice as many chunks, as often as
  it needs to, back to the side's first.
- An error in the middle is read again if the user says so. If not, that
  chunk and all after it go on the next side.
- Then memory comes back from the REU (bank 1: what lay there is only
  pulses, made again from the stream). If nothing was lost, what is packed
  already goes out; else the walk goes back.
- After the disk's last chunk the same is done if the side is within 300
  seconds of its end, or longer than 1,500 where no minutes were given.

The restorer, for its part, takes silence for the end of a side. `quiet`
counts the raster going round with no new header: 100 seconds before the
first block of a side (a leader, and a tape not wound quite back), 30 after
one. Then it asks for the next side, where it used to wait for ever.

`test_sides.py` records each side on a tape of its own, cuts them where they
might run out, plays them back to the program and restores the disk from
what is left.

## CMD drives

- After the list of drives (below), `G-P` tells a CMD drive from the
  others: 30 bytes or more, the type first. Others send an error message,
  which is shorter. The command always ends in a return.
- `$=P` is the list. The backup prints it as it comes; the restorer takes
  the numbers from it and asks `G-P` about each.
- `C`, a shifted P, the number: selects one. Not sent for the partition
  the drive is at, so its current directory stays.
- Types 2 to 5 (1541, 1571, 1581, 1581 for CP/M) are believed. Type 1 is
  looked at by block reads: an SD2IEC says 1 for a mounted image as well
  (from its documentation; not tried).
- `U0>M1` is not sent to a CMD drive, and its format is not trusted to
  blank the blocks.
- The restorer offers only partitions of the backup's kind; a native one
  must have as many tracks or more.
- A partition's size in `G-P` is in blocks of 512 bytes on an HD and an FD,
  in pages of 256 on a RAMLink and a RAMDrive. Until 2026-12-24 both
  programs took all of them as 512, so a RAMLink's native partition seemed
  twice its size. `ramdos` asks which it is. `test_sim.py` tries every size
  of 1 to 255 tracks, and one unit more and less, in both.

## Finding the drives

`setup.asm`, before anything is written. A drive is there if it answers
LISTEN with a secondary address ($90 bit 7 clear), 8 to 30. What it is, in
this order:

1. `X?`: an SD2IEC says so in words (`SD2IEC` or `UIEC`). It comes first,
   as an SD2IEC makes up answers to memory reads. A real drive says 31.
2. Memory at $fea0: `CMD HD`, `CMD FD`, `CMD RL` or `CMD RD`.
3. Memory at $e5c0: a 1541, 1570 or 1571 has its number in its start-up
   message there. At $a6e4: a 1581.
4. `G-P` answered: CMD. The start-up message (`UI`), if a number is in it.
5. Else "Other": offered for both, and it is up to the user.

The addresses in 2 and 3, and the sizes above, are facts found by looking
at what CMD's own copy programs ask a drive. None of their code is here.
The SD2IEC's answers are from its documentation.

An SD2IEC gets image files only, by choice. The names have at
most 12 letters before the dot, as its FAT card and `CD` like them.

This code and the opening of the target are the restorer's start-up part.
It lies where the packed data goes ($2b00), so it is gone once the tape
runs on: nothing after that may ask for a drive again.

## Writing

- The restorer sends `I0` at the end and waits for the answer. A 1581
  keeps the last track in its own memory: without this, "DONE" came 20
  sectors too early (found on a true-drive 1581 in VICE).
- `I0` makes it read its directory again, and that track then waits in its
  memory for a few seconds more. An image file closed so and switched off at
  once was left open in the directory, with no blocks. So a block of
  track 1 is read as well: the 1581 writes the directory before it moves.
- After its own format (not on a CMD drive) blanks that match the fill
  are not written.

## The fast writer

A block through the KERNAL takes about 850 ms on a 1541: the DOS writes it,
waits a turn, reads it back and waits again. `drive.asm` is 512 bytes that
run as a job ($e0) in the drive's buffers 2 and 3; `fast.asm` is the C64's
side.

- The C64 makes each sector's GCR and sends it as it lies on the disk. The
  drive waits for the header, compares it byte for byte and writes.
- A track's sectors are written 8 to 13 apart, by the zone and the CPU, so
  the next one is ready as the last is written: about 125 ms a block.
- Then the drive reads the whole track back in one turn and sends 2 bytes
  of each header and 2 sums of each data block; the C64 compares them with
  its own. A wrong sector is written again, three times at most. If it is
  still wrong, all of the chunk is written the KERNAL's way.
- The sums leave out the block's last 2 bytes, which hold no data: the DOS
  cuts a block it wrote short there.
- The C64 clocks both directions, and the drive answers each edge within 14
  cycles. Bad lines do no harm. ATN ends the drive's code at any point.
- It is sent only to a drive whose ROM has the 1541's bytes at $f969 (where
  a job ends), for a disk of 35 tracks a side, never to a CMD drive.
- "Busy" at a job's start lasts 6 to 13 ms. The C64 looks 3 ms after it
  asked. At 1 ms it missed a quarter of the starts where the head was on
  the track already (75 of 300; with this, none).
- A write-protected disk is left alone by a check in the drive's code. The
  KERNAL's way then reports it.

## Back to the menu

F5 and F7 put the restorer in this program's place. With an REU, memory
from $0002 to $ceff goes to its bank 1 first, and 192 bytes at $2900 bring
it back when the restorer is done.

## The deck's keys

The C64 has one line for all of the deck's keys, so REWIND, PLAY and a
switch that sticks look the same. So: the motor runs with any key down
while the tape is set; SPACE; every key up; then RECORD. Where the line
says "down" and it isn't, SPACE goes on.

"Up" and "down" both have to hold for 20 frames (0.4 s on PAL), looked at
all the time and counted by the raster, so a fast CPU waits as long. Until
2026-12-24 one look that found the line down was RECORD and PLAY, and SPACE
was too: on a real deck a backup went off by itself after SPACE. SPACE now
counts only where the switch has been seen to stick, and each question
first waits until SPACE has been let go, because the KERNAL repeats it
after a third of a second. (Nothing was lost: the writer looks at the line
as well, and stopped at its first pulse.)

## The screens

Text mode, the ROM's set with small letters, no raster work. Every page
has the same bar (rows 0-2, half blocks above and below the text), a line
at row 22 and the key that goes on at row 23. `look.asm` draws them for
the backup program, `print` in `restore.asm` for the restorer: a text is
its place, its colour in the place's top four bits, its screen codes, and
$fe for a run. A page's name is as wide as the widest and goes over the
one before it as the beam leaves the picture, so the bar never blinks: it
is in 29 lines later (PAL and NTSC), and the bar's text is 60 lines on or
more.

## A backup with no drive for it

What if the backup is of a 1571, a 1581 or a CMD native partition, and there
is no such drive to restore it to? Before the list of drives, the disk was
refused only after the first chunk had loaded, or an image file was begun on
a disk too small for it. Now a drive that can't take the backup can't be
chosen, and the page says what would.

## Every byte that passes is read

The drive's port holds the byte from the disk until it is read (the DOS has
the 6522's latch on). `drive.asm` let a header's second byte go by with
`bvc *` and `clv` only, and took the next two: it got the second again, and
not the third. On an Ultimate 64 (2026-12-24) one block of track 1
was found right, by chance, and the others not, three times over, so the
whole disk went the KERNAL's way. All of them had been written right.
VICE has no such latch and showed nothing. `tools/latchvice.py` builds one
that has, and with it the old code fails as the Ultimate did.
Now the second and third bytes are taken. They have the header's checksum
in them, another for each sector of a track.

## Half a "0" from the drive

"00, OK,00,00" can come with `$cc` for its first character. After a
message's last byte the KERNAL lets DATA go for a moment before it says
UNTALK. The drive takes that for "go on", and shifts the first bits of the
next message's "0" out of the place it keeps it in (`$0243`); then ATN stops
it. `$30` shifted twice is `$cc`, and it comes at the next question. An
error puts its own number there, so only an "ok" can be hurt. Of 80 runs
that wrote an image file on a 1571, 10 were stopped by it, and one of 39 on
a 1581. `status` goes by the "K" of "OK" now, and takes any other message
that has no number for an error. The image writer also asked a second time
before it showed what was wrong, and so showed "ok": it asks once now.

## The drive's last bit

The drive sends its sums a bit at a time, each on an edge of the C64's
clock, and holds the last one for a time only: nothing comes after it. It
was 100 cycles. The C64 reads 58 cycles after its edge, 101 with a bad line
in between, and a 1571 runs this at 2 MHz: 4 of 60 fetches had that bit
wrong there (`test_fast.py "sums, 1571"`). The sector was right on the
disk; it was written again, and if the same happened twice the rest of the
disk went the KERNAL's way. Now it holds 270 cycles: 150 us at 2 MHz, 300
at 1, and the C64 waits 350 before it takes DATA for an answer.

## The fast reader

A stock 1541 hands over a block through the KERNAL in two thirds of a
second. `dread.asm` is 384 bytes that run as a job in the drive, as the
fast writer's do; `fread.asm` is the C64's side. It lies at $ad00, with
`side.asm` behind it, which the packer leaves alone, and keeps a track at $8000, where the packer's
tables come later, so each chunk begins with none.

- The C64 sends 64 bytes that say which sectors of the track it wants:
  one for each value of the six bits of a header that tell the sector, so
  the drive decodes nothing. It takes whichever wanted one comes by next.
- A sector goes over as it lies on the disk: 8 bytes of its header and 323
  of its data block. The C64 clocks each bit with an edge of CLK and reads
  DATA 24 cycles later; the drive answers within 17. In the emulator a 1541
  may take 4 cycles longer for each bit with a PAL C64 and 2 with an NTSC
  one; at 6 and 4 bits are lost, and the KERNAL reads the disk.
- The C64 decodes as the bits come in: a code's five bits are shifted into
  the address its nibble is read from (`rloop` in `dtbuild.py` lays out the
  40 bits of four bytes and counts the cycles).
- A sector counts only if every code is a real one, the header is that of
  a wanted sector of this track and disk, and both checksums are right. So
  a bit lost on the way is seen, which the KERNAL's way never does.
- What did not come right gets a second go. After that, and for any other
  drive, a track over 35 on a 1541 disk, or a drive that turns the code
  down (the fast writer's check), the KERNAL reads it. That way counts the
  bad ones and says what is wrong with the drive, as before.
- An edge more than there are bits ends a sector: the drive then says it is
  busy, and waits for CLK to be let go. No side counts time there, so the
  C64 may stop at any place (an Ultimate's menu, say).
- The KERNAL's reads go to the drive's buffers where the code is, so it is
  sent again after one.
- If the first three tracks all bring nothing, it is not tried again for
  this backup.

## Reading

- A block is read up to four times. If the drive's last word was 20 to 29
  the block is bad: zeros, and counted. Anything else (74, or no answer) is
  the drive's trouble: "The drive is off, or has no disk", and the block
  again when RETURN is pressed.
- `present` asks LISTEN before any command: a TALK to a drive that is not
  there hangs in the KERNAL for ever when another drive is on the bus.
- `U0>M1` (a 1571's two sides) is not sent to a 1570. VICE's one, with its
  own ROM, stops in the middle of an answer after it, from BASIC too, and
  the program waited for ever at "Drive (8)?". Whether a real 1570 does is
  not known; it has one head, and needs no such command.
- An image file is opened as `0:name`, so a name that begins with `$` or
  `#` is a file. The restorer writes one by its bare name, and there such a
  name is the directory or a buffer ("74, DRIVE NOT READY"), so the backup
  puts a dot for that first sign (`test_sim.py names`).
- After a partition number that is not there, RETURN takes the current one,
  and what is known of that is asked for again: its size was the wrong
  number's, which showed where a partition's own map does not give it (0
  tracks backed up, and "Done").

## A turbo set by hand

The tape is written by counted cycles at 1 MHz. `init` times the raster
again after `slow`: 18 or 19 turns is 1 MHz, 28 or more is a processor the
program can't slow, and then F1 and F3 are off and the menu says why
(`test_sim.py byhand`: 2 to 64 MHz, from 8 places in a frame each).

## The motor

The KERNAL's interrupt starts the motor whenever a key on the deck goes
down after all were up ($c0). RECORD and PLAY are pressed long before there
is anything to write, so `motoff` sets $c0 and the motor bit after each
such wait, and in every tick of the packer.

## What the tests cover

VICE 3.10, and 3.11 from release 1.0 on. Each case of a backup compares the
recorded tape with the PC model's block for block: number, address, flags,
length, speed and pilot, and every byte of the disk's block. 160 small
faults were planted one at a time (a branch turned round, a constant plus
one, a store left out), each given to the tests that run its line;
BUILDING.md's list of tests is what came of it. Of 6,472 instructions the
tests run 6,205; the rest are mostly the ways of a tape error on a
self-restoring tape and of a machine without a drive.

On real hardware (an Ultimate 64 with a datasette, a JiffyDOS ROM in its
1541) one NORMAL tape was written, checked without an error and restored
onto a disk of other data (2026-12-23), and a self-restoring one loaded with
the stock KERNAL, its drive picked from the list, and restored (2026-12-24):
683 blocks read back each time, 0 differ, both written through the KERNAL's
way. The fast reader, the fast writer as it is now, FAST and TURBO have not
run there, nor has anything built since. An SD2IEC is VICE's host folder on
the bus, with an SD2IEC's answer to `X?` put in; a CMD HD's, RAMLink's and
RAMDrive's names are put in too. CMD drives are VICE's virtual FD-2000 and
HD, not their ROMs, and it won't select a CP/M partition. No Ultimate or
Chameleon turbo in VICE. A SuperCPU has no tape port there (or in life).

Noise on every edge, one sigma, at which a tape of 60 sectors still
loaded, and the next step up that failed: SAFE 16 (20), NORMAL 12 (16),
FAST 8 (10), TURBO 4 (6). Speed 6% off either way and 1.5% wow: all load.
