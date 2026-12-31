; ------------------------------------------------------------
; restore  the disk from a tape. on a self-extracting tape the core comes
; here while the tape runs on (rmode 0); the backup program puts all of this
; in place and jumps to rstart (rmode 1: restore, 2: check the tape only).
;   the KERNAL and BASIC are out except for the disk; it writes its text to
;   the screen itself, so that it can while the tape loads
; zero page: $02-$53 here, $55-$6d the unpacker's, $90 on the KERNAL's
; ------------------------------------------------------------
kt      = $02
ks      = $03
p0      = $04           ; (2)
p1      = $06           ; (2)
c0      = $08           ; (2) a crc
n0      = $0a           ; (2)
t0      = $0c
t1      = $0d
pcol    = $0e           ; print: the colour
key     = $0f
lba     = $10           ; (2) the sector being written
left    = $12           ; (2) sectors left in the chunk
mbit    = $14           ; its bit in the map
mptr    = $15           ; (2) and byte
dnum    = $17           ; data sectors so far
pbase   = $18           ; (2) the payload
ltr     = $1a           ; (2) its link tracks
lse     = $1c           ; (2) link sectors
rests   = $1e           ; (2) the sectors' other bytes
cur     = $20
low     = $21
chunk   = $22           ; (2) chunks done
cseq    = $24           ; (2) the chunk's first block
wk      = $26           ; (2) the walk through the disk: track, sector
errs    = $28

rstart  sei                     ; (from the backup program: the tape is still)
        ldx #$ff
        txs
        lda #$7f
        sta $dc0d
        lda #$35
        sta $01
rgo     cld
        lda #<nmi               ; RESTORE does nothing (stage 1's rti is in the
        sta $0318               ; tape buffer, which is written over), with the
        sta $fffa               ; KERNAL in or out
        lda #>nmi
        sta $0319
        sta $fffb
        lda #0
        sta opened
        sta stuck
        sta fok
        sta ev
        sta anyid
        sta fmt
        sta toimg
        sta chunk
        sta chunk+1
        sta paused
        sta ready
        lda #>dhdr              ; (nothing loads over the restorer from now on)
        sta minpg
        lda #1
        sta anyd
        jsr cls
        lda #<m_title
        ldy #>m_title
        jsr print
        lda rmode
        beq @roll
        cmp #2
        bne @rst
        lda #<m_chk
        ldy #>m_chk
        jsr print
@rst
        lda #1                  ; the tape is still: ask for it
        sta paused
        jsr scron
        lda #<m_begin
        ldy #>m_begin
        jsr askplay
        jsr loadon
        jmp @disk
@roll   jsr scron
@disk   jsr service             ; the disk's block
        bit ev
        bpl @disk
        lda ev
        and #f_stop
        beq @d1
        jsr pause
@d1     lda #0
        sta ev
        jsr showdisk
        lda rmode
        cmp #2
        beq @go
        jsr setup               ; the drives, the questions, the disk
