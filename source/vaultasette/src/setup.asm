; ------------------------------------------------------------
; setup   the restorer's start: which drives are there, what each of them can do
;         with this backup, the questions, and the disk, the partition or the
;         image file opened, before the tape goes on. it lies where the chunks
;         are unpacked later, and is gone then
; ------------------------------------------------------------
t_41    = 1             ; kinds of drive
t_70    = 2
t_71    = 3
t_81    = 4
t_fd    = 5             ; CMD's: all those with partitions
t_hd    = 6
t_rl    = 7
t_rd    = 8
t_cmd   = 9
t_sd    = 10
t_oth   = 11
maxrow  = 7             ; as many drives as the list has rows
rdev    = $0200         ; (8 each) a row: the drive's number,
rtyp    = $0208         ;   its kind,
rway    = $0210         ;   what it can take: bit 0 a disk, bit 1 an image file
plist   = $0218         ; (32) a CMD drive's partitions, a bit each

setup   lda $ba
        sta dev
@scan   jsr scan
        lda rmode               ; a self-extracting tape goes on loading while
        bne @ask                ; the questions are asked
        lda stopped1
        bne @ask
        inc stopped1
        lda #0
        sta paused
        jsr tapeon
@ask    jsr choose
        bcs @other
        jsr needstop
        lda #<m_open
        ldy #>m_open
        jsr print
        jsr kernal
        jsr opendst
        php
        jsr nokern
        plp
        bcs @other
        lda #1
        sta opened
        lda #<m_thank
        ldy #>m_thank
        jmp print
@other  jsr needstop            ; "s": the drives again
        jmp @scan
stopped1 byte 0                 ; not 0: the tape has gone on once
osp     byte 0
; needstop: the drives may be used only while the tape is still
needstop
        lda paused
        bne @x
        lda #<m_wait
        ldy #>m_wait
        jsr print
@w      jsr service
        lda paused
        beq @w
        jsr clrmsg
@x      rts

; ------------------------------------------------------------
; scan    every number from 8 to 30: rows, rdev, rtyp, rway
; ------------------------------------------------------------
scan    jsr wipe
        jsr clrmsg
        lda #<m_look
        ldy #>m_look
        jsr print
        lda dev
        sta lastd
        jsr kernal
        lda #0
        sta rows
        lda #8
        sta dev
@d      jsr present
        bcs @n
        jsr ident
        ldy rows
        cpy #maxrow
        bcs @n
        lda dev
        sta rdev,y
        txa
        sta rtyp,y
        ldy dh_kind             ; what it can take: as it is on the disk,
        lda kbit,y
        and dmask,x
        beq @f
        lda #1
@f      sta t0
        lda kbit,y              ; as a file
        and fmask,x
        bne @file
        cpx #t_81               ; (a 1581 has room for a small native one)
        bne @w
        cpy #k_nat
        bne @w
        lda dh_trk
        cmp #13
        bcs @w
@file   inc t0
        inc t0
@w      ldy rows
        lda t0
        sta rway,y
        inc rows
@n      inc dev
        lda dev
        cmp #31
        bcc @d
        jmp nokern
kbit    byte 1,2,4,8            ; 1541, 1571, 1581, native
dmask   byte 0,1,1,3,4,15,15,15,15,15,0,15
fmask   byte 0,0,0,1,3,15,15,15,15,15,15,15

; ident   x: what kind of drive dev is. an SD2IEC first: it has a command of its
;         own, and answers memory reads as other drives would. then the names
;         in the drives' own memories; a drive with partitions; its message
ident   jsr closeall
        jsr opencmd
        jsr status              ; (what it had to say before)
        ldx #<qx
        ldy #>qx
        jsr sendcmd
        jsr status
        jsr named
        bcc @x
        lda #<stbuf             ; (memrd's answer to where the messages go)
        sta memrs+1
        lda #>stbuf
        sta memrs+2
        lda #2
        sta t2
@m      ldx t2
        lda mrn,x
        sta fmr+5
        lda #0
        sta stbuf+8
        ldy mrh,x
        lda mrl,x
        tax
        jsr memrd
        jsr named
        bcc @x1
        dec t2
        bpl @m
        lda #0
        jsr getpart
        ldx #t_cmd
        bcc @x1
        ldx #<qui
        ldy #>qui
        jsr sendcmd
        jsr status
        jsr named
        bcc @x1
        ldx #t_oth
@x1     lda #<fres
        sta memrs+1
        lda #>fres
        sta memrs+2
        lda #8
        sta fmr+5
