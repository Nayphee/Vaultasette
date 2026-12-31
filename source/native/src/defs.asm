; ------------------------------------------------------------
; greygoo's packer for a C64 with an REU: the memory map
; Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib licence: see LICENSE.
;
; REU (512 KB), by bank:
;   0    the program             1    its differences (byte i+1 less byte i)
;   2-3  for each position, the distance back to the last place with the
;        same two bytes (0: none)
;   4-5  the same for the differences
;   6-7  first the last place of each byte pair (while 2-5 are made), then
;        the probabilities kept every 1 KB by the first pass, 7 pages
;        each, and the packed stream after them
; the C64 runs with BASIC out and the KERNAL and I/O in ($01 = $36)
; ------------------------------------------------------------
kk      = {K}           ; states a position
kchain  = {CHAIN}       ; candidates tried a position
klook   = {LOOK}        ; positions looked at again by the next window
kdense  = {DENSE}       ; every length up to here, then only the longest
kprune  = {PRUNE}       ; states dearer than this over the cheapest are left out

; zero page ($02-$8f: BASIC's, which the packer never goes back to)
n       = $02           ; (2) the program's length
s       = $04           ; (2) the window's first position
q       = $06           ; the position in the window
wend    = $07           ; the window's end
mx      = $08           ; the longest token from here
c0      = $09           ; the byte here
ip      = $0a           ; (2) the position in the program: s + q
cl      = $0c           ; a candidate's cost
ch      = $0d
nk      = $0e           ; its state: the kinds (0-3), the slot it came from (4-6)
rl      = $0f           ; its last offset
rh      = $10
tl      = $11           ; its token's length
wl      = $12           ; (take) the dearest slot's cost
wh      = $13
lowl    = $14           ; the cheapest state here
lowh    = $15
scl     = $16           ; the state being worked on: its cost
sch     = $17
sh      = $18           ; its kinds
srl     = $19           ; its last offset
srh     = $1a
nkb     = $1b           ; its slot and the kinds shifted up for the next token
mb      = $1c           ; the byte at the last offset back
bnl     = $1d           ; the cheapest start of a near byte or a delta match
bnh     = $1e
bnk     = $1f
bml     = $20           ; and of a new match
bmh     = $21
bmk     = $22
pll     = $23           ; the byte's price as a plain literal
plh     = $24
mll     = $25           ; and as a literal after the match byte mlb
mlh     = $26
mlb     = $27
mlok    = $28           ; (mll, mlh and mlb are set)
bl      = $29           ; a run of lengths: the cost without the length's
bh      = $2a
lim     = $2b           ; its last length
hi      = $2c           ; the longest length of the candidate
lo      = $2d           ; the shortest not yet tried
b0l     = $2e           ; the base by the offset's length class
b0h     = $2f
b1l     = $30
b1h     = $31
b2l     = $32
b2h     = $33
jl      = $34           ; a candidate's place
jh      = $35
best    = $36           ; the longest match so far
left    = $37           ; candidates left to try
maxl    = $38
ol      = $39           ; a candidate's offset
oh      = $3a
dist    = $3b           ; (2) a distance fetched
t0      = $3d
t1      = $3e
t2      = $3f
t3      = $40
p0      = $41           ; (2) pointers
p1      = $43           ; (2)
; the coder
pp      = $45           ; (2) the page of the probability in use (low byte 0)
final   = $47           ; not 0: the pass that writes
ebit    = $48
prob    = $49
plo     = $4a
phi     = $4b
rgh     = $4c           ; the range, bits 23-16
rgm     = $4d           ;            15-8
lwh     = $4e           ; the low end, bits 23-16
lwm     = $4f           ;              15-8
obyte   = $50           ; the bits shifted out of it
obits   = $51           ; how many until they are a byte
ocarry  = $52
cache   = $53           ; the last byte, held back for a carry
cached  = $54
ffrun   = $55           ; (2) and the $ff bytes after it
obytes  = $57           ; (2) bytes shifted out in all
ehist   = $59           ; the coder's own state: the last two kinds
erl     = $5a           ; the last offset
erh     = $5b
epl     = $5c           ; the position
eph     = $5d
kind    = $5e           ; the token being coded
ebyte   = $5f
embyte  = $60
eoff    = $61           ; (2)
elen    = $63
ev      = $64
val     = $65           ; (2)
cnt     = $67
row     = $68
exl     = $69           ; the furthest the output runs ahead of the stream read
exh     = $6a
outp    = $6b           ; (3) where the stream goes in the REU
obufn   = $6e           ; bytes in its buffer
outbeg  = $6f           ; (3) its start
total   = $72           ; (2) its length
npath   = $74
stopq   = $75
esx     = $76
esy     = $77
snapp   = $78           ; (2) a set of probabilities' place in the REU, bits 8-23
cbank   = $7a           ; the chain walker: the bytes' bank
dbank   = $7b           ;                   the distances' bank
vadj    = $7c           ; how far past a difference the REU's address stops
err     = $7d           ; what went wrong

; tables
prob0   = $5000         ; the probabilities, laid out as the unpacker's:
mlit    = prob0         ;   matched literals by the match bit (2 pages)
lit     = prob0+$200    ;   plain literals
small   = prob0+$300    ;   isM 0-15, lengths' unaries 32-63, isNear 128+, isRep $e1+
lmant   = prob0+$400    ;   lengths' mantissas (repeats' at 128)
offp    = prob0+$500    ;   offset slot trees, mantissas at 128
dpage   = prob0+$600    ;   a delta match's delta
nprob   = 7
avg     = $5700         ; the same, as the prices take them
amlit   = avg
alit    = avg+$200
asmall  = avg+$300
almant  = avg+$400
aoffp   = avg+$500
adpage  = avg+$600
litl    = $5e00         ; a literal's price by tree node (512 each)
lith    = $6000
dll     = $6200         ; a delta's
dlh     = $6400
lenml   = $6600         ; lengths' prices: new matches (by the length less one)
lenmh   = $6700
lenrl   = $6800         ;                  repeats (by the length)
lenrh   = $6900
cost0   = $6a00         ; the price of a 0 by probability
cost1   = $6b00         ;               a 1
up0     = $6c00         ; the probability after a 0
up1     = $6d00         ;                   after a 1
slotc   = $6e00         ; an offset slot's price: 128 + 16 * class + slot
omc     = $6f00         ; an offset mantissa's: 8 * slot + its first 3 bits
lmm     = $6f80         ; a length mantissa's, new matches
lmr     = $6fc0         ;                      repeats
plt     = $7000         ; by the last two kinds: a literal,
prt     = $7010         ;   a repeat,
pnt     = $7020         ;   a near byte or delta match,
pmt     = $7030         ;   a new match
worstl  = $7100         ; the dearest state a position keeps
worsth  = $7200
dwin    = $7400         ; the program from s (and 16 bytes before it)
dwinb   = dwin-16
fwin    = $7500         ; its differences
pathq   = $7600         ; the way back through the window
pathx   = $7700
iob     = $7800         ; (2 pages)
dbuf    = $7a00         ; (2 pages)
obuf    = $7c00
oldzp   = $7d00         ; BASIC's zero page while we run
inbuf   = $7e01         ; a line typed, or the drive's message
stcl    = $8000         ; the states, a page a field and slot: cost
stch    = stcl+$100*kk
strl    = stch+$100*kk  ; last offset
strh    = strl+$100*kk
stnk    = strh+$100*kk  ; kinds and the slot it came from
sttl    = stnk+$100*kk  ; its token's length

; the REU's registers
rstat   = $df00
rcmd    = $df01
rc64    = $df02
rreu    = $df04
rlen    = $df07
rmask   = $df09
rctl    = $df0a
stash   = $90
fetch   = $91
swap    = $92
verify  = $93