@go     jsr mkcrc
        lda #1
        sta ready
        lda want                ; (the chunk's first block, for a rewind)
        sta cseq                ; set again at each chunk's end
        lda want+1
        sta cseq+1
        jsr first
; ---- a chunk at a time
nextch  jsr getchunk            ; in, and its stream's crc right
        jsr work
        inc chunk
        bne @a
        inc chunk+1
@a      lda flags
        and #f_last
        bne @end
        jsr chseq
        lda #0
        sta ev
        jsr loadon
        jmp nextch
@end    jsr finish
        jmp bye

; first: the chunk may have begun, or ended, while the questions were asked:
;        cseq is the block after the disk's own
first   lda dhseq
        clc
        adc #1
        sta cseq
        lda dhseq+1
        adc #0
        sta cseq+1
        lda paused
        beq @x
        lda ev                  ; (all of it in: no more tape)
        and #f_chunk
        bne @x
        jsr loadon
@x      rts

; ------------------------------------------------------------
; the tape
; ------------------------------------------------------------
; loadon: the screen off, the loader on. it waits for a key down on the deck
loadon  lda #0
        sta paused
        jsr scroff
        jmp tapeon
; pause: the motor off, the screen on
pause   jsr tapeoff
        lda #1
        sta paused
        jmp scron
; service: while the questions are asked: stop where the tape may stop
service lda paused
        bne @x
        lda ev
        and #f_stop+f_chunk
        beq @e
        jmp pause
@e      lda lerr
        beq @x
        jsr taperr
        jmp scron               ; (the questions again)
@x      rts

; getchunk: wait for the chunk's end; check its stream
getchunk
        lda ev
        and #f_chunk
        bne @in
        lda ready               ; (the questions answered: the picture goes)
        beq @w
        jsr scroff
@w      lda ev                  ; the end of a side: the tape turned over
        and #f_side
        bne @sd
        jsr quiet               ; or it ran out before that: this chunk is on the
        bcc @ns                 ; next one, from its start
        jsr pause
        jsr back
@sd     jsr pause
        jsr turnover
        jsr chseq
        lda #0
        sta ev
        jsr loadon
@ns     lda dptr+1
        sta $d020
        lda lerr
        beq @l
        jsr taperr
@l      lda ev
        and #f_chunk
        beq @w
@in     lda ev
        sta flags
        jsr pause
        lda #0
        sta $d020
        jsr sound
        bcs @bad
        rts
@bad    jsr again
        jmp getchunk

; sound: c clear: the chunk that is in is the one wanted, its stream as it was
sound   lda ds_num
        cmp chunk
        bne @bad
        lda ds_num+1
        cmp chunk+1
        bne @bad
        lda #<m_check
        ldy #>m_check
        jsr print
        lda ds_at
        sta p0
        lda ds_at+1
        sta p0+1
        lda ds_len
        sta n0
        lda ds_len+1
        sta n0+1
        jsr crc
        lda c0
        cmp ds_crcs
        bne @bad
        lda c0+1
        cmp ds_crcs+1
        bne @bad
        clc
        rts
@bad    sec
        rts

; again: the chunk came in wrong: its first block is wanted again
again   jsr back
; taperr: a bad stretch of tape: rewound, the loader takes up again at the
;         block it wants
taperr  jsr pause
        inc errs
        lda #2
        sta $d020
        lda #<m_terr
        ldy #>m_terr
        jsr askplay
        jmp loadon

; askplay: a line at a/y, the tape set, SPACE, then PLAY. the deck has one
;          line for all its keys. until SPACE the motor runs while any of
;          them is down, for the tape to be wound; but one that is down from
;          before (RECORD, say) is to come up first
; waitkey: until a key on the deck is down (one that sticks: until SPACE)
; RUN/STOP leaves, unless the program itself came from the tape
askplay jsr print
        jsr waitup
askset  lda #<m_set
        ldy #>m_set
        jsr print
@l      lda $01
        ora #$20
        tax
        and #$10
        bne @up
        txa
        and #$df
        tax
@up     stx $01
        jsr stopkey
        cmp #$20
        bne @l
        lda $01                 ; the motor off
        ora #$20
        sta $01
        jsr waitup
        lda #<m_play
        ldy #>m_play
        jsr print
        lda stuck
        beq waitkey
        lda #<m_then
        ldy #>m_then
        jsr print
waitkey jsr stopkey
        ldx stuck
        beq @s
        cmp #$20
        bne waitkey
        beq @go
@s      jsr deckdn              ; (down, and it stays down)
        bcc waitkey
@go     lda #q_first             ; (a leader, and what may lie before the block)
        sta qtime+1
        lda #0
        sta $d020
        jmp clrmsg
; stopkey: scankey; RUN/STOP: out, if there is a program to go back to
stopkey jsr scankey
        cmp #3
        bne @x
        ldx rmode
        beq @x
        jmp byex
@x      rts
; waitup: every key on the deck up for a third of a second (a switch chatters).
;         one that sticks: SPACE says that they are up (stuck)
waitup  jsr deckup
        bcs @up
        lda stuck
        bne @x
        lda #<m_stop
        ldy #>m_stop
        jsr print
@d      jsr deckup
        bcs @up
        jsr stopkey
        cmp #$20
        bne @d
        byte $2c
@up     lda #0
        sta stuck
@x      rts
; deckdn: the same, a key on the deck down. timed by the picture: as long on a
;         fast CPU
deckup  lda #$10
        byte $2c
deckdn  lda #0
        sta dkw
        ldy #20
@a      jsr dksame
        bne @no
        bit $d011
        bpl @a
@b      jsr dksame
        bne @no
        bit $d011
        bmi @b
        dey
        bne @a
        sec
        rts
@no     clc
        rts
dksame  lda $01
dkline  and #$10
        cmp dkw
        rts
dkw     byte 0
; back: the chunk from its first block again (the tape is still)
back    lda cseq
        sta want
        lda cseq+1
        sta want+1
        lda #0
        sta ev
        rts
; chseq: the number of the chunk's first block, to want and cseq (the tape is
;        still). a tape of 1.0 or before: the next one
chseq   lda dh_mag+2
        cmp #2
        bcc @o
        lda chunk+1
        sta t1
        lda chunk
        ldx #4