@x      stx t2
        jsr closeall
        ldx t2
        rts
t2      byte 0
qx      byte $58,$3f,13,0       ; "x?"
qui     byte $55,$49,13,0       ; "ui"
mrl     byte $e4,$c0,$a0        ; (from the last) a CMD's name, a 1541's, 1570's
mrh     byte $a6,$e5,$fe        ; or 1571's, a 1581's
mrn     byte 8,8,6
; named: x: the kind of drive whose name is in stbuf.  c set: none
named   ldx #0
@t      ldy #0
@s      stx t0
        sty t1
@c      lda stbuf,y
        beq @no
        and #$7f
        cmp names,x
        bne @ns
        iny
        inx
        txa
        and #3
        bne @c
        txa
        lsr a
        lsr a
        tax
        lda namek-1,x
        tax
        clc
        rts
@ns     ldx t0
        ldy t1
        iny
        cpy #38
        bne @s
@no     lda t0
        clc
        adc #4
        tax
        cpx #namek-names
        bne @t
        sec
        rts
names   petsc "2IECUIECD FDD HDD RLD RD1541157015711581"
namek   byte t_sd,t_sd,t_fd,t_hd,t_rl,t_rd,t_41,t_70,t_71,t_81

; ------------------------------------------------------------
; choose  the list, and the questions.  c set: "s": look for drives again
; ------------------------------------------------------------
choose  jsr clrmsg
        ldx #255                ; the last one used, or else the first that will
        stx sel                 ; do
        ldy #0
@f      cpy rows
        beq @fe
        lda rway,y
        beq @fn
        ldx sel
        bmi @ft
        lda rdev,y
        cmp lastd
        bne @fn
@ft     sty sel
@fn     iny
        bne @f                  ; (always)
@fe     jsr list
        lda #<m_keys
        ldy #>m_keys
        ldx sel
        bpl @hk
        lda #<m_none            ; none of them, or none at all
        ldy #>m_none
        jsr print
        lda dh_kind
        asl a
        tax
        lda needs,x
        ldy needs+1,x
        jsr print
        lda #<m_keyn
        ldy #>m_keyn
@hk     jsr print
@mk     jsr mark
@k1     jsr qkey
        cmp #$53
        beq @s
        ldx sel
        bmi @k1
        cmp #13
        beq @got
        ldy #1
        cmp #$2b
        beq @mv
        ldy #255
        cmp #$2d
        bne @k1
@mv     sty t0
@m1     txa
        clc
        adc t0
        bpl @m2
        ldx rows
        dex
        txa
@m2     cmp rows
        bne @m3
        lda #0
@m3     tax
        lda rway,x
        beq @m1
        stx sel
        jmp @mk
@s      sec
        rts
@got    lda rdev,x
        sta dev
        lda rtyp,x
        sta dtype
        lda rway,x
        pha
        jsr wipe
        jsr clrmsg
        lda #<m_drive
        ldy #>m_drive
        jsr print
        lda #<($0400+8*40+9)
        sta p0
        lda #>($0400+8*40+9)
        sta p0+1
        ldx sel
        jsr drvname
        pla
        lsr a                   ; (1: a disk only, 2: a file only)
        bcc @one
        beq @one
        lda #<m_dest            ; a disk or an image file
        ldy #>m_dest
        jsr print
@k2     jsr qkey
        ldx #0
        cmp #$44
        beq @dk
        inx
        cmp #$49
        bne @k2
@dk     sta $0400+10*40+35
        txa
@one    sta toimg
        ldx #0
        stx fmt
        tax
        beq @fq
        lda #<m_fnam            ; the file's name
        ldy #>m_fnam
        jsr print
        jsr mkname
@n      lda fnbuf-1,x
        and #$3f
        sta $0400+12*40+9,x
        dex
        bne @n
        beq @last               ; (always)
@fq     lda #<m_askf
        ldy #>m_askf
        jsr print
@k3     jsr qkey
        ldx #0
        cmp #$4e
        beq @fk
        inx
        cmp #$59
        bne @k3
@fk     stx fmt
        sta $0400+12*40+35
@last   lda #<m_ins
        ldy #>m_ins
        ldx dtype               ; (nothing to put into these)
        cpx #t_hd
        bcc @pi
        cpx #t_oth
        beq @pi
        lda #<m_go
        ldy #>m_go
@pi     jsr print
        lda #<m_keyo
        ldy #>m_keyo
        jsr print
@k4     jsr qkey
        cmp #$53
        beq @s2
        cmp #13
        bne @k4
        jsr clrmsg
        clc
