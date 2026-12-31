; ------------------------------------------------------------
; mkavg   the probabilities the prices are made from: the coder's own
;         now, in the last pass averaged with where the first pass had
;         them at the next 1 KB (fetched to avg first)
; ------------------------------------------------------------
mkavg   lda final
        bne @two
        ldx #0
@c      lda prob0,x
        sta avg,x
        lda prob0+$100,x
        sta avg+$100,x
        lda prob0+$200,x
        sta avg+$200,x
        lda prob0+$300,x
        sta avg+$300,x
        lda prob0+$400,x
        sta avg+$400,x
        lda prob0+$500,x
        sta avg+$500,x
        lda prob0+$600,x
        sta avg+$600,x
        inx
        bne @c
        rts
@two    lda s+1                 ; the set after this 1 KB's
        lsr a
        lsr a
        clc
        adc #1
        jsr snapat
        lda #fetch
        sta rcmd
        bit $d020
        ldx #0
@m      lda prob0,x
        clc
        adc avg,x
        ror a
        sta avg,x
        lda prob0+$100,x
        clc
        adc avg+$100,x
        ror a
        sta avg+$100,x
        lda prob0+$200,x
        clc
        adc avg+$200,x
        ror a
        sta avg+$200,x
        lda prob0+$300,x
        clc
        adc avg+$300,x
        ror a
        sta avg+$300,x
        lda prob0+$400,x
        clc
        adc avg+$400,x
        ror a
        sta avg+$400,x
        lda prob0+$500,x
        clc
        adc avg+$500,x
        ror a
        sta avg+$500,x
        lda prob0+$600,x
        clc
        adc avg+$600,x
        ror a
        sta avg+$600,x
        inx
        bne @m
        rts

; snapat: the REU's registers for set a of the probabilities at avg
;         (7 pages each from $60000)
snapat  sta t0
        lda #0
        sta t1
        lda t0                  ; 7a = 8a - a
        asl a
        rol t1
        asl a
        rol t1
        asl a
        rol t1
        sec
        sbc t0
        tay
        lda t1
        sbc #0
        clc
        adc #6
        pha
        lda #<avg
        sta p0
        lda #>avg
        sta p0+1
        pla
        ldx #nprob
        jmp setreu

; ------------------------------------------------------------
; prices  every table the search takes its costs from, out of avg
;   uses: a, x, y, p0, p1, t0-t3, val
; ------------------------------------------------------------
prices  jsr mkavg
        ldx #15                 ; the token kinds, by the last two
@k      ldy asmall,x            ; isM
        lda cost0,y
        sta plt,x
        lda cost1,y
        sta t0
        txa                     ; isRep at $e1 + 2 * the kinds
        asl a
        ora #$e1
        tay
        lda asmall,y
        tay
        lda cost0,y
        clc
        adc t0
        sta pmt,x
        lda cost1,y
        clc
        adc t0
        sta t0
        txa                     ; isNear at 131 + 4 * the kinds
        asl a
        asl a
        ora #131
        tay
        lda asmall,y
        tay
        lda cost0,y
        clc
        adc t0
        sta prt,x
        lda cost1,y
        clc
        adc t0
        sta pnt,x
        dex
        bpl @k

        lda #0                  ; the literals' tree, then the deltas'
        sta litl+1
        sta lith+1
        sta dll+1
        sta dlh+1
        ldx #1
@l      ldy alit,x
        lda litl,x
        sta t0
        lda lith,x
        sta t1
        lda cost1,y
        sta t2
        lda cost0,y
        sta t3
        txa
        asl a
        tay
        bcs @l2
        lda t0
        adc t3
        sta litl,y
        lda t1
        adc #0
        sta lith,y
        lda t0
        clc
        adc t2
        sta litl+1,y
        lda t1
        adc #0
        sta lith+1,y
        inx
        bne @l                  ; (always)
@l2     clc
        lda t0
        adc t3
        sta litl+$100,y
        lda t1
        adc #0
        sta lith+$100,y
        lda t0
        clc
        adc t2
        sta litl+$101,y
        lda t1
        adc #0
        sta lith+$101,y
        inx
        bne @l
        ldx #1
@d      ldy adpage,x
        lda dll,x
        sta t0
        lda dlh,x
        sta t1
        lda cost1,y
        sta t2
        lda cost0,y
        sta t3
        txa
        asl a
        tay
        bcs @d2
        lda t0
        adc t3
        sta dll,y
        lda t1
        adc #0
        sta dlh,y
        lda t0
        clc
        adc t2
        sta dll+1,y
        lda t1
        adc #0
        sta dlh+1,y
        inx
        bne @d                  ; (always)
@d2     clc
        lda t0
        adc t3
        sta dll+$100,y
        lda t1
        adc #0
        sta dlh+$100,y
        lda t0
        clc
        adc t2
        sta dll+$101,y
        lda t1
        adc #0
        sta dlh+$101,y
        inx
        bne @d

        lda #0                  ; the four offset slot trees: nodes 8-95,
        sta slotc+8             ; their leaves at 128-191
        sta slotc+9
        sta slotc+10
        sta slotc+11
        ldx #8
@s      ldy aoffp,x
        lda slotc,x
        sta t0
        lda cost1,y
        sta t2
        lda cost0,y
        sta t3
        txa
        asl a
        tay
        lda t0
        clc
        adc t3
        sta slotc,y
        lda t0
        clc
        adc t2
        sta slotc+1,y
        inx                     ; 8-11, 16-23, 32-47, 64-95
        cpx #12
        bne @s1
        ldx #16
@s1     cpx #24
        bne @s2
        ldx #32
