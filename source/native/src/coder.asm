; ------------------------------------------------------------
; codebit a decision through the probability at (pp),y: the bit in c. the
;         probability adapts; in the last pass the bit is written too
; direct  a bit at even odds, not adapted
;   keeps: x, y
; ------------------------------------------------------------
codebit ror ebit                ; (bit 7: the bit)
        stx esx
        lda (pp),y
        sta prob
        tax
        lda up0,x
        bit ebit
        bpl @u
        lda up1,x
@u      sta (pp),y
        ldx esx
        lda final
        bne encode
        rts
direct  ror ebit
        lda #128
        sta prob
        lda final
        bne encode
        rts

; ------------------------------------------------------------
; encode  the bit in ebit at P(0) = prob/256 into the range. the range is
;         24 bits with a low byte of 0, the low end 24 bits too (also 0);
;         both are shifted up before a decision, as the unpacker does
;   keeps: x, y
; ------------------------------------------------------------
encode  lda rgh
        bmi @mul
@sh     jsr shift
        asl rgm
        rol rgh
        bpl @sh
@mul    lda #0                  ; the split: rgh * prob
        sta plo
        sec
        ror prob
@ml     bcc @mn
        clc
        adc rgh
@mn     ror a
        ror plo
        lsr prob
        bne @ml
        sta phi
        bit ebit
        bmi @one
        sta rgh                 ; a 0: the lower part
        lda plo
        sta rgm
        rts
@one    lda lwm                 ; a 1: the upper part
        clc
        adc plo
        sta lwm
        lda lwh
        adc phi
        sta lwh
        bcc @r
        inc obyte               ; (into the bits shifted out: at most 7 of them)
@r      lda rgm
        sec
        sbc plo
        sta rgm
        lda rgh
        sbc phi
        sta rgh
        rts

; shift: the low end up a bit; every 8 a byte goes out
shift   asl lwm
        rol lwh
        rol obyte
        bcc @c
        inc ocarry              ; (the carry past a whole byte)
@c      dec obits
        beq byteout
        rts
; ------------------------------------------------------------
; byteout obyte and its carry to the stream: a byte waits (with the $ff
;         bytes after it) until the next shows whether a carry reaches it
;   keeps: x, y
; ------------------------------------------------------------
byteout lda #8
        sta obits
        inc obytes
        bne @a
        inc obytes+1
@a      lda ocarry
        bne @go
        lda obyte
        cmp #$ff
        bne @go
        inc ffrun
        bne @z
        inc ffrun+1
@z      lda #0
        sta obyte
        rts
@go     jsr outheld
        lda obyte
        sta cache
        lda #1
        sta cached
        lda #0
        sta obyte
        sta ocarry
        rts
; outheld: the waiting bytes, plus ocarry
outheld lda cached
        beq @x
        lda cache
        clc
        adc ocarry
        jsr putout
@l      lda ffrun
        ora ffrun+1
        beq @x
        lda ffrun
        bne @d
        dec ffrun+1
@d      dec ffrun
        lda #$ff
        clc
        adc ocarry
        jsr putout
        jmp @l
@x      rts
; putout: a to the stream (keeps x, y)
putout  sty esy
        ldy obufn
        sta obuf,y
        inc obufn
        bne @x
        jsr outpage
@x      ldy esy
        rts
; outpage: the stream's buffer to the REU
outpage lda #<obuf
        sta rc64
        lda #>obuf
        sta rc64+1
        lda outp
        sta rreu
        lda outp+1
        sta rreu+1
        lda outp+2
        cmp #8                  ; (past 512 KB: it does not pack)
        bcs @full
        sta rreu+2
        lda #0
        sta rlen
        lda #1
        sta rlen+1
        lda #stash
        sta rcmd
        bit $d020
        lda #0
        sta rlen+1
        inc outp+1
        bne @x
        inc outp+2
@x      rts
@full   lda #2
        jmp fail

; ------------------------------------------------------------
; codetok the token kind (0 literal, 1 near byte or delta match, 2 new
;         match, 3 repeat), tl bytes, offset eoff, its first byte ebyte,
;         at epl/eph; then the coder's own state moves past it
;   uses: a, x, y, t0-t3
; ------------------------------------------------------------
codetok lda #>small             ; literal or not
        sta pp+1
        lda ehist
        and #15
        tay
        lda kind
        cmp #1
        jsr codebit
        lda kind
        bne @match
        asl ehist
        asl ehist
        lda ebyte
        sta t0
        lda #1
        sta t1                  ; the node
        lda ehist
        and #12
        beq @plain
        jsr back                ; the byte at the last offset back
        sta t2
@m      ldx #>mlit
        asl t2
        bcc @m0
        inx
@m0     stx pp+1
        ldy t1
        asl t0
        php
        jsr codebit
        plp
        rol t1
        bcs @end                ; (8 bits done)
        lda t1                  ; the bit against the match bit
        eor pp+1
        lsr a
        bcc @m
@plain  lda #>lit
        sta pp+1
