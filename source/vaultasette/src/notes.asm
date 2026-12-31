; ------------------------------------------------------------
; the notes: a program of its own, on the disk beside Vaultasette. pages of
; text (notes.txt, made into screen codes by dtbuild) under the same bar
; a page: its name (21 codes), 17 colours, 17 rows of 38 codes
;
; Copyright (c) 2026 Nathan Butcher, driven by Claude Opus 5.6. zlib
; licence: see LICENSE.
; ------------------------------------------------------------
getin   = $ffe4
chrout  = $ffd2
pg      = $fb                   ; the page (pointer), $fd: a row on the screen
rows    = 17
wide    = 38
tit     = 21

*=$0801
        byte $0b,$08,$0a,$00,$9e,$32,$30,$36,$31,$00,$00,$00
*=$080d
start   lda $d020               ; the user's colours come back at the end
        sta oldc
        lda $d021
        sta oldc+1
        lda $286
        sta oldc+2
        lda #0
        sta $d020
        sta $d021
        sta page
        lda #$0e                ; capitals and small letters
        jsr chrout
        lda #$93
        jsr chrout
        ldx #0                  ; every row's colour is new
        lda #$ff
@f      sta was,x
        inx
        cpx #rows
        bne @f
        ldx #39                 ; the bar, the line and the keys
@b      lda #$62
        sta $0400,x
        lda #$a0
        sta $0428,x
        lda #$e2
        sta $0450,x
        lda #14
        sta $d800,x
        sta $d828,x
        sta $d850,x
        lda keys,x
        sta $0400+23*40,x
        lda #15
        sta $d800+23*40,x
        cpx #0
        beq @e
        cpx #39
        beq @e
        lda #$40
        sta $0400+22*40,x
        lda #11
        sta $d800+22*40,x
@e      dex
        bpl @b
        ldx #16
@n      lda name,x
        ora #$80
        sta $0429,x
        dex
        bpl @n

show    lda page                ; where its text is
        asl a
        tax
        lda tab,x
        sta pg
        lda tab+1,x
        sta pg+1
@w      lda $d011               ; from below the last row on: the beam does
        bmi @w                  ; not catch up with it, on PAL or NTSC, and a
@v      lda $d012               ; page is never seen half done
        cmp #220
        bne @v
        ldy #tit-1
@t      lda (pg),y
        sta $0428+18,y
        dey
        bpl @t
        lda pg                  ; its rows
        clc
        adc #tit+rows
        sta @fr+1
        lda pg+1
        adc #0
        sta @fr+2
        lda #<($0400+4*40+1)
        sta @to+1
        sta $fd
        lda #>($0400+4*40+1)
        sta @to+2
        lda #0
        sta row
@r      ldx #wide-1
@fr     lda $ffff,x
@to     sta $ffff,x
        dex
        bpl @fr
        lda row                 ; its colour, if it is another than before
        clc
        adc #tit
        tay
        lda (pg),y
        ldx row
        cmp was,x
        beq @s
        sta was,x
        pha
        lda @to+2
        clc
        adc #$d4
        sta $fe
        pla
        ldy #wide-1
@c      sta ($fd),y
        dey
        bpl @c
@s      lda @fr+1
        clc
        adc #wide
        sta @fr+1
        bcc @f
        inc @fr+2
        clc
@f      lda @to+1
        adc #40
        sta @to+1
        sta $fd
        bcc @t2
        inc @to+2
@t2     inc row
        lda row
        cmp #rows
        bne @r

key     jsr getin
        beq key
        cmp #3                  ; run/stop, q: the end
        beq quit
        cmp #$51
        beq quit
        cmp #$43                ; c, home: the contents
        beq @c
        cmp #$13
        beq @c
        ldx page
        cmp #$20                ; space, return, +, cursor down or right
        beq @n
        cmp #13
        beq @n
        cmp #$2b
        beq @n
        cmp #$11
        beq @n
        cmp #$1d
        beq @n
        cmp #$2d                ; -, cursor up or left
        beq @p
        cmp #$91
        beq @p
        cmp #$9d
        beq @p
        sec                     ; a number: that page
        sbc #$31
        bcc key
        cmp #pages-1
        bcs key
        adc #1                  ; (c is clear)
        bne @s                  ; (always)
@c      lda #0
        beq @s                  ; (always)
@n      inx
        cpx #pages
        bcc @x
        ldx #0
@x      txa
@s      sta page
        jmp show
@p      dex
        bpl @x
        ldx #pages-1
        bne @x                  ; (always)

quit    lda oldc
        sta $d020
        lda oldc+1
        sta $d021
        lda oldc+2
        sta $286
        lda #$93
        jsr chrout
        lda #$8e
        jmp chrout

page    byte 0
row     byte 0
oldc    byte 0,0,0
was     byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
