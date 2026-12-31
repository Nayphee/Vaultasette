; ------------------------------------------------------------
; relax   a way to position y at cost cl and (a, c: its high byte and the
;         last addition's carry): kept if it is cheaper than the dearest
;         state there. kinds and origin nk, last offset rl/rh, length tl
; take    the same, once that is known. the same kinds and offset share a
;         slot (the cheaper stays); a new state takes the dearest's
;   keeps: x, y
; ------------------------------------------------------------
relax   bcs @cap
        cmp #$ff
        bne @k
@cap    lda #$ff                ; (costs stop at $feff: an empty slot's is $ffff)
        sta cl
        lda #$fe
@k      sta ch
        lda cl
        cmp worstl,y
        lda ch
        sbc worsth,y
        bcc take
        rts
take
;%each
        lda strl+$100*{s},y     ; (an empty slot's offset is 0: never the same)
        cmp rl
        bne tn{s}
        lda strh+$100*{s},y
        cmp rh
        bne tn{s}
        lda stnk+$100*{s},y
        eor nk
        and #15
        bne tn{s}
        lda cl
        cmp stcl+$100*{s},y
        lda ch
        sbc stch+$100*{s},y
        bcs tr{s}
        jmp put{s}
tr{s}   rts
tn{s}
;%end
        lda worstl,y            ; a new state: over the first of the dearest
        sta wl
        lda worsth,y
;%each
        cmp stch+$100*{s},y
        bne tm{s}
        lda stcl+$100*{s},y
        cmp wl
        bne tq{s}
        jmp put{s}
tq{s}   lda worsth,y
tm{s}
;%end
        jmp crash               ; (never: one of them is the dearest)
;%each
put{s}  lda cl
        sta stcl+$100*{s},y
        lda ch
        sta stch+$100*{s},y
        lda nk
        sta stnk+$100*{s},y
        lda rl
        sta strl+$100*{s},y
        lda rh
        sta strh+$100*{s},y
        lda tl
        sta sttl+$100*{s},y
        jmp reworst
;%end
reworst lda stcl,y              ; the dearest now
        sta wl
        lda stch,y
        sta wh
;%rest
        lda wl
        cmp stcl+$100*{s},y
        lda wh
        sbc stch+$100*{s},y
        bcs tw{s}
        lda stcl+$100*{s},y
        sta wl
        lda stch+$100*{s},y
        sta wh
tw{s}
;%end
        lda wl
        sta worstl,y
        lda wh
        sta worsth,y
        rts

; ------------------------------------------------------------
; window  the cheapest way from s to s + wend, as states. the coder's own
;         kinds and last offset (ehist, erl, erh) are where it starts
; ------------------------------------------------------------
window  lda n                   ; wend = min(255, n - s)
        sec
        sbc s
        tax
        lda n+1
        sbc s+1
        beq @w
        ldx #255
@w      stx wend
        lda #0                  ; the program from s - 16 (or from 0)
        sta rctl
        sta rreu+2
        lda s+1
        bne @far
        lda s
        cmp #16
        bcs @far
        lda #0
        sta rreu
        sta rreu+1
        sec
        sbc s                   ; to dwin - s, 256 + s bytes
        sta rc64
        ldx #>dwin
        beq @f1                 ; (never)
        lda s
        beq @f1
        dex
@f1     stx rc64+1
        lda s
        sta rlen
        jmp @f2
@far    lda s
        sec
        sbc #16
        sta rreu
        lda s+1
        sbc #0
        sta rreu+1
        lda #<dwinb
        sta rc64
        lda #>dwinb
        sta rc64+1
        lda #16
        sta rlen
@f2     lda #1
        sta rlen+1
        lda #fetch
        sta rcmd
        bit $d020
        lda #<fwin              ; and its differences
        sta rc64
        lda #>fwin
        sta rc64+1
        lda s
        sta rreu
        lda s+1
        sta rreu+1
        ldx #1
        stx rreu+2
        stx rlen+1
        dex
        stx rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda rstat               ; (clears it)
        ldy #0                  ; no states yet
        sty rlen+1
        ldx #0
@clr    lda #$ff
        sta worstl,y
        sta worsth,y
;%each
        sta stcl+$100*{s},y
        sta stch+$100*{s},y
;%end
        txa
;%each
        sta strl+$100*{s},y     ; (an offset of 0 matches none)
        sta strh+$100*{s},y
;%end
        iny
        beq @cd
        jmp @clr
@cd     sta stcl
        sta stch
        lda ehist
        and #15
        sta stnk
        lda erl
        sta strl
        lda erh
        sta strh
        lda #0
        sta q

winpos  lda q                   ; a position. every 32: the screen and the keys
        and #31
        bne @nt
        jsr tick
@nt     lda s
        clc
        adc q
        sta ip
        lda s+1
        adc #0
        sta ip+1
        lda wend
        sec
        sbc q
        sta mx
        ldy q
        lda dwin,y
        sta c0
        lda stcl,y              ; the cheapest state
        sta lowl
        lda stch,y
        sta lowh
;%rest
        lda stcl+$100*{s},y
        cmp lowl
        lda stch+$100*{s},y
        sbc lowh
        bcs lw{s}
        lda stcl+$100*{s},y
        sta lowl
        lda stch+$100*{s},y
        sta lowh
lw{s}
;%end
        ldx c0
        lda litl+$100,x
        sta pll
        lda lith+$100,x
        sta plh
        lda #$ff
        sta bnl
        sta bnh
        sta bml
        sta bmh
        lda #0
        sta mlok
;%each
        ldy q                   ; a state: near enough to the cheapest?
        lda stcl+$100*{s},y
        sta scl
        sec
        sbc lowl
        tax
        lda stch+$100*{s},y
        sta sch
        sbc lowh
        bne ls{s}
        cpx #kprune+1
        bcs ls{s}
        lda strl+$100*{s},y
        sta srl
        lda strh+$100*{s},y
        sta srh
        lda stnk+$100*{s},y
        ldx #$10*{s}
        jsr state
ls{s}
;%end
        jsr nears
        lda #2
        sta lo
        lda mx                  ; delta matches: matches of the differences,
        sec                     ; one byte longer
        sbc #1
        cmp #2
        bcc @nd
        sta maxl
        lda #1
        sta cbank
        lda #4
        sta dbank
        lda #<dhand
        ldx #>dhand
        ldy #>fwin
        jsr walk
        lda #2
        sta lo
@nd     lda mx
        cmp #2
        bcc @nm
        sta maxl
        lda #0
        sta cbank
        lda #2
        sta dbank
        lda #<mhand
        ldx #>mhand
        ldy #>dwin
        jsr walk
@nm     inc q
        lda q
        cmp wend
        beq @end
        jmp winpos
@end    rts

; ------------------------------------------------------------
; state   what can follow a state (scl/sch, srl/srh, a: its kinds, x: its
;         slot * 16) by a literal or a repeat; and it may be the cheapest
;         start of the tokens that forget the last offset
; ------------------------------------------------------------
state   and #15
        sta sh
        stx t0
        and #3
        asl a
        asl a
        ora t0
        sta nkb
        lda ip                  ; the byte at the last offset back
        sec
        sbc srl
        sta jl
        sta rreu
        lda ip+1
        sbc srh
        sta jh
        sta rreu+1
        lda #0
        sta rreu+2
        sta rc64+1
        lda #<mb
        sta rc64
        lda #1
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda srl                 ; literals and repeats keep the last offset
        sta rl
        lda srh
        sta rh
        ldx sh                  ; a literal
        lda scl
        clc
        adc plt,x
        sta bl
        lda sch
        adc #0
        sta bh                  ; (at most $ff5d: a state's cost is at most $feff)
        lda sh
        and #3
        bne @m
        lda bl                  ; after a literal: plain
        clc
        adc pll
        sta cl
        lda bh
        adc plh
        jmp @lit
@m      lda mlok                ; else after the match byte
        beq @mk
        lda mb
        cmp mlb
        beq @mh
@mk     jsr mlprice
@mh     lda bl
        clc
        adc mll
        sta cl
        lda bh
        adc mlh
@lit    ldx nkb
        stx nk
        ldx #1
        stx tl
        ldy q
        iny
        jsr relax

        lda mb                  ; a repeat?
        cmp c0
        beq @rp
        jmp @nr
@rp     ldx mx                  ; its longest: compared by the REU
        dex
        beq @l1
        stx rlen
        lda jl
        clc
        adc #1
        sta rreu
        lda jh
        adc #0
        sta rreu+1
        lda #0
        sta rreu+2
        ldx q
        inx
        stx rc64
        lda #>dwin
        sta rc64+1
        lda #verify
        sta rcmd
        bit $d020
        lda rstat
        and #$20
        beq @l1
        lda rc64                ; (vadj past the first difference)
        sec
        sbc vadj
        sec
        sbc q
        jmp @l2
@l1     lda mx
@l2     sta hi
        ldx sh
        lda scl
        clc
        adc prt,x
        sta bl
        lda sch
        adc #0
        sta bh
        lda nkb
        ora #3
        sta nk
        lda hi                  ; lengths 1 to 16 and the longest
        cmp #kdense
        bcc @d
        lda #kdense
@d      sta lim
        ldx #1
@run    txa
        clc
        adc q
        tay
@r      lda lenrl,x
        clc
        adc bl
        sta cl
        lda lenrh,x
        adc bh
        bcs @rc
        cmp #$ff
        beq @rc
        sta ch
        lda cl
        cmp worstl,y
        lda ch
        sbc worsth,y
        bcs @rn
        stx tl
        jsr take
@rn     cpx lim
        inx
        iny
        bcc @r
        ldx hi
        cpx lim
        beq @nr
        stx lim
        bne @run                ; (always)
@rc     stx tl
        sec
        jsr relax
        jmp @rn

@nr     ldx sh                  ; the cheapest start of a near byte
        lda scl
        clc
        adc pnt,x
        sta t0
        lda sch
        adc #0
        tay
        lda t0
        cmp bnl
        tya
        sbc bnh
        bcs @n2
        lda t0
        sta bnl
        sty bnh
        lda nkb
        ora #1
        sta bnk
@n2     lda scl                 ; and of a new match
        clc
        adc pmt,x
        sta t0
        lda sch
        adc #0
        tay
        lda t0
        cmp bml
        tya
        sbc bmh
        bcs @x
        lda t0
        sta bml
        sty bmh
        lda nkb
        ora #2
        sta bmk
@x      rts

; ------------------------------------------------------------
; mlprice the byte's price after the match byte mb: bit by bit through
;         the matched tree while they agree, the rest as a plain literal
;   out: mll, mlh; mlb = mb, mlok set
; ------------------------------------------------------------
mlprice lda mb
        sta mlb
        sta t2
        lda c0
        sta t1
        lda #0
        sta mll
        sta mlh
        ldx #1                  ; the node
        stx mlok
@l      asl t2
        bcs @m1
        ldy amlit,x             ; the match bit is 0
        asl t1
        bcs @d1
        lda cost0,y
        jsr @add
        txa
        asl a
        tax
        bcc @l
        rts                     ; (all 8 agree)
@m1     ldy amlit+$100,x        ; the match bit is 1
        asl t1
        bcc @d0
        lda cost1,y
        jsr @add
        txa
        sec
        rol a
        tax
        bcc @l
        rts
@d1     lda cost1,y             ; they part with a 1
        jsr @add
        txa
        sec
        rol a
        jmp @rest
@d0     lda cost0,y             ; with a 0
        jsr @add
        txa
        asl a
@rest   bcs @x                  ; (at the last bit: nothing more)
        tax                     ; the rest: the plain price less the
        lda mll                 ; price up to this node
        clc
        adc pll
        tay
        lda mlh
        adc plh
        sta mlh
        tya
        sec
        sbc litl,x
        sta mll
        lda mlh
        sbc lith,x
        sta mlh
@x      rts
@add    clc
        adc mll
        sta mll
        bcc @a
        inc mlh
@a      rts

; ------------------------------------------------------------
; nears   near bytes: the byte here is also 1 to 15 back
; ------------------------------------------------------------
nears   lda bnk
        sta nk
        ldx #1
        stx tl
        dex
        stx rh
        ldx q
        lda c0
;%near
        cmp dwin-{o},x
        bne nb{o}
        ldy #{o}
        jsr near
nb{o}
;%end
        rts
near    sty rl                  ; (offset y)
        lda ip+1                ; not from before the program
        bne @ok
        cpy ip
        beq @ok
        bcs @x
@ok     lda bnl
        clc
        adc slotc+176,y
        sta cl
        ldy q
        iny
        lda bnh
        adc #0
        jsr relax
@x      ldx q
        lda c0
        rts

; ------------------------------------------------------------
; walk    the matches at ip worth having: along the chain of places with
;         the same two bytes, nearest first, each longer than the last.
;         jsr a/x (low, high) for each: jl/jh its place, best its length,
;         ol/oh its offset
;   in: y = the window's page, cbank, dbank, maxl (2 or more)
; ------------------------------------------------------------
walk    sta @hand+1
        stx @hand+2
        sty @win+1
        lda ip
        sta jl
        lda ip+1
        sta jh
        lda #1
        sta best
        lda #kchain
        sta left
@step   lda jl                  ; the distance to the one before
        asl a
        sta rreu
        lda jh
        rol a
        sta rreu+1
        lda dbank
        adc #0
        sta rreu+2
        lda #<dist
        sta rc64
        lda #0
        sta rc64+1
        lda #2
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda dist
        ora dist+1
        beq @done
        lda jl
        sec
        sbc dist
        sta jl
        lda jh
        sbc dist+1
        sta jh
        ldx maxl                ; the first two bytes are the same: the rest
        dex
        dex
        beq @full
        stx rlen
        lda jl
        clc
        adc #2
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
        lda rc64
        sec
        sbc vadj
        sec
        sbc q
        jmp @len
@full   lda maxl
@len    cmp best
        beq @next
        bcc @next
        sta best
        lda ip
        sec
        sbc jl
        sta ol
        lda ip+1
        sbc jh
        sta oh
@hand   jsr mhand
        lda best
        cmp maxl
        bcs @done
@next   dec left
        beq @far2
        jmp @step
@far2
@done   rts

; ------------------------------------------------------------
; mhand   a new match (from walk): every length not covered yet
; dhand   a delta match: a match of the differences, so one byte longer
; ------------------------------------------------------------
mhand   lda best
        sta hi
        lda bmk
        sta nk
        lda bml
        ldx bmh
        jsr spread
        ldx hi
        inx
        stx lo
        rts
dhand   lda jl                  ; the constant added: 0 is a plain match
        sta rreu
        lda jh
        sta rreu+1
        lda #0
        sta rreu+2
        sta rc64+1
        lda #<t1
        sta rc64
        lda #1
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        lda c0
        sec
        sbc t1
        beq @x
        tay
        ldx best
        inx
        stx hi
        lda bnk
        sta nk
        lda bnl                 ; the near byte's slot 0, then its tree
        clc
        adc slotc+176
        sta t1
        lda bnh
        adc #0
        tax
        lda t1
        clc
        adc dll+$100,y
        sta t1
        txa
        adc dlh+$100,y
        tax
        lda t1
        jsr spread
        ldx hi
        inx
        stx lo
@x      rts

; ------------------------------------------------------------
; spread  a match's lengths lo to hi (up to 16 all of them, then the
;         longest) from cost a/x (low, high), with offset ol/oh
; ------------------------------------------------------------
spread  sta b0l
        stx b0h
        lda ol
        sta rl
        ldx oh
        stx rh
        bne @hi
        cmp #8
        bcs @lo
        tax
        ldy @oi,x               ; offsets 1-7: fewer than 3 bits
        lda @oe,x
        tax
        jmp @pr
@lo     ldx #8                  ; the offset's bit length less 1
@s1     dex
        asl a
        bcc @s1
        bcs @t                  ; (always)
@hi     sta t0
        txa
        ldx #16
@s2     dex
        asl t0
        rol a
        bcc @s2
@t      lsr a                   ; and the 3 bits after its first
        lsr a
        lsr a
        lsr a
        lsr a
        sta t0
        txa
        asl a
        asl a
        asl a
        ora t0
        tay
@pr     lda omc,y               ; the mantissa's price
        clc
        adc b0l
        sta t0
        lda b0h
        adc #0
        sta t1
        lda t0                  ; the slot's, by the length's class
        clc
        adc slotc+128,x
        sta b0l
        lda t1
        adc #0
        sta b0h
        lda t0
        clc
        adc slotc+144,x
        sta b1l
        lda t1
        adc #0
        sta b1h
        lda t0
        clc
        adc slotc+160,x
        sta b2l
        lda t1
        adc #0
        sta b2h
        ldx lo
        cpx #3
        bcs @c1
        lda b0l                 ; length 2
        ldy b0h
        stx lim
        jsr seg
        ldx #3
@c1     cpx #5
        bcs @c2
        cpx hi                  ; 3 and 4
        beq @c1a
        bcs @x
@c1a    lda #4
        cmp hi
        bcc @c1b
        lda hi
@c1b    sta lim
        lda b1l
        ldy b1h
        jsr seg
        ldx #5
@c2     cpx hi                  ; 5 on
        beq @c2a
        bcs @x
@c2a    cpx #kdense+1
        bcs @long
        lda #kdense
        cmp hi
        bcc @c2b
        lda hi
@c2b    sta lim
        lda b2l
        ldy b2h
        jsr seg
        lda lim
        cmp hi
        beq @x
@long   ldx hi
        stx lim
        lda b2l
        ldy b2h
        jmp seg
@x      rts
@oi     byte 0,0,8,9,16,17,18,19
@oe     byte 0,0,1,1,2,2,2,2

; seg: lengths x to lim at a/y (low, high) and each length's price
seg     sta bl
        sty bh
        txa
        clc
        adc q
        tay
@l      lda lenml-1,x
        clc
        adc bl
        sta cl
        lda lenmh-1,x
        adc bh
        bcs @c
        cmp #$ff
        beq @c
        sta ch
        lda cl
        cmp worstl,y
        lda ch
        sbc worsth,y
        bcs @n
        stx tl
        jsr take
@n      cpx lim
        inx
        iny
        bcc @l
        rts
@c      stx tl
        sec
        jsr relax
        jmp @n
