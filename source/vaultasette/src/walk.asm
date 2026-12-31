; ------------------------------------------------------------
; walk    the packer's search: in place of native's (search.asm), with the same
;         answers. the matches at ip worth having: along the chain of places
;         with the same two bytes, nearest first, each longer than the last.
;         jsr a/x (low, high) for each: dist its place, best its length, ol/oh
;         its offset
;   in: y = the window's page, cbank, dbank, maxl (2 or more), depth
;   the chain (mkdist's table, bank dbank): for each place, at twice its number
;   + 2, the place before it with those two bytes, + 1; 0: none. so what is
;   fetched is where the next one is, and jl/jh have a place + 1 all along
;   a place is worth a comparison only if it has the two bytes that a match one
;   longer than the best so far would end in. nine in ten have not, and cost 13
;   accesses to the REU's registers, not 18, and 3 or 4 bytes. those accesses
;   are what an Ultimate waits for: its CPU is 64 times as fast, they are not
;   once a match has 16 bytes, 32 places more at most
; ------------------------------------------------------------
walk    sta @hand+1
        stx @hand+2
        sty @win+1
        sty @wb+2
        sty @wa+2
        lda #1
        sta best
        lda depth
        sta left
        ldx ip+1                ; (the first: it always has its two bytes)
        lda ip
        clc
        adc #1
        bcc @i
        inx
@i      stx jh
        asl a
        sta rreu
        lda jh
        rol a
        sta rreu+1
        lda dbank
        adc #0
        sta rreu+2
        lda #0
        sta rc64+1
        lda #<jl
        sta rc64
        lda #2
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda jl
        ora jh
        bne @ver
@done   rts

@ver    lda maxl                ; the first two bytes are the same: the rest
        sec
        sbc #2
        beq @full
        sta rlen
        lda jl
        clc
        adc #1
        sta rreu
        lda jh
        adc #0
        sta rreu+1
        lda cbank
        sta rreu+2
        ldx q
        inx
        inx
        stx rc64
@win    lda #>dwin
        sta rc64+1
        lda #verify
        sta rcmd
        bit $d020
        lda rstat
        and #$20
        beq @full
        lda rc64                ; (vadj past the first difference)
        sec
        sbc vadj
        sec
        sbc q
        bne @len                ; (always)
@full   lda maxl
@len    cmp best
        beq @no
        bcc @no
        sta best
        cmp #16
        bcc @gd
        lda left
        cmp #33
        bcc @gd
        lda #32
        sta left
@gd     lda jl
        sec
        sbc #1
        sta dist
        lda jh
        sbc #0
        sta dist+1
        lda ip
        sec
        sbc dist
        sta ol
        lda ip+1
        sbc dist+1
        sta oh
@hand   jsr mhand
        lda best
        cmp maxl
        bcs @done
        tax                     ; what a longer one has at its end
        dex
        dex
        stx @bo+1
        adc q                   ; (c clear)
        tay
@wb     lda dwin,y
        sta @b1+1
        dey
@wa     lda dwin,y
        sta @b0+1
@no     lda #0
        sta rc64+1
        ldx #<jl
        ldy #2

@next   dec left
        beq @x
        lda jl                  ; the place before this one
        asl a
        sta rreu
        lda jh
        rol a
        sta rreu+1
        lda dbank
        adc #0
        sta rreu+2
        stx rc64                ; (jl)
        sty rlen                ; (2)
        lda #fetch
        sta rcmd
        bit $d020
        lda jh
        beq @low
@some   lda jl                  ; its two bytes there, to t0 and t1 (they come
        clc                     ; after jl and jh: the REU goes on from there)
@bo     adc #0
        sta rreu
        lda jh
        adc #0
        sta rreu+1
        lda cbank
        sta rreu+2
        sty rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda t1
@b1     cmp #0
        bne @next
        lda t0
@b0     cmp #0
        bne @next
        jmp @ver
@low    lda jl                  ; (none, or one of the first 255)
        bne @some
@x      rts
