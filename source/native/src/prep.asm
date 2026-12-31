; ------------------------------------------------------------
; setreu  the REU's registers for a block: c64 address p0, REU address
;         a (bank), y (bits 15-8), 0 (bits 7-0); length x pages
; ------------------------------------------------------------
setreu  sta rreu+2
        sty rreu+1
        lda #0
        sta rreu
        sta rlen
        sta rctl
        stx rlen+1
        lda p0
        sta rc64
        lda p0+1
        sta rc64+1
        rts

; ------------------------------------------------------------
; mkdiff  the differences: bank 1 byte i = byte i+1 less byte i of bank 0
;         (the last: 0)
;   uses: a, x, y, p0, t0, t1, iob, dbuf
; ------------------------------------------------------------
mkdiff  lda #0
        sta t0                  ; the page
@page   jsr getsrc
        ldx #0
@b      lda iob+1,x
        sec
        sbc iob,x
        sta dbuf,x
        inx
        bne @b
        lda n+1                 ; the program's last byte is in this page?
        ldx n
        bne @a
        sec
        sbc #1
@a      cmp t0
        bne @put
        dex                     ; (n - 1, its low byte)
        lda #0
        sta dbuf,x
@put    php                     ; (z: the last page)
        lda #<dbuf
        sta p0
        lda #>dbuf
        sta p0+1
        lda #1
        ldy t0
        ldx #1
        jsr setreu
        lda #stash
        sta rcmd
        bit $d020
        inc t0
        plp
        bne @page
        rts

; getsrc: page t0 of the bytes in bank cbank and one byte more, to iob
getsrc  lda #<iob
        sta p0
        lda #>iob
        sta p0+1
        lda cbank
        ldy t0
        ldx #1
        jsr setreu
        lda #1
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        rts

; ------------------------------------------------------------
; mkdist  for each position of the bytes in bank cbank, the distance back
;         to the last place with the same two bytes (0: none), 2 bytes
;         each to bank dbank on. the positions that count are 0 to
;         p1 - 1; the rest up to n - 1 get 0
;   uses: a, x, y, p0, t0-t3, jl, jh, iob, dbuf, banks 6 and 7
; ------------------------------------------------------------
mkdist  lda #0                  ; no pair seen yet: 128 KB of zeros
        sta t1
        lda #<t1
        sta p0
        lda #>t1
        sta p0+1
        lda #6
        jsr @clr
        lda #7
        jsr @clr
        lda #0
        sta t0
        sta jl                  ; the position + 1
        sta jh
@page   jsr getsrc
        lda #<dist              ; the pair's last place is swapped with this one
        sta rc64
        lda #>dist
        sta rc64+1
        ldy #0
        sty rlen+1
@b      inc jl
        bne @j
        inc jh
@j      lda jl                  ; past the last pair that counts?
        cmp p1
        lda jh
        sbc p1+1
        bcc @do
        lda jl
        cmp p1
        bne @no
        lda jh
        cmp p1+1
        bne @no
@do     lda #<dist
        sta rc64
        lda #2
        sta rlen
        lda jl
        sta dist
        lda jh
        sta dist+1
        lda iob,y               ; the pair's place: $60000 + 2 * the pair
        asl a
        sta rreu
        lda iob+1,y
        rol a
        sta rreu+1
        lda #3
        rol a
        sta rreu+2
        lda #swap
        sta rcmd
        bit $d020
        lda dist
        ora dist+1
        beq @put                ; (a = 0: none)
        lda jl
        sec
        sbc dist
        pha
        lda jh
        sbc dist+1
        tax
        pla
        jmp @two
@no     lda #0
@put    tax
@two    sta t2
        stx t3
        tya                     ; two bytes a position
        asl a
        tax
        bcs @hi
        lda t2
        sta dbuf,x
        lda t3
        sta dbuf+1,x
        jmp @nx
@hi     lda t2
        sta dbuf+$100,x
        lda t3
        sta dbuf+$101,x
@nx     iny
        beq @pe
        jmp @b
@pe
        lda #<dbuf
        sta p0
        lda #>dbuf
        sta p0+1
        lda t0
        asl a
        tay
        lda dbank
        adc #0
        ldx #2
        jsr setreu
        lda #stash
        sta rcmd
        bit $d020
        inc t0
        lda t0                  ; pages of the program: (n + 255) / 256
        ldx n
        beq @e
        clc
        sbc n+1                 ; (t0 - 1 - n's high byte)
        bne @page0
        rts
@e      cmp n+1
        beq @done
@page0  jmp @page
@done   rts
@clr    ldy #0
        ldx #0                  ; (length 0: 64 KB)
        jsr setreu
        lda #$80                ; from the one byte
        sta rctl
        lda #stash
        sta rcmd
        bit $d020
        lda #0
        sta rctl
        rts