@s2     rts                     ; (c set by the cmp)
sel     byte 0                  ; the row chosen; $ff none
rows    byte 0
lastd   byte 0
dtype   byte 0

; list: the drives' rows
list    lda #<m_to
        ldy #>m_to
        jsr print
        lda #<($0400+10*40+1)
        sta p0
        lda #>($0400+10*40+1)
        sta p0+1
        ldx #0
@r      cpx rows
        beq @x
        stx row
        jsr drvname
        ldx row
        lda rtyp,x
        cmp #t_fd
        lda rway,x
        bcc @w
        cmp #3
        bne @w
        ldy rtyp,x
        cpy #t_cmd+1
        bcs @w
        lda #4                  ; (a partition or a file)
@w      asl a
        tax
        lda wayt,x
        sta p1
        lda wayt+1,x
        sta p1+1
        ldy #15
@c      sty t0
        jsr prn
        ldy t0
        cmp #$ff
        beq @ce
        sta (p0),y
        iny
        bne @c                  ; (always)
@ce     lda p0+1                ; grey when it can't take it
        pha
        eor #$dc
        sta p0+1
        ldx row
        lda rway,x
        bne @wh
        ldy #37
        lda #12
@g      sta (p0),y
        dey
        bpl @g
@wh     pla
        sta p0+1
        jsr down
        inx
        bne @r                  ; (always)
@x      rts
row     byte 0
down    lda p0
        clc
        adc #40
        sta p0
        bcc @x
        inc p0+1
@x      rts
; drvname: row x's drive at p0: its number, its kind
drvname lda rtyp,x
        asl a
        asl a
        asl a
        pha
        lda rdev,x
        jsr dec2
        cmp #$30
        bne @t
        lda #$20
@t      ldy #1
        sta (p0),y
        txa
        iny
        sta (p0),y
        pla
        tax
        ldy #5
@n      lda drvt-8,x
        sta (p0),y
        inx
        iny
        cpy #13
        bne @n
        rts
; mark: the row chosen reversed, the others not, while the beam is elsewhere
mark    lda #<($0400+10*40+1)
        sta p0
        lda #>($0400+10*40+1)
        sta p0+1
        jsr vwait
        ldx #0
@r      cpx rows
        beq @x
        ldy #37
@c      lda (p0),y
        asl a
        cpx sel                 ; (c set: from there on)
        beq @y
        clc
@y      ror a
        sta (p0),y
        dey
        bpl @c
        jsr down
        inx
        bne @r                  ; (always)
@x      rts
; wipe: the rows from 8 to 16, white
wipe    ldx #180
@l      lda #$20
        sta $0400+8*40-1,x
        sta $0400+8*40+179,x
        lda #1
        sta $d800+8*40-1,x
        sta $d800+8*40+179,x
        dex
        bne @l
        rts

; mkname: the image file's name to fnbuf: 12 letters of the disk's, and what an
;         SD2IEC knows an image by.  x: its length
mkname  ldx #0
@n      lda dh_file,x
        beq @t
        sta fnbuf,x
        inx
        cpx #12
        bne @n
@t      dex
        lda fnbuf,x
        cmp #$20
        beq @t
        inx
        lda dh_kind
        asl a
        asl a
        tay
@e      lda exts,y
        sta fnbuf,x
        inx
        iny
        tya
        and #3
        bne @e
        rts
exts    petsc ".D64.D71.D81.DNP"

; ------------------------------------------------------------
; opendst: the drive ready for the first write: formatted if asked for, the
;          right kind of disk; or the image file made.  c set: "s"
; ------------------------------------------------------------
opendst tsx
        stx osp
        bne @again              ; (always)
@err    jsr saydrv
        jsr retry
        jmp @again
@nodrv  lda #<m_nodrv
        ldy #>m_nodrv
@say    jsr askagain
@again  jsr closeall
        jsr opencmd
        bcs @nodrv
        jsr status
        lda #0
        sta fok                 ; (another disk, maybe)
        sta pcur
        sta card
        lda dtype               ; (an SD2IEC: where it is on its card)
        cmp #t_sd
        bne @tp
        inc card
        bne @np                 ; (always)
@tp
        jsr topart              ; which partition, on a CMD drive
        bcs @again
@np     lda toimg
        beq @bx5
        jmp @img
@bx5    lda pcur                ; (a CMD drive has no such command)
        bne @f
        lda dh_kind             ; a 1571: one side or both
        cmp #2
        bcs @f
        jsr sides
@f      lda fmt
        beq @kind
        lda #<m_fmt
        ldy #>m_fmt
        jsr print
        jsr format
        bcs @err
        inc fok