@p      ldy t1
        asl t0
        php
        jsr codebit
        plp
        rol t1
        bcc @p
@end    jmp @done
@match  sec
        rol ehist
        lda ehist
        ora #$e0
        tay
        lda kind                ; an offset used before, or a new match
        lsr a
        jsr codebit
        lda kind
        lsr a
        bcs @old
        asl ehist               ; (kind 10)
        jsr matchlo
        jmp @off
@old    rol ehist               ; (kind 11: c = 1)
        lda ehist
        and #63
        ora #128
        tay
        lda kind                ; near byte or delta match (1), or repeat (3)
        eor #2
        cmp #2
        jsr codebit
        lda kind
        cmp #1
        beq @near
        lda tl                  ; a repeat: its length
        ldx #48
        ldy #128
        jsr codelen
        jmp @done
@near   dec ehist               ; (kind 01)
        dec ehist
        lda tl
        cmp #1
        bne @delta
        lda eoff
        ldx #8+3
        jsr slot
        jmp @off
@delta  lda #0                  ; a delta match: slot 0, a new match's length
        ldx #8+3                ; and offset, then the constant
        jsr slot
        lda #>small
        sta pp+1
        jsr matchlo
        jsr place               ; (the constant: this byte less the one there)
        lda ebyte
        sec
        sbc embyte
        sta t0
        lda #>dpage
        sta pp+1
        lda #1
        sta t1
@d      ldy t1
        asl t0
        php
        jsr codebit
        plp
        rol t1
        bcc @d
@off    lda eoff
        sta erl
        lda eoff+1
        sta erh
@done   lda epl
        clc
        adc tl
        sta epl
        bcc @e
        inc eph
@e      lda final
        beq @x
        ldx #2                  ; how far this byte is ahead of the stream read:
        lda obits               ; the position less 1, less 2 bytes and one for
        cmp #8                  ; every 8 shifts begun
        beq @f
        inx
@f      txa
        clc
        adc obytes
        sta t0
        lda obytes+1
        adc #0
        sta t1
        lda epl
        clc                     ; (and 1 more)
        sbc t0
        sta t0
        lda eph
        sbc t1
        bcc @x                  ; (behind it)
        sta t1
        lda exl
        cmp t0
        lda exh
        sbc t1
        bcs @x
        lda t0
        sta exl
        lda t1
        sta exh
@x      rts

; back: the byte at the last offset back (a); place: at eoff back (embyte)
back    lda epl
        sec
        sbc erl
        sta rreu
        lda eph
        sbc erh
        jmp getbyte
place   lda epl
        sec
        sbc eoff
        sta rreu
        lda eph
        sbc eoff+1
getbyte sta rreu+1
        lda #0
        sta rreu+2
        sta rc64+1
        lda #<embyte
        sta rc64
        lda #1
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda embyte
        rts

; ------------------------------------------------------------
; matchlo a new match's length (tl - 1), then its offset eoff by the
;         slot tree of the length's class
; codelen the length a: its bit length less 1 in unary from small + x,
;         then its mantissa in lmant's rows from y
; slot    4 bits (a) through offp's tree from node x
; ------------------------------------------------------------
matchlo ldx tl
        dex
        txa
        ldx #32
        ldy #0
        jsr codelen
        lda elen                ; the class: min(e, 2)
        cmp #2
        bcc @c
        lda #2
@c      ora #8
        pha
        lda eoff                ; the offset's bit length less 1, and the
        sta val                 ; bits after its first to the top of val
        lda eoff+1
        sta val+1
        ldx #16
@s      dex
        asl val
        rol val+1
        bcc @s
        stx ev
        pla
        tax
        lda ev
        jsr slot
        lda ev
        asl a
        asl a
        asl a
        ora #128
        sta row
        jmp mantc               ; (pp: offp)
codelen sty row
        sta val+1
        lda #0
        sta val
        stx t3
        ldx #8
@s      dex
        asl val+1
        bcc @s
        stx elen
        stx ev
        ldy t3
        txa
        beq @z
@u      sec
        jsr codebit
        iny
        dex
        bne @u
@z      clc
        jsr codebit
        lda #>lmant
        sta pp+1
        lda ev
        asl a
        asl a
        asl a
        ora row
        sta row
; mantc: ev bits from the top of val, inverted: the first 3 by the row's
;        contexts, the rest at even odds
mantc   lda #$fe
        sta t2
        ldx ev
        beq @x
@b      asl val
        rol val+1
        lda #0                  ; the bit inverted
        rol a
        eor #1
        sta t3
        lda t2
        cmp #$f8
        bcc @dir
        and #7
        ora row
        tay
        lda t3
        lsr a
        jsr codebit
        jmp @n
@dir    lda t3
        lsr a
        jsr direct
@n      lsr t3
        rol t2
        dex
        bne @b
@x      rts
slot    stx t1
        asl a
        asl a
        asl a
        asl a
        sta t0
        lda #>offp
        sta pp+1
        ldx #4
@b      ldy t1
        asl t0
        php
        jsr codebit
        plp
        rol t1
        dex
        bne @b
        rts
