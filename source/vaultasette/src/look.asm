; ------------------------------------------------------------
; how the backup program looks: a page for each stage, under a bar that stays
; put and over a line with the key that goes on. capitals and small letters.
; the pages' own words go straight to the screen (put), what depends on the
; disk goes through the KERNAL (print), at a row that rowat sets
; ------------------------------------------------------------
r_top   = 4                     ; every page: its first row
r_note  = 16                    ; the work page: what it does now
r_say   = 11                    ; the tape's page: what the user does now
r_err   = 19                    ; every page: what went wrong
r_key   = 23                    ; and the key that goes on
ansc    = 33                    ; the questions: their answers' column
b_read  = 410                   ; the bars' places (10,10 and 12,10)
b_tape  = 490
barw    = 28

; put: the texts at a/y (dtbuild's at): each its place, with its colour in the
;      upper half of the high byte, its screen codes ($fe: a run, how many
;      and of what), $ff; at the end 0, 0
put     sta pt
        sty pt+1
@part   jsr nextc
        sta xc
        sta xr
        jsr nextc
        beq @x
        lsr a
        lsr a
        lsr a
        lsr a
        sta xr+2
        txa
        and #3
        ora #$d8
        sta xr+1
        eor #$dc
        sta xc+1
@c      jsr nextc
        cmp #$ff
        beq @part
        ldx #1
        cmp #$fe
        bne @one
        jsr nextc
        sta xl
        jsr nextc
        jmp @s
@one    stx xl
@s      sta (xc),y
        pha
        lda xr+2
        sta (xr),y
        pla
        inc xr
        inc xc
        bne @n
        inc xr+1
        inc xc+1
@n      dec xl
        bne @s
        beq @c                  ; (always)
@x      rts
nextc   ldy #0                  ; a, x: the next byte at pt (z: it is 0). y: 0
        lda (pt),y
        inc pt
        bne @x
        inc pt+1
@x      tax
        rts

; page: a new page, its name (for put) at a/y; the cursor on its first row.
;       every name is as wide as the widest and goes over the one before it
;       first of all, with the beam below the bar; the rest of the bar is
;       written as it is already
page    pha
        tya
        pha
        lda #$0e                ; capitals and small letters
        jsr chrout
        jsr border
        pla
        tay
        pla
        jsr put
        lda #<p_bar
        ldy #>p_bar
        jsr put
        ldx #220
        lda #$20
@c      sta $0477,x
        sta $0553,x
        sta $062f,x
        sta $070b,x
        dex
        bne @c
        lda #<p_line
        ldy #>p_line
        jsr put
        ldx #r_top

; rowat: the cursor to row x, column 1, in light grey (and no row there part
;        of the one above it)
rowat   txa
        pha
        ldx #24
@l      lda $d9,x
        ora #$80
        sta $d9,x
        dex
        bpl @l
        pla
        tax
        ldy #1
        clc
        jsr $fff0
        lda #$9b
        jmp chrout

; wipe: row x to its end, and the cursor there
wipe    jsr rowat
        ldy #39
        lda #$20
@l      sta ($d1),y
        dey
        bpl @l
        rts

; askat: the text at a/y on row x, which is cleared
askat   pha
        tya
        pha
        jsr wipe
        pla
        tay
        pla

; print: as native's, with a margin
print   sta @l+1
        sty @l+2
        ldx #0
@l      lda $ffff,x
        beq @x
        jsr chrout
        cmp #13
        bne @n
        lda #$20
        jsr chrout
@n      inx
        bne @l
@x      rts

; showline: how far the packer is (after a key: the picture is off else)
progress
        lda shown
        bne showline
        rts
showline
        ldx #r_note+1
        jsr rowat
        lda #<m_pass
        ldy #>m_pass
        jsr print
        lda final
        clc
        adc #$31
        jsr chrout
        lda #<m_at
        ldy #>m_at
        jsr print
        lda epl
        ldx eph
        jsr prdec
        lda final
        beq @t
        lda #<m_out
        ldy #>m_out
        jsr print
        lda obytes
        ldx obytes+1
        jsr prdec
@t      lda #$20
        jmp chrout

; bar: the bar at a (its place's low byte): lba of secs (x 0), or clba (x 4)
bar     sta xr
        lda #>($d800+b_read)
        sta xr+1
        lda lba,x
        sta t2
        lda lba+1,x
        sta t3
        lda #0
        sta t0
        sta t1
        tax                     ; the places it fills
        ldy #barw
@l      lda t0
        clc
        adc t2
        sta t0
        lda t1
        adc t3
        sta t1
        bcs @s
        lda t0
        cmp secs
        lda t1
        sbc secs+1
        bcc @n
@s      lda t0
        sec
        sbc secs
        sta t0
        lda t1
        sbc secs+1
        sta t1
        inx
@n      dey
        bne @l
        stx t0
@c      lda #3
        cpy t0
        bcc @p
        lda #11
@p      sta (xr),y
        iny
        cpy #barw
        bne @c
        rts

; pgdeck: the page for what the user does to the deck: its keys, STOP lit
pgdeck  lda #<p_deck
        ldy #>p_deck
        jsr page
        lda #<w_deck
        ldy #>w_deck
        jsr put
        lda #k_stop

; keys: the deck's keys drawn, those in a (k_stop and so on) lit
k_stop  = 1
k_ffwd  = 2
k_rew   = 4
k_play  = 8
k_rec   = 16
keys    sta t0
        ldx #37                 ; (five of them, 6 wide, 2 apart)
@l      txa
        and #7
        cmp #6
        bcs @n
        cmp #5
        bne @s
        ldy #11                 ; the next one, from the right
        lsr t0
        bcc @y
        ldy #1
        cpx #8
        bcs @y
        ldy #10                 ; (RECORD: red)
@y      sty t1
@s      lda #$62
        sta $0400+4*40+1,x
        lda #$e2
        sta $0400+6*40+1,x
        lda t1
        sta $d800+4*40+1,x
        sta $d800+5*40+1,x
        sta $d800+6*40+1,x
@n      dex
        bpl @l
        rts

; tell: what the user does now: the text at a/y, the keys x lit
tell    pha
        tya
        pha
        txa
        jsr keys
        ldx #r_say+1
        jsr wipe
        pla
        tay
        pla
        ldx #r_say
        jmp askat

; pgwork: the page it works on
pgwork  lda #<p_work
        ldy #>p_work
        jsr page
        lda #<w_work
        ldy #>w_work
        jsr put
        ldx #barw-1
        lda #$a0
@b      sta $0400+b_read,x
        sta $0400+b_tape,x
        dex
        bpl @b
        lda #<b_read
        ldx #0
        jsr bar
        lda #<b_tape
        ldx #4
        jsr bar
        jsr disktap
        lda plain
        beq @u
        ldx #r_key              ; (there is no packing to look at)
        jsr wipe
@u      jmp used

; disktap: the values of the four rows: the name, the disk, the tape (and used)
disktap ldx #4
        jsr valat
        ldx #0
@n      lda dh_pnam,x
        cmp #$c0                ; (a capital)
        bcs @o
        and #$7f                ; (no colours, no cursor)
        cmp #$20
        bcc @p
        cmp #$22                ; (nor what a quote does to those)
        bne @o
@p      lda #$2e
@o      jsr chrout
        inx
        cpx #16
        bne @n
        ldx #5
        jsr valat
        jsr prkind
        ldx #6
        jsr valat
        jsr prspd
        lda selfx
        beq @x
        lda #<m_selfx
        ldy #>m_selfx
        jsr print
@x      rts

prspd   lda spd
        asl a
        tax
        lda spds,x
        ldy spds+1,x
        jmp print

; ans: the answers' column, in white
ans     lda #ansc
        bne incol               ; (always)

; used: the tape used so far, the sides before with it
used    ldx #7
        jsr valat
        lda sidet
        clc
        adc sideu
        pha
        lda sidet+1
        adc sideu+1
        tax
        pla

; prmin: a/x seconds, as minutes and seconds
prmin   sta t0
        stx t1
        ldy #0
        sty t2
@d      lda t0
        sec
        sbc #60
        tax
        lda t1
        sbc #0
        bcc @e
        sta t1
        stx t0
        iny
        bne @d
        inc t2                  ; (256 minutes)
        bne @d
@e      tya
        ldx t2
        jsr prdec
        lda #<m_min
        ldy #>m_min
        jsr print
        lda t0
        ldx #0
        jsr prdec
        lda #<m_s
        ldy #>m_s
        jmp print

; valat: a value on row x: its column, in white
valat   jsr rowat
        lda #10
incol   sta $d3
        lda #5
        jmp chrout

; prkind: the disk's kind and tracks
prkind  lda dkind
        asl a
        tax
        lda kinds,x
        ldy kinds+1,x
        jsr print
        lda trks
        ldx #0
        jsr prdec
        lda #<m_trks
        ldy #>m_trks
        jmp print

; the bar and the pages' names; the menu; the pages' own words
p_bar   at 1,0," Vaultasette{20*6}",14r
        at 1,39,"{a0}",14
        at 0,0,"{62*40}",14
        at 2,0,"{e2*40}",14
        done
p_line  at 22,1,"{40*38}",11
        done
p_menu  at 1,18,"{20*12}Main menu",14r
        done
p_disk  at 1,18,"{20*7}Back up a disk",14r
        done
p_img   at 1,18,"Back up an image file",14r
        done
p_deck  at 1,18,"{20*9}Set the tape",14r
        done
p_work  at 1,18,"{20*11}Backing up",14r
        done
p_done  at 1,18,"{20*17}Done",14r
        done
w_menu  at 4,7,"{62*26}",12
        at 5,7,"{a0}",12
        at 5,8," Vaultasette 1.2      A ",1r
        at 5,32,"{a0}",12
        at 6,7,"{a0}",12
        at 6,8," Disk to tape backup    ",14r
        at 6,32,"{a0}",12
        at 7,7,"{a0}",12
        at 7,8,"{a0*5}",1
        at 7,14,"{70}{6e} {a0*6} {70}{6e}",15
        at 7,27,"{a0*5}",1
        at 7,32,"{a0}",12
        at 8,7,"{a0}",12
        at 8,8,"{a0*5}",1
        at 8,14,"{6d}{7d} {a0*6} {6d}{7d}",15
        at 8,27,"{a0*5}",1
        at 8,32,"{a0}",12
        at 9,7,"{e2*5}{a0*16}{e2*5}",12
        at 11,7," F1 ",14r
        at 11,13,"Back up a disk",1
        at 13,7," F3 ",14r
        at 13,13,"Back up an image file",1
        at 15,7," F5 ",14r
        at 15,13,"Restore from a tape",1
        at 17,7," F7 ",14r
        at 17,13,"Check a tape",1
        at 19,7," Q  ",14r
        at 19,13,"Quit",1
        at 23,1,"Copyright (c) 2026 Nathan Butcher,",12
        at 24,1,"driven by Claude Opus 5.6. zlib licence",12
        done
w_deck  at 5,1," REC  ",11r
        at 5,9," PLAY ",11r
        at 5,17," REW  ",11r
        at 5,25," FFWD ",11r
        at 5,33," STOP ",11r
        at 23,1,"RUN/STOP: back to the menu",12
        done
w_work  at 10,1,"Read",12
        at 12,1,"On tape",12
        at 14,1,"{40*38}",11
        at 19,1,"Leave the tape's keys down to the end.",7
        at 20,1,"The picture goes off while it works.",12
        at 23,1,"Any key while it packs: how far it is",12
; (the work page has these too)
w_done  at 4,1,"Name",12
        at 5,1,"Disk",12
        at 6,1,"Tape",12
        at 7,1,"Used",12
        at 8,1,"{40*38}",11
        done
