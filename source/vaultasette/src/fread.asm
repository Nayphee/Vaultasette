; ------------------------------------------------------------
; the fast reader: a 1541's, 1570's or 1571's disk a track at a time, by code
; of our own in the drive (dread.asm). it lies at $ad00, which the packer
; leaves alone, and keeps the track at $8000, where the packer's tables come
; later: each chunk begins with none (frnew)
;   a sector comes as it lies on the disk, and is decoded as its bits come in.
; it counts only if every code in it is one, its header is that of a sector of
; this track and disk that is wanted, and both checksums are right. so what
; goes wrong on the way is seen too (nothing sees that the KERNAL's way).
; whatever does not come right after two goes, and any other drive or track,
; is read the KERNAL's way, which counts the bad ones and says what is wrong
;   the bus: the C64 clocks each bit with CLK. nothing here is timed by the
; drive, so bad lines do no harm; the interrupts are off, the CPU at 1 MHz
; ------------------------------------------------------------
fbt     = $55           ; (the packer's zero page: it is not at work)
fcnt    = $56
frv     = $57           ; a byte: its high nibble, its low one
frw     = $58
frbh    = $59           ; all of those together: bits where none can be mean
frbl    = $5a           ; that there was a code that is none
frck    = $5b
frsc    = $5c           ; the sector
frno    = $5d           ; how many are to come
frgo    = $5e           ; goes left
frc     = $8000         ; the track
frdum   = $9500         ; (for one that is not wanted)
frwant  = $bbc0         ; (64) dread.asm's want
frlo    = $bc00         ; nibbles by the last five bits read (as they come: a
frhi    = $bd00         ; bit of 0 leaves DATA high)

        *=$ad00
; frsec: the walk's sector to secbuf.  c set: not this way
frsec   jmp frsec1
; frnew: nothing here, nothing in the drive (a chunk's start)
frnew   jmp frnew1
frkrn   byte 0          ; not 0: the drive has our code. (its buffers are used
                        ; for what the KERNAL reads: 0 again then)
; and side.asm's, which lies behind
skeep   jmp skeep1
sktime  jmp sktime1
sendck  jmp sendck1
turn    jmp turn1
sfirst  word 0          ; the side's first chunk
sidn    byte 0          ; sides that are full

frsec1  lda froff
        ora pcur
        bne @no
        lda dkind
        beq @k41
        cmp #k_1571
        bne @no
        beq @k71                ; (always)
@k41    lda wk
        cmp #36
        bcs @no
@k71    lda wk
        cmp frtr
        beq @have
        jsr frtrk
@have   ldx wk+1
        lda frst,x
        cmp #2
        bne @no
        txa
        clc
        adc #>frc
        sta @c+2
        ldy #0
@c      lda frc,y
        sta secbuf,y
        iny
        bne @c
        clc
        rts
@no     lda #0
        sta frkrn
        sec
        rts

frnew1  lda #0
        sta frtr
        sta frkrn
        ldx lba                 ; the disk's start: this way may be tried again
        bne @s
        ldx lba+1
        bne @s
        sta froff
        sta frbad
@s      tax
@t      txa
        eor #$ff
        and #31
        tay
        lda frdec,y
        bmi @n
        sta frlo,x
        asl a
        asl a
        asl a
        asl a
        sta frhi,x
        inx
        bne @t
        rts
@n      lda #$f0                ; (no code)
        sta frlo,x
        lda #$0f
        sta frhi,x
        inx
        bne @t
        rts

; frtrk: the walk's track, from the walk's sector on: those that come right
;        are 2 in frst
frtrk   lda wk
        sta frtr
        sta ftrk
        ldx #20
        lda #0
@c      sta frst,x
        dex
        bpl @c
        lda wk+1                ; which: all, or those in use
        pha
        lda wk
        ldx dkind
        jsr spt
        sta frn
@w      lda leave
        beq @y
        jsr unused
        bcs @n
@y      ldx wk+1
        lda #1
        sta frst,x
@n      inc wk+1
        lda wk+1
        cmp frn
        bne @w
        pla
        sta wk+1
        lda frkrn
        bne @go
        jsr frput
        bcs @x
@go     lda #2
        sta frgo
@r      jsr frjob
        bcc @x
        dec frgo
        bne @r
@x      ldx #20                 ; did any come?
@a      lda frst,x
        cmp #2
        beq @ok
        dex
        bpl @a
        inc frbad               ; the first three tracks with none: no more of
        lda frbad               ; this. (once it has worked, a track with none
        cmp #3                  ; is a bad one: it goes on)
        bne @g
        sta froff
@g      rts
@ok     lda #$80
        sta frbad
        rts

; frjob: a go at the sectors that are 1 in frst.  c clear: none of them left
frjob   ldx #63
        lda #0
@z      sta frwant,x
        dex
        bpl @z
        ldy #20
@m      lda frst,y
        cmp #1
        bne @mn
        inc frwant
        tya
        and #15
        tax
        tya
        and #16
        asl a
        ora fgcr,x
        tax
        inc frwant,x
@mn     dey
        bpl @m
        lda frwant
        sta frno
        clc
        beq @r
        jsr fjob                ; (the interrupts are off from here, the KERNAL
        bcs @x                  ; out)
        jsr frdy
        bcs @x
        ldy #<frwant
        lda #>frwant
        jsr fsend
        jsr frel
@n      jsr frdy
        bcs @x
        jsr frpkt
        bcs @x
        dec frno
        bne @n
@x      lda #$36
        sta $01
        cli
        ldx #20
@l      lda frst,x
        cmp #1
        beq @r                  ; (c set)
        dex
        bpl @l
        clc
@r      rts

; frpkt: a sector from the drive: in its place, and 2 in frst, if it is right.
;        c set: there was none, the drive has ended
frpkt   lda #0
        sta frbh
        sta frbl
        ldx #0                  ; its header
@h      stx frsc
        jsr frbyte
        ldx frsc
        sta frh,x
        inx
        cpx #6
        bne @h
        jsr fr4                 ; (to the byte's end)
        lda frh
        cmp #8
        beq @is
        sec
        rts
@is     ldy #>frdum
        lda frh+1               ; its checksum, this track, this disk?
        eor frh+2
        eor frh+3
        eor frh+4
        eor frh+5
        bne @no
        lda frh+3
        cmp ftrk
        bne @no
        lda frh+4
        cmp frid+1
        bne @no
        lda frh+5
        cmp frid
        bne @no
        ldx frh+2               ; one that is wanted?
        cpx frn
        bcs @no
        lda frst,x
        cmp #1
        bne @no
        stx frsc
        txa
        clc
        adc #>frc
        tay
@no     sty fro0+2
        sty fro1+2
        sty fro2+2
        sty fro3+2
        jsr frbyte              ; its block: 7, (what is no code in the header
        cmp #7                  ; counts against it too)
        beq @sv
        lda #$0f
        sta frbh
@sv     lda #0
        sta frck
        jsr frdat               ; 256 bytes,
        jsr frbyte              ; their sum
        eor frck
        sta frck
        jsr fr4
        lda #$17                ; the last bit has been read: the drive says
        sta $dd00               ; that it is busy
        ldx #8
@w      dex
        bne @w
        lda #$07
        sta $dd00
        lda fro0+2
        cmp #>frdum
        beq @x
        lda frck
        bne @x
        lda frbh
        and #$0f
        bne @x
        lda frbl
        and #$f0
        bne @x
        ldx frsc
        lda #2
        sta frst,x
@x      clc
        rts

; frbyte: a byte of ten bits. fr5, fr4: so many bits, a: the last of them.
;         (one way for every bit: 54 cycles each, where frdat has 28 to 48)
frbyte  jsr fr5
        tay
        lda frhi,y
        sta frv
        ora frbh
        sta frbh
        jsr fr5
        tay
        lda frlo,y
        sta frw
        ora frbl
        sta frbl
        lda frw
        ora frv
        rts
fr4     ldx #4
        byte $2c
fr5     ldx #5
@l      lda $dd00
        and #$17
        eor #$10
        sta $dd00
        ldy #5
@w      dey
        bne @w
        lda $dd00
        asl a
        rol fbt
        dex
        bne @l
        lda fbt
        rts

; frdat: 256 bytes to the page in fro0 to fro3, decoded and summed up on the
;        way, 40 bits a turn (dtbuild.py writes it: rloop)
frdat   ldx #0                  ; (each of its four stores goes on by 4)
        stx fro0+1
        inx
        stx fro1+1
        inx
        stx fro2+1
        ldx #$ff                ; (this one before its store)
        stx fro3+1
        lda #64
        sta fcnt
        ldx #$17
        ldy #$07
;loop

; frput: our code to the drive, if it has the controller we know.  c set: no
frput   ldx #<$f969
        ldy #>$f969
        jsr memrd
        bcs @x
        ldx #7
@c      lda fres,x
        cmp fsig,x
        bne @not
        dex
        bpl @c
        lda #<rdcode
        sta p1
        lda #>rdcode
        sta p1+1
        ldx #$00
        ldy #$05
@s      lda #32
        jsr memw
        bcs @x
        lda p1
        adc #32
        sta p1
        bcc @p
        inc p1+1
@p      lda fmw+3
        clc
        adc #32
        tax
        ldy fmw+4
        bcc @q
        iny
@q      cpx #<rdend
        bne @s
        cpy #>rdend
        bne @s
        ldx #<$0012             ; the disk's id
        ldy #>$0012
        jsr memrd
        bcs @x
        lda fres
        sta frid
        lda fres+1
        sta frid+1
        inc frkrn
@x      rts
@not    lda #$ff
        sta froff
        sec
        rts

froff   byte 0                  ; not 0: not with this drive
frbad   byte 0                  ; tracks with none right; $80: one had some
frtr    byte 0                  ; the track that is here
frn     byte 0                  ; its sectors
frid    byte 0,0
frh     byte 0,0,0,0,0,0        ; a header: 8, sum, sector, track, id (2nd, 1st)
frst    byte 0,0,0,0,0,0,0      ; (21) 0 not wanted, 1 wanted, 2 here
        byte 0,0,0,0,0,0,0
        byte 0,0,0,0,0,0,0
fres    byte 0,0,0,0,0,0,0,0
