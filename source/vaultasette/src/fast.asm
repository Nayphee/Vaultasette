; ------------------------------------------------------------
; the fast writer: a 1541's, 1570's or 1571's disk a track at a time, by code
; of our own in the drive (drive.asm). the C64 makes the GCR and sends it as
; it lies on the disk; when a track's sectors are written, the drive reads
; them all back in one turn and the C64 compares their sums
;   any other drive, or one it fails with: the KERNAL's way (putsec)
; the bus: the C64 clocks each bit with CLK, and gives the drive time for it.
; nothing here is timed by the drive, so bad lines do no harm; the
; interrupts are off, and the CPU at 1 MHz
; ------------------------------------------------------------
fbt     = $55           ; (the unpacker's zero page: it is not at work)
fea     = $56           ; (4) bytes to be made GCR
fs2     = $5a
fcnt    = $5b
fsec    = $5c           ; the sector next
fnum    = $5d           ; the track's sectors
ftry    = $5e
fil     = $5f           ; from one sector to the next
fhi     = ggwork        ; gcr tables: by the high nibble and 6 kinds,
flo     = ggwork+$100   ;             6 kinds by the low one
fwant    = ggwork+$160   ; (21) a track's sectors: their data's number, or $ff
fst     = ggwork+$175   ; (21) 0 not to do, 1 to write, 2 written, 3 right
fk0     = ggwork+$18a   ; (21) what is to come back for each: its header's
fk1     = ggwork+$19f   ;      second and third byte,
fs0     = ggwork+$1b4   ;      the sums of its data
fs1     = ggwork+$1c9
fcb     = ggwork+$1ff   ; a command
fres    = ggwork+$200   ; (84) what came back
fhb     = ggwork+$260   ; (10) the header; and its gcr
feo     = ggwork+$270   ; (5)
fpk     = ggwork+$2b3   ; a packet: 8 bytes of header, 325 of data
fpg     = ggwork+$200   ;           (its first page)

; fastok: c clear: the drive can do it, and has the code
fastok  lda toimg
        ora pcur
        bne @no
        lda ffast
        bmi @no
        lda dh_kind
        beq @k41
        cmp #k_1571
        beq @kok
@no     sec
        rts
@k41    lda dh_trk
        cmp #36
        bcs @no
@kok    ldx #<$f969             ; the same controller as in every ROM of theirs?
        ldy #>$f969
        jsr memrd
        bcs @not
        ldx #7
@c      lda fres,x
        cmp fsig,x
        bne @not
        dex
        bpl @c
        lda #<drvcode           ; the code, 32 bytes a time
        sta p1
        lda #>drvcode
        sta p1+1
        ldx #$00
        ldy #$05
@s      stx fmw+3
        sty fmw+4
        lda #32
        sta fmw+5
        jsr memwr
        bcs @not
        lda p1
        clc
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
@q      cpx #<drvend
        bne @s
        cpy #>drvend
        bne @s
        jsr ftabs
        ldx #<$0012             ; the disk's id
        ldy #>$0012
        jsr memrd
        bcs @not
        lda fres
        sta fhb+5
        lda fres+1
        sta fhb+4
        lda #$08
        sta fhb
        lda #$0f
        sta fhb+6
        sta fhb+7
        clc
        rts
@not    lda #$ff
        sta ffast
        sec
        rts

; wfast: the chunk's sectors, a track at a time.  c set: it failed
wfast   sei
        lda #$35
        sta $01
        lda #0
        sta dnum
        jsr tostart
@trk    ldx #20
        lda #0
        sta fcnt
@c      sta fst,x
        dex
        bpl @c
        jsr showtrk
        lda wk
        sta ftrk
@s      jsr mapbit
        bcs @bl
        ldx wk+1
        lda dnum
        inc dnum
        bcc @m                  ; (always)
@bl     jsr blankq
        bcs @n
        ldx wk+1
        lda #$ff
@m      sta fwant,x
        lda #1
        sta fst,x
        inc fcnt
@n      jsr step
        beq @last
        lda wk+1
        bne @s
        jsr dotrk
        bcc @trk
        rts
@last   jmp dotrk

; dotrk: the sectors marked in fst, to track ftrk.  c set: it failed
dotrk   lda fcnt
        bne @do
        clc
        rts
@do     lda #3
        sta ftry
        lda #0
        sta fgood
        lda ftrk
        sta fhb+3
        ldx dh_kind
        jsr spt
        sta fnum
        ldx #9                  ; how far on the drive is when the next one is
@z      cmp filt,x              ; there: by the track's sectors, and the CPU
        beq @zh
        dex
        dex
        dex
        bne @z
@zh     lda $d031
        cmp #$ff
        beq @zs
        inx
@zs     lda filt+1,x
        sta fil
@again  jsr fjob
        bcc @bx0
        jmp @bad
@bx0
        lda #0
        sta fsec
@nx     ldy fnum                ; the next to write
        ldx fsec
@f      cpx fnum
        bcc @i
        txa
        sbc fnum
        tax
@i      lda fst,x
        cmp #1
        beq @hit
        inx
        dey
        bne @f
        beq @ver                ; (always)
@hit    stx fsec
        jsr mkpkt               ; (while the drive writes the one before)
        lda #1
        jsr fcmd
        bcs @bad
        ldy #<fpk
        lda #>fpk
        jsr fsend
        lda #>(fpk+$100)
        jsr fsend
        jsr frel
        ldx fsec
        inc fst,x
        txa
        clc
        adc fil
        sta fsec
        bne @nx                 ; (always)
@ver    lda fnum
        ora #$80
        jsr fcmd
        bcs @bad
        jsr frdy
        bcs @bad
        jsr fget
        lda #0
        jsr fcmd
        bcs @bad
        ldy fnum                ; every one written: is it there, and right?
        dey
        ldx #0
@v      lda fst,y
        cmp #2
        bne @vn
        jsr found
        beq @ok
        lda #1                  ; no: once more
        inx
        byte $2c
@ok     lda #3
        sta fst,y
        cmp #3
        bne @vn
        sta fgood
@vn     dey
        bpl @v
        txa
        beq @x
        lda fgood               ; (none of them ever: write protected, say.
        beq @bad                ; the KERNAL's way tells the user)
        dec ftry
        beq @bx1
        jmp @again
@bx1
@bad    sec                     ; (fjob has the interrupts off and the I/O in)
        rts
@x      clc
        rts

; found: z set: what came back has sector y with the right sums.  keeps x, y
found   stx fcnt
        ldx #0
@l      lda fres,x
        cmp fk0,y
        bne @n
        lda fres+1,x
        cmp fk1,y
        bne @n
        lda fres+2,x
        cmp fs0,y
        bne @x
        lda fres+3,x
        cmp fs1,y
@x      php
        ldx fcnt
        plp
        rts
@n      inx
        inx
        inx
        inx
        cpx #84
        bne @l
        ldx fcnt                ; (not 0, or z would say yes)
        lda #1
        rts

; fjob: track ftrk's job to the drive, and its code at work.  c set: no
fjob    lda #$36
        sta $01
        cli
        lda ftrk
        sta fjt
        lda #<fjt
        sta p1
        lda #>fjt
        sta p1+1
        ldx #$0a                ; buffer 2's track and sector
        ldy #0
        lda #2
        jsr memw
        bcs @x
        lda #<fje
        sta p1
        lda #>fje
        sta p1+1
        ldx #2                  ; its job
        ldy #0
        lda #1
        jsr memw
@x      sei
        lda #$35
        sta $01
        bcs @r
        ldx #0                  ; (the drive may answer that ATN late)
        ldy #2
@d      dex
        bne @d
        dey
        bne @d
        lda #8                  ; busy: it runs (the motor may have to start)
        sta fcnt
@w      bit $dd00
        bpl @b
        inx
        bne @w
        iny
        bne @w
        dec fcnt
        bne @w
        sec
@r      rts
@b      clc
        rts

; frdy: until the drive is ready.  c set: it is not
frdy    ldx #0
        ldy #0
        lda #5
        sta fcnt
@w      bit $dd00
        bmi @b
        inx
        bne @w
        iny
        bne @w
        dec fcnt
        bne @w
        sec
        rts
@b      clc
        rts

; fcmd: byte a as a command.  c set: the drive is not ready
fcmd    sta fcb
        jsr frdy
        bcs @x
        ldy #<fcb
        lda #>fcb
        jsr fsend
        jsr frel
        clc
@x      rts

; fsend: the bytes from y to the end of page a, two bits a turn: DATA, then an
;        edge of CLK that says so. DATA stands 18 cycles or more after it
fsend   sta @b+2
@b      lda $ff00,y
        sta fbt
        ldx #4
@p      asl fbt
        lda #$07
        bcc @z
        lda #$27
@z      sta $dd00
        eor #$10
        sta $dd00
        nop
        nop
        nop
        asl fbt
        lda #$17
        bcc @y
        lda #$37
@y      sta $dd00
        eor #$10
        sta $dd00
        dex
        bne @p
        iny
        bne @b
        rts
; frel: the lines let go; then time for the drive to say that it is busy
frel    ldx #6
@l      dex
        bne @l
        lda #$07
        sta $dd00
        ldx #30
@m      dex
        bne @m
        rts

; fget: 4 bytes a sector to fres
fget    lda fnum
        asl a
        asl a
        sta fcnt
        ldy #0
@b      ldx #8
@l      lda $dd00
        and #$17
        eor #$10
        sta $dd00
        sty fs2
        ldy #9
@w      dey
        bne @w
        ldy fs2
        lda $dd00
        asl a                   ; (a bit of 0 leaves DATA high)
        rol fbt
        dex
        bne @l
        lda fbt
        eor #$ff
        sta fres,y
        iny
        dec fcnt
        bne @b
        ldx #60                 ; (its last bit: gone by then, drive.asm)
@m2     dex
        bne @m2
        rts

; mkpkt: sector fsec of the track: its header and data as gcr, and what the
;        drive is to say of it
mkpkt   lda fwant,x
        cmp #$ff
        beq @bl
        tax
        jsr datsec
        jmp @have
@bl     jsr blkfill
@have   lda $d031               ; (an Ultimate can do this part faster)
        pha
        cmp #$ff
        beq @u
        lda #$0f
        sta $d031
@u      lda fsec
        sta fhb+2
        eor fhb+3
        eor fhb+4
        eor fhb+5
        sta fhb+1
        lda #<fhb
        sta p0
        lda #>fhb
        sta p0+1
        lda #<fpk
        sta p1
        lda #>fpk
        sta p1+1
        jsr encg
        jsr encg
        ldx fsec
        lda fpk+1               ; (with the header's checksum in them: another
        sta fk0,x               ; for each sector of a track)
        lda fpk+2
        sta fk1,x
        lda #7                  ; the block: 7, the data, its sum, 0, 0
        sta secbuf-1
        ldy #0
        tya
@s      eor secbuf,y
        iny
        bne @s
        sta secbuf+256
        sty secbuf+257
        sty secbuf+258
        lda #<(secbuf-1)
        sta p0
        lda #>(secbuf-1)
        sta p0+1
        lda #<(fpk+8)
        sta p1
        lda #65
        sta fcnt
@g      jsr encg
        dec fcnt
        bne @g
        ldy #0                  ; its sums, as the drive makes them
        sty fs2
        tya
        clc
        ldy #<(fpk+8)
@a      rol a
        eor fpg,y
        tax
        adc fs2
        sta fs2
        txa
        iny
        bne @a
        ldy #2                  ; (all but the block's last two)
@b      rol a
        eor fpg+$100-2,y
        tax
        adc fs2
        sta fs2
        txa
        iny
        bne @b
        ldx fsec
        sta fs0,x
        lda fs2
        sta fs1,x
        pla
        cmp #$ff
        beq @x
        sta $d031
@x      rts

; encg: 4 bytes at p0 as 5 of gcr at p1; both on
encg    ldy #3
@l      lda (p0),y
        sta fea,y
        dey
        bpl @l
        ldx #0
        jsr nib
        lda fhi,x
        ora flo,y
        sta feo
        lda flo+16,y
        sta feo+1
        ldx #1
        jsr nib
        lda fhi+1,x
        ora flo+32,y
        ora feo+1
        sta feo+1
        lda flo+48,y
        sta feo+2
        ldx #2
        jsr nib
        lda fhi+2,x
        ora feo+2
        sta feo+2
        lda fhi+3,x
        ora flo+64,y
        sta feo+3
        ldx #3
        jsr nib
        lda fhi+4,x
        ora feo+3
        sta feo+3
        lda fhi+5,x
        ora flo+80,y
        sta feo+4
        ldy #4
@o      lda feo,y
        sta (p1),y
        dey
        bpl @o
        lda p0
        clc
        adc #4
        sta p0
        bcc @a
        inc p0+1
        clc
@a      lda p1
        adc #5
        sta p1
        bcc @b
        inc p1+1
@b      rts
nib     lda fea,x
        pha
        and #$0f
        tay
        pla
        and #$f0
        tax
        rts

; ftabs: the tables. fhi+k,(n<<4): 0 g<<3, 1 g<<1, 2 g>>1, 3 g<<7, 4 g>>3,
;        5 g<<5; flo+16k,n: 0 g>>2, 1 g<<6, 2 g>>4, 3 g<<4, 4 g<<2, 5 g
ftabs   ldx #15
@n      txa
        asl a
        asl a
        asl a
        asl a
        tay
        lda fgcr,x
        sta flo+80,x
        asl a
        sta fhi+1,y
        asl a
        sta flo+64,x
        asl a
        sta fhi,y
        asl a
        sta flo+48,x
        asl a
        sta fhi+5,y
        asl a
        sta flo+16,x
        asl a
        sta fhi+3,y
        lda fgcr,x
        lsr a
        sta fhi+2,y
        lsr a
        sta flo,x
        lsr a
        sta fhi+4,y
        lsr a
        sta flo+32,x
        dex
        bpl @n
        rts
fgcr    byte $0a,$0b,$12,$13,$0e,$0f,$16,$17,$09,$19,$1a,$1b,$0d,$1d,$1e,$15

; memw: a bytes at p1 to the drive's memory at y/x.  c set: no drive
memw    stx fmw+3
        sty fmw+4
        sta fmw+5
memwr   ldx #15
        jsr $ffc9
        bcs @x
        ldx #0
@a      lda fmw,x
        jsr $ffd2
        inx
        cpx #6
        bne @a
        ldy #0
@b      lda (p1),y
        jsr $ffd2
        iny
        cpy fmw+5
        bne @b
        jsr $ffcc
        clc
@x      rts
; memrd: 8 bytes from the drive's memory at y/x to fres.  c set: no drive
memrd   stx fmr+3
        sty fmr+4
        ldx #15
        jsr $ffc9
        bcs @x
        ldx #0
@a      lda fmr,x
        jsr $ffd2
        inx
        cpx #7
        bne @a
        jsr $ffcc
        ldx #15
        jsr $ffc6
        bcs @x
        ldy #0
@b      jsr $ffcf
        cpy #8
        bcs @c
        sta fres,y
@c      iny
        beq @d
        jsr $ffb7
        beq @b
@d      jsr $ffcc
        clc
@x      rts
fmw     byte $4d,$2d,$57,0,0,0
fmr     byte $4d,$2d,$52,0,0,8,13
fsig    byte $a4,$3f,$99,$00,$00,$a5,$50,$f0
fjt     byte 0,0
memrs   = memrd+45              ; (where it puts them: setup.asm)
fje     byte $e0
ftrk    byte 0
filt    byte 17,11,8,18,11,9,19,12,9,21,13,10  ; sectors, at 1 MHz, with a turbo
fgood   byte 0
ffast   byte 0                  ; $ff: not with this drive
