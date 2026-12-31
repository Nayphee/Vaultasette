; ------------------------------------------------------------
; a CMD drive's partitions (an FD, an HD, a RAMLink; an SD2IEC answers too)
; ------------------------------------------------------------
; getpart: partition a (0: the current one), file 15 open.   c set: not such a
;          drive.  else pinfo: its type (0: none; 1 native, 2 1541, 3 1571, 4
;          1581, 5 a 1581 for cp/m), its number at 2, its name at 3; ptrk: its
;          tracks, if it is a native one
getpart sta ptrk
        ldx #15
        jsr $ffc9
        bcs @no
        lda #$47                ; "g-p", the number, a return
        jsr $ffd2
        lda #$2d
        jsr $ffd2
        lda #$50
        jsr $ffd2
        lda ptrk
        beq @c
        jsr $ffd2
@c      lda #13
        jsr $ffd2
        jsr $ffcc
        ldx #15
        jsr $ffc6
        bcs @no
        ldx #0
@l      jsr $ffcf
        sta pinfo,x
        inx
        jsr $ffb7
        bne @e
        cpx #31
        bne @l
@e      txa
        pha
        jsr status              ; (what is left of it, or "ok")
        pla
        cmp #30                 ; another drive's "syntax error" is shorter
        bcc @no
        lda pinfo
        cmp #8
        bcc @ok
        cmp #255                ; (the system's own)
        bne @no
@ok     lda pinfo+29            ; 128 blocks of 512 bytes a track
        asl a
        lda pinfo+28
        rol a
        bcs @max
        ldx pinfo+27
        beq @t
@max    lda #255
@t      sta ptrk
        jsr ramdos              ; (a RAMLink's are of 256 bytes, 256 a track)
        bne @hd
        lda pinfo+28
        ldx pinfo+27
        beq @t2
        lda #255
@t2     sta ptrk
@hd     clc
        rts
@no     jsr $ffcc
        sec
        rts
ptrk    byte 0
; ramdos: z set: a CMD drive that is a RAMLink or RAMDrive: "r" at $fea4 in it
ramdos  ldx #15
        jsr $ffc9
        ldx #0
@o      lda mrr,x
        jsr $ffd2
        inx
        cpx #6
        bne @o
        jsr $ffcc
        ldx #15
        jsr $ffc6
        jsr $ffcf
        pha
        jsr status              ; (what is left of the answer)
        pla
        cmp #$52
        rts
mrr     byte $4d,$2d,$52,$a4,$fe,1

; setpart: partition a selected.   c set: refused, stbuf says why
setpart pha
        ldx #15
        jsr $ffc9
        bcs @no
        lda #$43                ; "c", a shifted p, the number
        jsr $ffd2
        lda #$d0
        jsr $ffd2
        pla
        jsr $ffd2
        lda #13
        jsr $ffd2
        jmp status
@no     pla
        rts

; partdir: the drive's list of partitions as file 3, ready to be read.  c set:
;          none
partdir ldx #<pdir
        ldy #>pdir
; dir3: the list by the name at x/y (3 characters), so
dir3    lda #3
        jsr $ffbd
        lda #3
        ldx dev
        ldy #0
        jsr $ffba
        jsr $ffc0
        bcs @x
        jsr $ffb7
        asl a
        bcs @x
        ldx #3
        jsr $ffc6
@x      rts
pdir    byte $24,$3d,$50

; whatkind: as findkind, but a drive that says the partition is a 1541's,
;           1571's or 1581's is believed (pcur: its type; 0: no CMD drive)
whatkind
        ldx pcur
        dex
        beq @look               ; (1: native, or an SD2IEC with an image in it)
        bmi @look
        cpx #5
        bcs @look
        lda pktrk-1,x
        pha
        lda pkind-1,x
        tax
        pla
        clc
        rts
@look   jmp findkind
pkind   byte k_1541,k_1571,k_1581,k_1581
pktrk   byte 35,70,80,80
pcur    byte 0

; ------------------------------------------------------------
; findkind what the disk in the drive is, by which blocks it lets one read
;          (files 15 and 2 open)
;   out: c clear, x: k_1541 to k_nat, a: its tracks; or c set, a the error
; ------------------------------------------------------------
findkind
        lda #1                  ; sector 255: only a native partition
        ldx #255
        jsr @has
        bcc @nat
        lda #40                 ; track 40, sector 39: a 1581's
        ldx #39
        jsr @has
        bcc @k81
        lda #18                 ; a 1541's directory
        ldx #0
        jsr @try
        bcs @x
        jsr getbuf              ; its fourth byte: $80 on a two-sided disk
        lda ibuf+3
        bpl @k41
        lda #53
        ldx #0
        jsr @has
        bcs @k41
        lda #70
        ldx #k_1571
        rts
@k41    lda #42                 ; (some drives go further: a 1541 says no at once)
        ldx #0
        jsr @try
        lda #42
        bcc @kt
        lda #40
        ldx #0
        jsr @try
        lda #40
        bcc @kt
        lda #35
@kt     ldx #k_1541
        clc
        rts
@k81    lda #80
        ldx #k_1581
        rts
@nat    lda #1                  ; its last track: in the bam's first sector
        ldx #2
        jsr @try
        bcs @x
        jsr getbuf
        lda ibuf+8
        ldx #k_nat
        clc
@x      rts
@has    jsr @try                ; c clear: there is such a block, if it can be
        bcc @hx                 ; read or not (20 to 29). 66 says there is none
        cmp #$30                ; (and 74 in VICE's own drives)
@hx     rts
@try    sta kt
        stx ks
        lda #1
        jmp blkcmd
; readsec: track a, sector x to ibuf.  c set: the drive's error in a.  keeps -
readsec sta kt
        stx ks
        lda #1
        jsr blkcmd
        bcs @x
        jmp getbuf
@x      rts

; getbuf: the drive's buffer to ibuf.  c set: the drive stopped
getbuf  ldx #2
        jsr $ffc6
        bcs @x
        ldy #0
@l      jsr $ffcf
        sta ibuf,y
        iny
        bne @l
        jsr $ffb7               ; (bit 6 comes with the last byte)
        and #$83
        cmp #1
        php
        jsr $ffcc
        plp
@x      lda #$74                ; (as if not ready, if c is set)
        rts