@s2     cpx #48
        bne @s3
        ldx #64
@s3     cpx #96
        bne @s

        lda #<aoffp             ; the mantissas: offsets, up to 15 bits
        ldx #>aoffp
        ldy #<omc
        jsr @mt
        lda #128
        ldx #16
        jsr mants
        lda #<almant            ; new matches' lengths, up to 7
        ldx #>almant
        ldy #<lmm
        jsr @mt
        lda #0
        ldx #8
        jsr mants
        lda #<almant            ; repeats' lengths
        ldx #>almant
        ldy #<lmr
        jsr @mt
        lda #128
        ldx #8
        jsr mants

        lda #>lenml             ; the lengths' whole prices
        ldx #<lmm
        ldy #32
        jsr lens
        lda #>lenrl
        ldx #<lmr
        ldy #48
        jmp lens
@mt     sta p0                  ; (p0: the probabilities, p1: the prices)
        stx p0+1
        sty p1
        lda #>omc
        sta p1+1
        rts

; ------------------------------------------------------------
; mants   mantissas' prices: rows of 8 probabilities from p0 + a, for
;         bit counts 0 to x - 1, to rows of 8 prices at p1: by the first
;         3 bits (fewer if there are fewer), the rest at a bit each
;   the first bit's context is 6 in the row, the second's 4 or 5 and the
;   third's 0-3, by the bits so far inverted
; ------------------------------------------------------------
mants   sta row                 ; the row of e = 0
        stx cnt
        ldy #0
        tya
        sta (p1),y              ; no bits: no price
        lda #1
        sta ev
@e      lda row
        clc
        adc #8
        sta row
        lda p1
        clc
        adc #8
        sta p1
        lda #0                  ; the bits past the third: 8 a bit
        ldx ev
        cpx #3
        bcc @r
        dex
        dex
        dex
        txa
        asl a
        asl a
        asl a
@r      sta t0
        lda row                 ; the first bit: 1 has the inverted bit 0
        ora #6
        tay
        lda (p0),y
        tay
        lda cost0,y             ; (a set bit is coded as 0)
        clc
        adc t0
        sta t2
        lda cost1,y
        clc
        adc t0
        sta t1
        lda ev
        cmp #1
        bne @b2
        ldy #0
        lda t1
        sta (p1),y
        iny
        lda t2
        sta (p1),y
        jmp @nx
@b2     lda row                 ; the second: context 4 after a 1, 5 after a 0
        ora #5
        tay
        lda (p0),y
        tay
        lda cost1,y
        clc
        adc t1
        sta mt4                 ; 00
        lda cost0,y
        clc
        adc t1
        sta mt4+1               ; 01
        lda row
        ora #4
        tay
        lda (p0),y
        tay
        lda cost1,y
        clc
        adc t2
        sta mt4+2               ; 10
        lda cost0,y
        clc
        adc t2
        sta mt4+3               ; 11
        lda ev
        cmp #2
        bne @b3
        ldy #3
@c2     lda mt4,y
        sta (p1),y
        dey
        bpl @c2
        jmp @nx
@b3     ldx #3                  ; the third: context 3 - the first two bits
@c3     txa
        eor #3
        ora row
        tay
        lda (p0),y
        sta t3
        txa
        asl a
        tay
        sty t1
        ldy t3
        lda cost1,y
        clc
        adc mt4,x
        pha
        lda cost0,y
        clc
        adc mt4,x
        ldy t1
        iny
        sta (p1),y
        dey
        pla
        sta (p1),y
        dex
        bpl @c3
@nx     inc ev
        lda ev
        cmp cnt
        beq @far1
        jmp @e
@far1
        rts
mt4     byte 0,0,0,0

; ------------------------------------------------------------
; lens    the prices of lengths 1 to 255 to page a (low bytes) and a + 1:
;         the unary of the bit length at small + y, the mantissas' prices
;         at omc's page + x
; ------------------------------------------------------------
lens    sta @lo+2
        sta @lo2+2
        clc
        adc #1
        sta @hi+2
        sta @hi2+2
        stx row
        sty cnt
        lda #0
        sta val                 ; the unary so far
        sta val+1
        sta ev
        ldx #1                  ; the length
@e      ldy cnt
        lda asmall,y
        tay
        lda cost0,y             ; the unary's end
        clc
        adc val
        sta t0
        lda val+1
        adc #0
        sta t1
        lda cost1,y             ; or one more
        clc
        adc val
        sta val
        bcc @v
        inc val+1
@v      inc cnt
        lda #1                  ; 2^(e - 3) lengths share a price (at least 1)
        sta t2
        ldy ev
        dey
        dey
        dey
        bmi @one
        beq @one
@dbl    asl t2
        dey
        bne @dbl
@one    ldy ev                  ; the prices: min(2^e, 8) of them
        lda @cnt,y
        sta t3
@g      ldy row
        lda omc,y
        inc row
        clc
        adc t0
        sta lim
        lda t1
        adc #0
        sta hi
        ldy t2
@w      lda lim
@lo     sta $ff00,x
        lda hi
@hi     sta $ff00,x
        inx
        beq @done
        dey
        bne @w
        dec t3
        bne @g
        lda row                 ; the next row of 8
        ora #7
        ldy ev
        cpy #3
        bcs @nr
        clc
        adc #1
        sta row
@nr     inc ev
        bne @e                  ; (always)
@done   ldx #0                  ; (length 0: never asked for)
        txa
@lo2    sta $ff00,x
@hi2    sta $ff00,x
        rts
@cnt    byte 1,2,4,8,8,8,8,8