@kind   jsr openbuf
        bcs @err
        jsr whatkind
        bcs @err
        ldy pcur                ; (a native partition never formatted: by its
        dey                     ; size)
        bne @k3
        cpx #k_nat
        bne @k3
        cmp ptrk
        bcs @k3
        lda ptrk
@k3     cpx dh_kind
        bne @wrong
        cmp dh_trk              ; (as many tracks, or more)
        bcc @wrong
        lda #0                  ; (this one it is: formatted once only)
        sta fmt
        lda fok                 ; what the format fills a block with
        beq @r
        dec fok
        ldy pcur                ; (a CMD drive's format does not, nor does a
        bne @r                  ; native partition's)
        cpx #k_nat
        beq @r
        lda dh_trk              ; (nor does a 1541's go past 35 tracks)
        cpx #k_1541
        bne @rn
        cmp #36
        bcs @r
@rn     lda #2                  ; (track 1's is different)
        ldx #0
        jsr readsec
        bcs @r
        lda ibuf
        sta fu
        lda ibuf+1
        sta fv
        ldx #2
@u      cmp ibuf,x
        bne @r
        inx
        bne @u
        inc fok
@r      clc
        rts
@wrong  lda #<m_wrong
        ldy #>m_wrong
        jmp @say
@noroom lda #<m_room
        ldy #>m_room
        jmp @say
@img    lda dtype               ; (a 1571 is a one-sided drive until it is told)
        cmp #t_71
        bne @im
        lda #1
        jsr sides
@im     jsr room
        bcs @noroom
        jsr mkname
        ldy #0
@pw     lda pwr,y
        sta fnbuf,x
        inx
        iny
        cpy #4
        bne @pw
        txa
        ldx #<fnbuf
        ldy #>fnbuf
        jsr $ffbd
        lda #2
        ldx dev
        ldy #2
        jsr $ffba
        jsr $ffc0
        bcs @nod2
        jsr status
        bcs @er2
        rts
@nod2   jmp @nodrv
@er2    jmp @err
pwr     byte $2c,$50,$2c,$57
; sides: a 1571 to two sides (a: 1) or one (0)
sides   eor #$30
        sta u0m+4
        ldx #<u0m
        ldy #>u0m
        jsr sendcmd
        jmp status

; room: c set: the drive has fewer blocks free than the image file takes, by
;       the last line of a directory of no files
;   (254 bytes of the image a block: its sectors, and one more for each 127)
room    lda #255                ; (not told: it may do)
        sta free
        sta free+1
        ldx #<nofil
        ldy #>nofil
        jsr dir3
        bcs @le
        jsr $ffcf
        jsr $ffcf
@ln     jsr $ffcf               ; a line: its link, its number, text to a 0
        jsr $ffb7
        bne @le
        jsr $ffcf
        beq @le
        jsr $ffcf
        sta free
        jsr $ffcf
        sta free+1
@sk     jsr $ffb7
        bne @le
        jsr $ffcf
        bne @sk
        beq @ln                 ; (always)
@le     jsr $ffcc
        lda #3
        jsr $ffc3
        lda dh_secs
        sta p1
        sec
        sbc #1
        sta p0
        ldx dh_secs+1
        stx p1+1
        bcs @d
        dex
@d      inc p1
        bne @d1
        inc p1+1
        beq @y                  ; (65,536 or more: as when not told)
@d1     lda p0
        sec
        sbc #127
        sta p0
        bcs @d
        dex
        cpx #255
        bne @d
        lda free
        cmp p1
        lda free+1
        sbc p1+1
        bcs @y
        sec
        rts
@y      clc
        rts
free    byte 0,0
nofil   byte $24,$3a,$2e
u0m     byte $55,$30,$3e,$4d,$30,13,0

; askagain: the message at a/y; then RETURN, or S: out of opendst (c set).
;           RUN/STOP leaves, if there is a program to go back to
askagain
        jsr print
retry   lda #<m_retrs
        ldy #>m_retrs
        jsr print
@k      jsr getkey
        cmp #13
        beq @r
        cmp #$53
        beq @s
        cmp #3
        bne @k
        lda rmode
        beq @k
        jsr closeall
        jmp byex
@s      jsr closeall
        ldx osp
        txs
        sec
        rts
@r      jmp clrmsg

; topart: on a CMD drive with partitions: which to write to, of those that are
;         right for it.  c set: again from the start
topart  lda #0
        jsr getpart             ; (0: the current one)
        bcc @cmd
        clc
        rts
@cmd    lda pinfo
        sta pcur
        lda pinfo+2
        sta pnow
        sta parti
        jsr partdir             ; the numbers in the drive's list
        ldx #31
        lda #0
        sta partn
@z      sta plist,x
        dex
        bpl @z
        bcs @le
        jsr $ffcf
        jsr $ffcf
@ln     jsr $ffcf               ; a line: its link, its number, text to a 0
        jsr $ffb7
        bne @le
        jsr $ffcf
        beq @le
        jsr $ffcf
        sta t0
        jsr $ffcf
        bne @sk                 ; (255: the drive's own, and its name)
        lda t0
        beq @sk
        cmp #255
        beq @sk
        jsr pbit
        ora plist,x
        sta plist,x
        inc partn
@sk     jsr $ffb7
        bne @le
        jsr $ffcf
        bne @sk
        beq @ln                 ; (always)
@le     jsr $ffcc
        lda #3
        jsr $ffc3
        lda partn               ; only one: nothing to ask
        cmp #2
        bcs @many
        clc
        rts
@many   lda #1                  ; from the current one on
        sta partd
        lda partn
        sta partry
        lda parti
        jsr pbit
        and plist,x
        beq @nx1
@try    lda parti
        jsr getpart
        bcs @nx
        jsr pfits
        bcc @show
@nx     dec partry
        beq @none
@nx1    jsr pnext
        jmp @try
@none   lda #<m_nopar
        ldy #>m_nopar
        jsr askagain
        sec
        rts
@show   lda #<m_part
        ldy #>m_part
        jsr print
        lda #<($0400+17*40+14)
        sta p0
        lda #>($0400+17*40+14)
        sta p0+1
        lda pinfo+2
        jsr dec3
        ldx #0
@n      lda pinfo+3,x
        and #$7f
        cmp #$20                ; (its padding: shifted spaces)
        beq @ns
        cmp #$40
        bcc @ns
        and #$3f
@ns     sta $0400+17*40+20,x
        inx
        cpx #16
        bne @n
@k      jsr getkey
        ldx #1
        cmp #$2b
        beq @go
        ldx #255
        cmp #$2d
        beq @go
        cmp #13
        bne @k
        jsr clrmsg
        lda pinfo
        sta pcur
        lda pinfo+2
        cmp pnow
        beq @ok                 ; (as it is: in whatever directory it is in)
        jsr setpart
        bcc @ok
        jsr saydrv
        jsr retry
        sec
        rts
@ok     clc
        rts
@go     stx partd
        lda partn
        sta partry
        bne @nx1                ; (always)
; pnext: the list's next number, or the one before
pnext   lda parti
        clc
        adc partd
        sta parti
        jsr pbit
        and plist,x
        beq pnext
        rts
; pbit: x, a: the byte and the bit in plist for partition a
pbit    pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        and #7
        tay
        lda #0
        sec
@l      rol a
        dey
        bpl @l
        rts

; pfits: c clear: the partition in pinfo can take this disk (or a file)
pfits   ldx pinfo
        beq @no
        cpx #6
        bcs @no
        lda toimg
        bne @yes
        dex
        beq @nat
        lda pkind-1,x
        cmp dh_kind
        bne @no
@yes    clc
        rts
@nat    lda dh_kind
        cmp #k_nat
        bne @no
        lda ptrk
        cmp dh_trk
        bcs @yes
@no     sec
        rts
pnow    byte 0
partn   byte 0
parti   byte 0
partd   byte 0
partry  byte 0

; format: with the disk's own id. c set: the drive's error.  (its name comes
;         with the block that is in)
format  lda dh_id
        jsr @let
        sta nid
        lda dh_id+1
        jsr @let
        sta nid+1
        ldx #<nzero
        ldy #>nzero
        jsr sendcmd
        jmp status
@let    cmp #$2c                ; what would end the command, or have it clear
        beq @m                  ; the directory only: "-"
        cmp #$20
        bcs @o
@m      lda #$2d
@o      rts
nzero   petsc "N0:BACKUP,"
nid     byte 0,0,13,0

; (the messages that only this needs; the others are in restore.asm)
m_none  at 17,1,"No drive here can take this disk.",10
        at 19,1,"Switch one on, then look again.",7
        done
m_part  at 17,1,"To partition     :{>38}"
        at 18,1,"RETURN, or + and - for the others"
        done
m_nopar at 20,1,"No partition there that fits this disk",10
        done
m_wrong at 20,1,"Wrong kind of disk, or too small",10
        done
m_room  at 20,1,"Not enough room for the image file",10
        done
