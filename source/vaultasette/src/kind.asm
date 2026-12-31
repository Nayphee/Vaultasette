; ------------------------------------------------------------
; drives by the KERNAL (in both programs). file 15 is the drive's command
; channel, file 2 a buffer in it ("#")
;   dev: the drive.   uses zp: kt, ks (a track and sector)
; ------------------------------------------------------------
; opencmd: file 15.  c set: nothing there
opencmd lda #0
        jsr $ffbd
        lda #15
        ldx dev
        ldy #15
        jsr $ffba
        jsr $ffc0               ; (this sends nothing: it can't tell)

; present: c set: no drive has the number dev. (to read from one that is not
;          there would wait for ever while another one is on the bus)
present lda #0
        sta $90
        lda dev
        jsr $ffb1               ; listen, second: no answer to these is bit 7
        lda #$6f
        jsr $ff93
        lda $90
        pha
        jsr $ffae
        pla
        asl a
        rts

; openbuf: file 2, a buffer.  c set: none
openbuf lda #1
        ldx #<hash
        ldy #>hash
        jsr $ffbd
        lda #2
        ldx dev
        ldy #2
        jsr $ffba
        jsr $ffc0
        bcs @x
        jsr $ffb7
        asl a
        bcs @x
        jmp status
@x      rts
hash    byte $23
; closeall: both files
closeall
        jsr $ffcc
        lda #2
        jsr $ffc3
        lda #15
        jsr $ffc3
        jmp $ffcc

; status: the drive's message to stbuf (0 after it).  a: its number, tens in
;         the high four bits; c set: 20 or more
status  jsr $ffcc
        ldx #15
        jsr $ffc6
        bcs @no
        ldx #0
        stx stbuf+5
@l      jsr $ffcf
        cmp #13
        beq @e
        sta stbuf,x
        jsr $ffb7
        bne @e
        inx
        cpx #38
        bne @l
@e      lda #0
        sta stbuf,x
        jsr $ffcc
        ldx #$30                ; (the first "0" of an "ok" may come half shifted
        lda stbuf+5             ; out, $cc say: DESIGN.md. so "00, OK" goes by its
        cmp #$4b                ; last letter: no other message has it there,
        beq @f
        lda stbuf
        eor #$30
        cmp #10
        bcc @d
        ldx #$3f                ; and one with no number is an error)
@f      stx stbuf
@d      lda stbuf
        and #15
        asl a
        asl a
        asl a
        asl a
        sta stnum
        lda stbuf+1
        and #15
        ora stnum
        sta stnum
        cmp #$20
        rts
@no     lda #$74                ; (no drive: as if not ready)
        sec
        rts
stnum   byte 0

; blkcmd: "U" and a (1 to read, 2 to write), file 2's buffer and track kt,
;         sector ks.  c set: refused, a the drive's error
blkcmd  ora #$30
        sta bcm+1
        lda kt
        ldx #6
        jsr @dec
        lda ks
        ldx #10
        jsr @dec
        ldx #15
        jsr $ffc9
        bcs @no
        ldx #0
@o      lda bcm,x
        jsr $ffd2
        inx
        cpx #bcmend-bcm
        bne @o
        jmp status
@no     lda #$74
        rts
@dec    ldy #$30                ; a as three digits at bcm+1,x
        sec
@h      sbc #100
        bcc @h1
        iny
        bne @h
@h1     adc #100
        pha
        tya
        sta bcm+1,x
        pla
        ldy #$30
        sec
@t      sbc #10
        bcc @t1
        iny
        bne @t
@t1     adc #$3a
        sta bcm+3,x
        tya
        sta bcm+2,x
        rts
bcm     byte $55,$31,$3a,$32,$20,$30,$20,$30,$30,$30,$20,$30,$30,$30,13
bcmend

; spt: the sectors on track a of a disk of kind x (0: 256).  keeps x
spt     cpx #k_nat
        beq @v256
        cpx #k_1581
        beq @v40
        cpx #k_1571
        bne @z
        cmp #36
        bcc @z
        sbc #35
@z      cmp #18
        bcc @v21
        cmp #25
        bcc @v19
        cmp #31
        bcc @v18
        lda #17
        rts
@v21     lda #21
        rts
@v19     lda #19
        rts
@v18     lda #18
        rts
@v40     lda #40
        rts
@v256    lda #0
        rts
