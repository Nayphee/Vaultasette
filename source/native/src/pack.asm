; ------------------------------------------------------------
; pack    the program (n bytes, 16 or more, in the REU's bank 0) to a
;         stream in the REU at outbeg, total bytes; exl/exh: how far the
;         unpacker's output runs ahead of what it has read. calls
;         progress at every window
;   out: c clear; or c set and err
; ------------------------------------------------------------
pack    tsx
        stx packsp
        jsr tables
        lda #0
        sta err
        sta cbank
        sta rmask
        sta rctl
        jsr mkdiff
        lda #2
        sta dbank
        lda n                   ; pairs start at 0 to n - 2
        sec
        sbc #1
        sta p1
        lda n+1
        sbc #0
        sta p1+1
        jsr mkdist
        lda #1
        sta cbank
        lda #4
        sta dbank
        lda n                   ; and of differences at 0 to n - 3
        sec
        sbc #2
        sta p1
        lda n+1
        sbc #0
        sta p1+1
        jsr mkdist
        lda n+1                 ; the stream goes after the probabilities:
        lsr a                   ; $60000 + 7 pages * (n / 1024 + 2)
        lsr a
        clc
        adc #2
        jsr snapat
        lda rreu
        sta outbeg
        lda rreu+1
        sta outbeg+1
        lda rreu+2
        and #7
        sta outbeg+2
        lda #0
        sta final
        jsr pass
        inc final
        jsr pass
        jsr finish
        clc
        rts

; fail: out of pack with error a; crash: with one that cannot happen
crash   lda #1
fail    sta err
        ldx packsp
        txs
        sec
        rts
packsp  byte 0

; ------------------------------------------------------------
; pass    once through the program
; ------------------------------------------------------------
pass    lda #128
        ldx #0
        stx pp
@p      sta prob0,x
        sta prob0+$100,x
        sta prob0+$200,x
        sta prob0+$300,x
        sta prob0+$400,x
        sta prob0+$500,x
        sta prob0+$600,x
        inx
        bne @p
        stx ehist
        stx erh
        stx epl
        stx eph
        stx lwh
        stx lwm
        stx obyte
        stx ocarry
        stx ebit
        stx cached
        stx ffrun
        stx ffrun+1
        stx obytes
        stx obytes+1
        stx obufn
        stx exl
        stx exh
        stx kind                ; the first byte: a literal
        stx s
        stx s+1
        inx
        stx erl
        stx tl
        lda #8
        sta obits
        lda #$80
        sta rgh
        lda #$ff
        sta rgm
        lda outbeg
        sta outp
        lda outbeg+1
        sta outp+1
        lda outbeg+2
        sta outp+2
        lda #0
        sta rlen+1
        sta rreu
        jsr getbyte
        sta ebyte
        jsr codetok
        jmp @next
@w      jsr prices
        jsr window
        jsr commit
@next   lda epl
        sta s
        lda eph
        sta s+1
        lda final               ; the first pass keeps its probabilities for
        bne @k                  ; the second, every 1 KB
        lda s+1
        lsr a
        lsr a
        jsr snapput
@k      jsr progress
        lda s
        cmp n
        bne @w
        lda s+1
        cmp n+1
        bne @w
        lda final
        bne passx
        lda s+1
        lsr a
        lsr a
        clc
        adc #1
snapput jsr snapat
        lda #>prob0
        sta rc64+1
        lda #stash
        sta rcmd
        bit $d020
        lda #0
        sta rlen+1
passx   rts

; ------------------------------------------------------------
; commit  the window's cheapest way to its end, as tokens to the coder;
;         all but those that start in its last klook positions (the last
;         window: all)
;   uses: a, x, y, p0, npath, stopq, pathq, pathx
; ------------------------------------------------------------
commit  ldy wend
        ldx #0
        lda stcl,y
        sta lowl
        lda stch,y
        sta lowh
;%rest
        lda stcl+$100*{s},y
        cmp lowl
        lda stch+$100*{s},y
        sbc lowh
        bcs cw{s}
        lda stcl+$100*{s},y
        sta lowl
        lda stch+$100*{s},y
        sta lowh
        ldx #{s}
cw{s}
;%end
        lda #$ff                ; does it end the program?
        sta stopq
        lda s
        clc
        adc wend
        tay
        lda s+1
        adc #0
        cpy n
        bne @more
        cmp n+1
        beq @back
@more   lda wend
        sec
        sbc #klook
        sta stopq
@back   lda #0
        sta p0
        sta npath
        ldy wend
@b      sty q                   ; back along it: each token's end and slot
        txa
        ldx npath
        sta pathx,x
        tya
        sta pathq,x
        inc npath
        ldx npath
        lda pathx-1,x
        pha
        clc
        adc #>stnk
        sta p0+1
        lda (p0),y              ; the slot it came from
        lsr a
        lsr a
        lsr a
        lsr a
        tax
        pla
        clc
        adc #>sttl
        sta p0+1
        lda q
        sec
        sbc (p0),y
        tay
        bne @b
@f      dec npath               ; and forward
        ldx npath
        cpx #$ff
        beq @x
        lda pathx,x
        sta t3
        ldy pathq,x
        clc
        adc #>sttl
        sta p0+1
        lda (p0),y
        sta tl
        tya
        sec
        sbc tl                  ; where it starts
        cmp stopq
        bcs @x
        tax
        lda dwin,x
        sta ebyte
        lda t3
        clc
        adc #>stnk
        sta p0+1
        lda (p0),y
        and #3
        sta kind
        lda t3
        clc
        adc #>strl
        sta p0+1
        lda (p0),y
        sta eoff
        lda t3
        clc
        adc #>strh
        sta p0+1
        lda (p0),y
        sta eoff+1
        jsr codetok
        jmp @f
@x      rts

; ------------------------------------------------------------
; finish  the stream's end: total = the bytes the unpacker reads, and the
;         value in the final range with the most zeros at its end
; ------------------------------------------------------------
finish  ldx #2
        lda obits
        cmp #8
        beq @f
        inx
@f      txa
        clc
        adc obytes
        sta total
        lda obytes+1
        adc #0
        sta total+1
        jmp @t
@n      jsr shift
        asl rgm
        rol rgh
@t      lda rgh
        bpl @n
        lda lwm                 ; a low end of 0 is the best there is
        ora lwh
        beq @go
        lda lwm                 ; does 2^24 lie in the range?
        clc
        adc rgm
        tax
        lda lwh
        adc rgh
        bcc @h
        bne @c
        txa
        bne @c
@h      lda #$80                ; no: 2^23
        bne @s                  ; (always)
@c      inc obyte               ; yes: a carry
        lda #0
@s      sta lwh
        lda #0
        sta lwm
@go     lda obytes              ; out to total bytes
        cmp total
        lda obytes+1
        sbc total+1
        bcs @e
        jsr shift
        jmp @go
@e      lda #0
        sta ocarry
        jsr outheld
        lda obufn
        beq @x
        jsr outpage             ; (the last, part full)
@x      rts

; ------------------------------------------------------------
; tables  the prices and the steps of the probabilities
; ------------------------------------------------------------
tables  ldx #0
        txa
@z      sta obuf,x
        inx
        bne @z
        ldx #15
@y      sta dwinb,x             ; (nears looks here before the program's start too)
        dex
        bpl @y
        inx
@a      lda costs,x
        sta cost0,x
        txa                     ; cost1 of p = cost0 of 256 - p
        eor #$ff
        clc
        adc #1
        tay
        lda costs,y
        sta cost1,x
        txa                     ; after a 1: p - p / 16
        lsr a
        lsr a
        lsr a
        lsr a
        sta t0
        txa
        sec
        sbc t0
        sta up1,x
        tya                     ; after a 0: p + (256 - p) / 16
        lsr a
        lsr a
        lsr a
        lsr a
        sta t0
        txa
        clc
        adc t0
        sta up0,x
        inx
        bne @a
        rts