@l      asl a
        rol t1
        dex
        bne @l
        sec
        adc dhseq
        sta want
        lda t1
        adc dhseq+1
        sta want+1
@o      lda want
        sta cseq
        lda want+1
        sta cseq+1
        rts
; quiet: c set: no block has been heard for so long that none will come (a side
;        that ran out while it was written has no end block). looked at all the
;        time; timed by the picture.   uses: a
quiet   lda hbuf+1              ; (a block's number: heard, wanted or not)
        cmp qnum
        beq @s
        sta qnum
        lda #q_next
        sta qtime+1
@s      lda $d011               ; the beam in the picture's other half: 100 to
        eor qhalf               ; 120 a second
        bpl @n
        eor qhalf
        sta qhalf
        dec qtime
        bne @n
        dec qtime+1
        bne @n
        sec
        rts
@n      clc
        rts
qnum    byte 0
qhalf   byte 0
qtime   byte 0,q_first
; turnover: the next side
turnover
        lda #<m_turn
        ldy #>m_turn
        jmp askplay

; ------------------------------------------------------------
; work    a chunk that is in: unpack it, check it, write it
; ------------------------------------------------------------
work    lda rmode
        cmp #2
        bne @do
        rts                     ; (check only: the stream's crc was right)
@do     bit ds_flg              ; stored: the payload is where it loaded
        bpl @un
        lda ds_at
        sta pbase
        lda ds_at+1
        sta pbase+1
        jsr rfast
        jmp @have
@un     lda #<m_unpack
        ldy #>m_unpack
        jsr print
        lda #<pay
        sta pbase
        lda #>pay
        sta pbase+1
        lda ds_at               ; the unpacker's header, before the stream
        sec
        sbc #4
        sta p0
        lda ds_at+1
        sbc #0
        sta p0+1
        jsr rfast
        lda #$34
        sta $01
        ldy #0
        lda #<pay
        sta (p0),y
        iny
        lda #>pay
        sta (p0),y
        iny
        lda #<pay
        clc
        adc ds_pay
        sta (p0),y
        iny
        lda #>pay
        adc ds_pay+1
        sta (p0),y
        lda p0
        ldx p0+1
        jsr ggunpack            ; (its check at the same speed)
@have   lda pbase
        sta p0
        lda pbase+1
        sta p0+1
        lda ds_pay
        sta n0
        lda ds_pay+1
        sta n0+1
        jsr crc
        jsr rslow
        lda c0
        cmp ds_crcp
        bne @bad
        lda c0+1
        cmp ds_crcp+1
        beq @ok
@bad    jsr again               ; (right on tape, wrong unpacked: read it again)
        jsr getchunk
        jmp work
@ok     jsr places
        jmp write

; ------------------------------------------------------------
; places  where each data sector lies in the payload: inv
;   the payload: the map (a bit a sector covered), link tracks, link
;   sectors, rests. the sectors follow their links
; ------------------------------------------------------------
places  lda ds_cnt              ; the map's bytes: (sectors + 7) / 8
        clc
        adc #7
        sta t0
        lda ds_cnt+1
        adc #0
        lsr a
        ror t0
        lsr a
        ror t0
        lsr a
        ror t0
        sta t1
        lda pbase
        clc
        adc t0
        sta ltr
        lda pbase+1
        adc t1
        sta ltr+1
        lda ltr
        clc
        adc ds_dat
        sta lse
        lda ltr+1
        adc #0
        sta lse+1
        lda lse
        clc
        adc ds_dat
        sta rests
        lda lse+1
        adc #0
        sta rests+1
        jsr tostart             ; each data sector's track and sector
        ldx #0
@s      jsr mapbit
        bcs @bl
        lda wk
        sta ot,x
        lda wk+1
        sta os,x
        inx
@bl     jsr step
        bne @s
        lda ds_dat
        beq @x
        ldx #0                  ; the order: from the first, along the links
@c      lda #$ff
        sta inv,x
        inx
        cpx ds_dat
        bne @c
        lda #0
        sta cur
        sta low
        tay                     ; (y: the place)
@n      ldx cur
        tya
        sta inv,x
        jsr peeklink            ; kt, ks: its link
        iny
        cpy ds_dat
        beq @x
        ldx #0                  ; a data sector of this chunk, not yet taken?
@f      lda ot,x
        cmp kt
        bne @fn
        lda os,x
        cmp ks
        beq @hit
@fn     inx
        cpx ds_dat
        bne @f
@low    ldx low                 ; else the lowest that is left
@lw     lda inv,x
        cmp #$ff
        beq @tk
        inx
        bne @lw                 ; (always)
@tk     stx low
        stx cur
        jmp @n
@hit    lda inv,x
        cmp #$ff
        bne @low
        stx cur
        jmp @n
@x      rts

; peeklink: kt, ks from the link tables at y (under the ROMs). keeps y
peeklink
        lda #$34
        sta $01
        lda (ltr),y
        sta kt
        lda (lse),y
        sta ks
        lda #$35
        sta $01
        rts

; tostart: the walk to the chunk's first sector: wk, lba, left, mptr, mbit
tostart lda #1
        sta wk
        lda #0
        sta wk+1
        lda ds_lba
        sta lba
        lda ds_lba+1
        sta lba+1
@t      lda wk                  ; whole tracks first
        ldx dh_kind
        jsr spt
        tay
        beq @big
        sta t0
        lda lba
        sec
        sbc t0
        tay
        lda lba+1
        sbc #0
        bcc @in
        sta lba+1
        sty lba
        inc wk
        bne @t                  ; (always)
@big    lda lba+1               ; (256 a track)
        beq @in
        dec lba+1
        inc wk
        bne @t                  ; (always)
@in     lda lba
        sta wk+1
        lda ds_cnt
        sta left
        lda ds_cnt+1
        sta left+1
        lda pbase
        sta mptr
        lda pbase+1
        sta mptr+1
        lda #$80
        sta mbit
        rts

; mapbit: c set: this sector is blank.  keeps x, y
mapbit  sty t1
        ldy #0
        lda #$34
        sta $01
        lda (mptr),y
        ldy #$35
        sty $01
        ldy t1
        and mbit
        cmp #1
        rts

; step: the walk to the next sector.  z set: that was the last.  keeps x, y
step    lsr mbit
        bcc @m
        ror mbit                ; ($80 again)
        inc mptr
        bne @m
        inc mptr+1
@m      stx t0
        inc wk+1
        lda wk
        ldx dh_kind
        jsr spt
        ldx t0
        cmp wk+1                ; (256: 0, when the sector wraps)
        bne @s
        lda #0
        sta wk+1
        inc wk
@s      lda left
        bne @l
        dec left+1
@l      dec left
        lda left
        ora left+1
        rts

; ------------------------------------------------------------
; write   the chunk's sectors, in the disk's order
; ------------------------------------------------------------
write   jsr kernal
        jsr fastok              ; (a drive that can be given code: far faster)
        bcs @slow
        jsr wfast
        bcc @done
        lda #$ff                ; (not with this one: all of it as follows)
        sta ffast
        jsr kernal
@slow   jsr tostart
        lda #0
        sta dnum
@s      lda wk+1                ; a line a track
        bne @f
        jsr showtrk
@f      jsr fillbuf
        bcs @n
        jsr putsec
@n      jsr step
        bne @s
@done   jmp nokern

; fillbuf: the walk's sector to secbuf.  c set: a blank one that can stay as it
;          is on the disk
fillbuf sei
        jsr mapbit
        lda #$36                ; (the KERNAL back in; interrupts as they were)
        bcc @data
        sta $01
        cli
        jmp blankq
@data   ldx dnum
        inc dnum
        jsr datsec
        lda #$36
        sta $01
        cli
        clc
        rts
; blankq: c set: the walk's sector, a blank one, can stay; or its bytes to
;         secbuf (blkfill)
blankq  ldx ds_blu
        ldy ds_blv
        lda wk
        cmp #1
        bne @t
        ldx ds_b1u
        ldy ds_b1v
@t      stx blu
        sty blv
        lda toimg
        bne blkfill
        lda dh_flg
        lsr a
        bcs @r
        lda fok                 ; formatted here: it may be just so already
        beq blkfill
        cpx fu
        bne blkfill
        cpy fv
        bne blkfill
        lda wk                  ; (not on track 1, filled otherwise, or among
        cmp #1                  ; the directory's)
        beq blkfill
        cmp #18
        beq blkfill
        cmp #40
        beq blkfill
        cmp #53
        beq blkfill
        sec
@r      rts
blkfill lda blu
        sta secbuf
        lda blv
        ldx #1
@b      sta secbuf,x
        inx
        bne @b
        clc
        rts
; datsec: the chunk's data sector x to secbuf.  the ROMs out, interrupts off
datsec  ldy inv,x
        lda #0                  ; its rest: rests + place * 254
        sta p0
        tya
        clc
        adc rests+1
        sta p0+1                ; (place * 256 less place * 2)
        lda rests
        sta p0
        tya
        asl a
        sta t0
        lda #0
        rol a
        sta t1
        lda p0
        sec
        sbc t0
        sta p0
        lda p0+1
        sbc t1
        sta p0+1
        jsr peeklink
        lda kt
        sta secbuf
        lda ks
        sta secbuf+1
        lda #$34
        sta $01
        ldy #0
@c      lda (p0),y
        sta secbuf+2,y
        iny
        cpy #254
        bne @c
        lda #$35
        sta $01
        rts

; ------------------------------------------------------------
; the drive
; ------------------------------------------------------------
; kernal: the KERNAL in, its interrupt and serial lines as after a reset.
; nokern: out again
kernal  sei
        lda #$36
        sta $01
        lda $dc0d
        lda $dd0d
        jsr $ff84               ; ioinit
        lda #1                  ; its interrupt would turn the motor on while a
        sta $c0                 ; key on the deck is down, and blink a cursor
        sta $cc
        lda #$36
        sta $01
        cli
        rts
nokern  sei
        lda #$35
        sta $01
        rts

; putsec: secbuf to the walk's sector (or the image file)
putsec  lda toimg
        beq @disk
        ldx #2                  ; an image: on from where it is
        jsr $ffc9
        bcs @fbad
        jsr @out
        bcs @fbad
        lda wk+1                ; (a full disk: asked once a track)
        bne @x
        jsr status
        bcc @x
        bcs @said               ; (always. asked again, it would say "ok")
@fbad   jsr status
@said   jsr closeall            ; (nothing for it but another file)
        jmp stopped
@x      rts
@disk   jsr bp0
        ldx #2
        jsr $ffc9
        bcs @gone
        jsr @out
        bcs @gone
        lda wk
        sta kt
        lda wk+1
        sta ks
        lda #2
        jsr blkcmd
        bcs @bad
        rts
@gone   ldx #9                  ; (no drive there: it says nothing)
@g      lda noans,x
        sta stbuf,x
        dex
        bpl @g
@bad    jsr diskerr             ; what it said; when a key says so, the whole
        jsr closeall            ; chunk once more (a 1581 may have lost the track
        jsr init                ; it had in memory), the fast way if there is one.
        jsr openbuf             ; "i0": the drive finds its track again, and the
        lda #0                  ; disk may be another
        sta ffast
        pla
        pla
        jmp write
@out    ldy #0
@l      lda secbuf,y
        jsr $ffd2
        iny
        bne @l
        jsr $ffb7
        and #$83
        cmp #1
        php
        jsr $ffcc
        plp
        rts
; bp0: the buffer's pointer to its start
bp0     ldx #15
        jsr $ffc9
        bcs @e                  ; (or it would go to the screen)
        ldx #0
@l      lda bpc,x
        beq @e
        jsr $ffd2
        inx
        bne @l
@e      jmp $ffcc
bpc     byte $42,$2d,$50,$3a,$32,$20,$30,13,0

; sendcmd: the text at x/y (0 after it) to the drive's command channel
sendcmd stx p0
        sty p0+1
        ldx #15
        jsr $ffc9
        bcs @e
        ldy #0
@l      lda (p0),y
        beq @e
        jsr $ffd2
        iny
        bne @l
@e      jmp $ffcc

; init: file 15, "i0", and what the drive says to it
init    jsr opencmd
        bcs @x
        ldx #<initz
        ldy #>initz
        jsr sendcmd
        jmp status
@x      rts
initz   byte $49,$30,13,0
noans   petsc "NO ANSWER"
        byte 0

; diskerr: the drive's message; then RETURN
diskerr jsr saydrv
        lda #<m_retry
        ldy #>m_retry
        jsr print
@k      jsr getkey
        cmp #13
        bne @k
        jmp clrmsg
saydrv  lda #<m_derr
        ldy #>m_derr
        jsr print
saymsg  ldx #0
@l      lda stbuf,x
        beq @e
        and #$3f
        sta $0400+21*40+1,x
        inx
        cpx #38
        bne @l
@e      rts
; stopped: the image file is not whole, what the drive said, and no way on
stopped lda #<m_file
        ldy #>m_file
        jsr print
        jsr saymsg
        jmp bye2

; ------------------------------------------------------------
; keys
; ------------------------------------------------------------
; qkey: a key, the tape looked after meanwhile
qkey    jsr service
        jsr stopkey
        beq qkey
        rts
; getkey: a key
getkey  jsr scankey
        beq getkey
        rts

; scankey: a: a key just pressed (petscii), or 0 (z). only the keys used here
scankey ldx #nkeys-1
@l      lda krow,x
        php                     ; (the KERNAL's interrupt reads keys as well)
        sei
        sta $dc00
        lda $dc01
        plp
        and kcol,x
        beq @down
        dex
        bpl @l
        lda key
        beq @no
        jsr bounce              ; (let go)
        lda #0
        sta key
@no     rts
@down   lda kchr,x
        cmp key
        beq @same
        sta key
        jsr bounce
        lda key
        rts
@same   lda #0
        rts
; bounce: a key's bounce: 20 ms or more, by the picture.   uses: x
bounce  ldx #2
@a      bit $d011
        bpl @a
@b      bit $d011
        bmi @b
        dex
        bne @a
@e      rts
nkeys   = 11                    ; (cursor down is a + as well)
krow    byte $fe,$df,$df,$f7,$ef,$fb,$ef,$7f,$fd,$fe,$7f
kcol    byte $02,$01,$08,$02,$80,$04,$02,$10,$20,$80,$80
kchr    byte 13,$2b,$2d,$59,$4e,$44,$49,$20,$53,$2b,3

; ------------------------------------------------------------
; the screen
; ------------------------------------------------------------
; print: the text at a/y: its place on the screen (2 bytes; its colour in the
;        upper four bits, 0: as it is there), its screen codes ($fe: a run,
;        how many and of what), $ff; another part, or 0, 0.   x is kept
print   sta p1
        sty p1+1
@part   jsr prn
        sta p0
        jsr prn
        cmp #0
        beq prx
        pha
        and #7
        sta p0+1
        pla
        lsr a
        lsr a
        lsr a
        lsr a
        sta pcol
@c      jsr prn
        cmp #$ff
        beq @part
        iny
        sty t0
        dey
        cmp #$fe
        bne @r
        jsr prn
        sta t0
        jsr prn
@r      sta (p0),y
        sta t1
        lda pcol
        beq @k
        lda p0+1                ; (the colour's place: the same, from $d800)
        pha
        eor #$dc
        sta p0+1
        lda pcol
        sta (p0),y
        pla
        sta p0+1
@k      inc p0
        bne @n
        inc p0+1
@n      lda t1
        dec t0
        bne @r
        beq @c                  ; (always)
prn     ldy #0                  ; a: the next byte at p1.  y: 0
        lda (p1),y
        inc p1
        bne prx
        inc p1+1
prx     rts
cls     jsr scroff
        lda #$17                ; capitals and small letters
        sta $d018
        ldx #0
@l      lda #$20
        sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06e8,x
        lda #1                  ; (what the backup is, the answers)
        sta $d800,x
        sta $d900,x
        sta $d9a8,x
        lda #7                  ; (what to do, how it goes)
        sta $daa8,x
        sta $dae8,x
        inx
        bne @l
        stx $d020
        stx $d021
        rts
; clrmsg: the lower part, where messages go (not the line over the last row)
clrmsg  ldx #200
        lda #$20
@l      sta $0400+17*40-1,x
        dex
        bne @l
        ldx #39
@k      sta $0400+23*40,x
        dex
        bpl @k
        rts
; scron, scroff: the picture, in the lower border
scron   lda #0
        sta $d020
        lda #$1b
        bne scr                 ; (always)
scroff  lda #$0b
scr     pha
        jsr vwait
        pla
        sta $d011
        rts
vwait   bit $d011
        bpl vwait
        rts
; dec2: a (0-99) to screen codes a, x
dec2    ldx #$30
        sec
@t      sbc #10
        bcc @e
        inx
        bne @t
@e      adc #$3a
        stx t0
        tax
        lda t0
        rts
; dec3 of a at screen place p0
dec3    ldy #0
        ldx #$30
        sec
@h      sbc #100
        bcc @e
        inx
        bne @h
@e      adc #100
        pha
        txa
        sta (p0),y
        pla
        jsr dec2
        iny
        sta (p0),y
        txa
        iny
        sta (p0),y
        rts
showtrk lda #<m_write
        ldy #>m_write
        jsr print
        lda #<($0400+17*40+15)
        sta p0
        lda #>($0400+17*40+15)
        sta p0+1
        lda wk
        jsr dec3
        lda #<($0400+17*40+22)
        sta p0
        lda dh_trk
        jsr dec3
        lda wk                  ; and the bar: 28 places of wk / dh_trk
        sta t0
        lda #0
        tax
@l      clc
        adc #28
        bcs @s
@c      cmp dh_trk
        bcc @n
@s      sbc dh_trk
        inx
        bne @c                  ; (always)
@n      dec t0
        bne @l
        txa
        beq @x
        lda #3
@f      sta $d800+14*40+9,x
        dex
        bne @f
@x      rts
; showdisk: the disk's block on the screen
showdisk
        lda want                ; (its number: one before the next)
        sec
        sbc #1
        sta dhseq
        lda want+1
        sbc #0
        sta dhseq+1
        ldx #15
@n      lda dh_name,x
        sta $0400+4*40+10,x
        dex
        bpl @n
        lda dh_kind
        asl a
        tax
        lda kinds,x
        ldy kinds+1,x
        jmp print
kinds   word m_k41,m_k71,m_k81,m_knat

finish  lda opened
        beq @t
        jsr kernal
        jsr $ffcc
        lda #2                  ; (an image file's last blocks go out here)
        jsr $ffc3
        jsr status
        php
        jsr closeall
        plp
        bcc @disk
        lda toimg
        beq @disk
        jsr nokern
        jmp stopped
@disk   jsr init                ; a 1581 keeps the last track to itself: "i0"
        jsr unwrit              ; makes it write that, and its answer says when;
                                ; but not the directory's, which it reads itself:
                                ; a block of another track does
        bcs @bad
        lda card                ; (an SD2IEC has no blocks)
        bne @ok
        jsr openbuf
        lda #0
        sta ks
        lda #1
        sta kt
        jsr blkcmd
        jsr unwrit
@bad    php
        jsr closeall
        jsr nokern
        plp
        bcc @t
        jsr saydrv
        jmp bye2
@ok     clc
        bcc @bad                ; (always)
@t      lda #<m_good
        ldy #>m_good
        ldx rmode
        cpx #2
        bne @p
        lda #<m_tgood
        ldy #>m_tgood
@p      jsr print
        rts
; unwrit: c set: the drive's number a is 20 to 29, or 74 (no disk, no drive):
;         something is not written
unwrit  cmp #$74
        beq @x
        cmp #$30
        bcs @n
        cmp #$20
@x      rts
@n      clc
        rts
; bye: a key, then a reset (or the backup program again: dorest, backup.asm)
bye     jsr clrkey
bye2    lda #<m_bye
        ldy #>m_bye
        jsr print
@k      jsr getkey
        cmp #$20
        bne @k
byex    sei                     ; (the backup program puts a jump to gbk here)
        lda #$37
        sta $01
        jmp $fce2
clrkey  jsr scankey
        bne clrkey
        rts

; ------------------------------------------------------------
; rfast   the fastest this machine goes (an Ultimate's turbo registers, a
;         C128's 2 MHz with the picture off); rslow: as it was. a SuperCPU is
;         at its own speed all along
; ------------------------------------------------------------
rfast   lda $d031
        sta old31
        lda $d030
        sta old30
        and #$fe
        cmp #$fc
        bne @u
        jsr scroff
        lda #$fd
        sta $d030
        rts
@u      lda old31
        cmp #$ff
        beq @x
        lda #$0f
        sta $d031
@x      rts
rslow   lda old31
        cmp #$ff
        beq @c
        sta $d031
        rts
@c      lda old30
        and #$fe
        cmp #$fc
        bne @x
        lda old30
        sta $d030
        jmp scron
@x      rts

; ------------------------------------------------------------
; crc     crc-16 (ccitt, from $ffff) of n0 bytes at p0, to c0 (low, high)
; mkcrc   its tables
; ------------------------------------------------------------
crc     lda #$ff
        sta c0
        sta c0+1
        lda n0                  ; (n0 to go: counted by pages)
        beq @e
        inc n0+1
@e      lda #$34
        sta $01
        ldy #0
@l      lda (p0),y
        eor c0+1
        tax
        lda c0
        eor crchi,x
        sta c0+1
        lda crclo,x
        sta c0
        iny
        bne @n
        inc p0+1
@n      dec n0
        bne @l
        dec n0+1
        bne @l
        lda #$35
        sta $01
        rts
mkcrc   ldx #0
@b      txa
        sta t1
        lda #0
        sta t0
        ldy #8
@s      asl t0
        rol t1
        bcc @n
        lda t0
        eor #$21
        sta t0
        lda t1
        eor #$10
        sta t1
@n      dey
        bne @s
        lda t0
        sta crclo,x
        lda t1
        sta crchi,x
        inx
        bne @b
        rts

rmode   byte 0                  ; 0 a self-extracting tape, 1 restore, 2 check
dev     byte 8
toimg   byte 0
fmt     byte 0
opened  byte 0
card    byte 0                  ; not 0: it is an SD2IEC
fok     byte 0                  ; not 0: formatted here, its blocks filled with
blu     byte 0                  ; the blank sector being written
blv     byte 0
fu      byte 0                  ; this byte
fv      byte 0                  ; and 255 of this
paused  byte 0
stuck   byte 0                  ; not 0: a key on the deck seems down when none is
ready   byte 0
flags   byte 0
old30   byte 0
old31   byte 0
dhseq   word 0

m_title at 0,0,"{62*40}",14
        at 1,0,"{a0*40}",14
        at 2,0,"{e2*40}",14
        at 1,1,"Vaultasette",14r
        at 1,32,"Restore",14r
        at 4,1,"Name",12
        at 5,1,"Disk",12
        at 6,1,"{40*38}",11
        at 22,1,"{40*38}",11
        done
m_chk   at 1,32,"  Check",14r
        done
m_begin at 17,1,"Rewind to before the backup.{>38}"
        done
m_set   at 18,1,"The motor is free. Stop the tape{>38}"
        at 19,1,"there, then press SPACE.{>38}"
        done
m_stop  at 18,1,"Press STOP on tape.{>38}"
        at 19,1,"(Already up? Then SPACE){>38}"
        done
m_play  at 18,1,"Press PLAY on tape.{>38}"
        at 19,1,"{>38}"
        done
m_then  at 19,1,"Then SPACE."
        done
m_k41   at 5,10,"1541 disk"
        done
m_k71   at 5,10,"1571 disk, two sides"
        done
m_k81   at 5,10,"1581 disk"
        done
m_knat  at 5,10,"CMD native partition"
        done
m_look  at 17,1,"Looking for drives{>38}"
        done
m_to    at 8,1,"Write it to",12
        done
m_keys  at 23,1,"+ - choose  RETURN accept  S rescan",15
        done
m_keyn  at 23,1,"S: look again",15
        done
m_keyo  at 23,1,"S: another drive",12
        done
m_wait  at 17,1,"One moment, up to the tape's next stop",7
        done
needs   word m_n41,m_n71,m_n81,m_nnat
m_n41   at 18,1,"Any 1541, 1571, 1581, CMD or SD2IEC.",7
        done
m_n71   at 18,1,"It needs a 1571, 1581, CMD or SD2IEC.",7
        done
m_n81   at 18,1,"It needs a 1581, a CMD or an SD2IEC.",7
        done
m_nnat  at 18,1,"It needs a CMD drive or an SD2IEC.",7
        done
wayt    word way0,way1,way2,way3,way4
way0    codes "cannot take it"
way1    codes "disk"
way2    codes "image file"
way3    codes "disk or image file"
way4    codes "partition or image file"
drvt    screen "1541    1570    1571    1581    "
        screen "CMD FD  CMD HD  RAMLink RAMDrive"
        screen "CMD     SD2IEC  Other   "
m_drive at 8,1,"Drive",12
        done
m_dest  at 10,1,"A disk, or an image file?  D/I",15
        done
m_fnam  at 12,1,"File",12
        done
m_askf  at 12,1,"Format the disk first?     Y/N",15
        done
m_ins   at 14,1,"Put the disk in, then press RETURN",7
        done
m_go    at 14,1,"Press RETURN to start",7
        done
m_open  at 14,1,"{>38}"
        at 17,1,"Getting the drive ready{>38}"
        done
m_thank at 14,1,"Written{>9}",12
        at 14,10,"{a0*28}",11
        at 17,1,"Thank you. Loading on.{>38}"
        done
m_check at 17,1,"Checking{>38}"
        done
m_unpack at 17,1,"Unpacking{>38}"
        done
m_write at 17,1,"Writing track     of{>38}"
        done
m_fmt   at 17,1,"Formatting{>38}"
        done
m_terr  at 17,1,"Tape error. Rewind a little.{>38}"
        at 20,1,"If this side has ended: the next one."
        done
m_turn  at 17,1,"Next side or tape: put it in, rewound."
        done
m_derr  at 20,1,"The drive says:",10
        at 21,1,"{>38}",10
        done
m_nodrv at 20,1,"No drive at that number",10
        done
m_file  at 20,1,"The image file could not be written",10
        done
m_retry at 23,1,"Press RETURN to try again",15
        done
m_retrs at 23,1,"RETURN: try again   S: another drive",15
        done
m_good  at 19,1,"{7a} Done: every block written",13
        done
m_tgood at 19,1,"{7a} The tape is good",13
        done
m_bye   at 23,1,"Press SPACE to reset",15
        done
stbuf   = $0340                 ; (the tape buffer)
fnbuf   = $0370
pinfo   = $03a0                 ; (31) what a CMD drive says of a partition
restend
