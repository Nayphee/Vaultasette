; ------------------------------------------------------------
; vfy     a side's end read back, by the restorer: side.asm puts it in place with
;         this for its start (from $2c00: a tape that is only checked needs no
;         unpacker), and memory comes back as it was afterwards. nothing is
;         kept of what is read: each chunk has to be there, whole, its crc right
;   it knows the number of the first block it wants, and passes over what comes
;   before it. where the tape is silent the side has ended
;   vpar in: from which chunk; the one after the last; the side's first; chunk
;   0's first block; the tape's id; minutes to wind back.   out: 1 (0: not
;   read), the first chunk that is missing, the first one read
; ------------------------------------------------------------
        *=$2c00
vstart  sei
        cld
        ldx #$ff
        txs
        lda #$7f
        sta $dc0d
        lda #$35
        sta $01
        lda #<nmi
        sta $0318
        sta $fffa
        lda #>nmi
        sta $0319
        sta $fffb
        ldx #9
@p      lda vpar,x
        sta vfrom,x
        dex
        bpl @p
        lda #0
        sta stuck
        sta anyid
        sta anyd
        sta ready
        sta vst
        lda #$28                ; (dhdr's page)
        sta minpg
        lda #1
        sta paused
        lda vid
        sta id
        lda #2
        sta dh_mag+2
        lda vseqb               ; (chseq adds one: the disk's own block)
        sec
        sbc #1
        sta dhseq
        lda vseqb+1
        sbc #0
        sta dhseq+1
        lda #<vexit             ; RUN/STOP: not read
        sta byex+1
        lda #>vexit
        sta byex+2
        lda #<v_set
        sta askset+1
        lda #>v_set
        sta askset+3
        jsr mkcrc
        jsr cls
        lda #<m_title
        ldy #>m_title
        jsr print
        lda #<v_page
        ldy #>v_page
        jsr print
        lda vmin
        ora #$30
        sta v_wind+12           ; (in its text)
        jsr scron
        lda #<v_wind
        ldy #>v_wind
vtry    sta vmsg                ; from vfrom on, with the text a/y
        sty vmsg+1
        lda vfrom
        sta chunk
        ldx vfrom+1
        stx chunk+1
        ldy #0
        jsr vone
        lda vto
        ldx vto+1
        ldy #2
        jsr vnum
        jsr chseq
vask    lda vmsg
        ldy vmsg+1
        jsr askplay
        lda #16                 ; (it is wound back to a part, not to a leader:
        sta qtime+1             ; 40 seconds)
vgo     lda #0
        sta ev
        jsr loadon
vw      lda lerr
        bne verr
        jsr quiet
        bcs vsil
        lda dptr+1
        sta $d020
        lda ev
        and #f_chunk
        beq vw
        jsr pause
        lda #<m_check
        ldy #>m_check
        jsr print
        jsr sound
        bcs verr
        inc chunk
        bne @a
        inc chunk+1
@a      lda chunk
        ldx chunk+1
        ldy #4
        jsr vnum
        lda chunk
        cmp vto
        bne @on
        lda chunk+1
        cmp vto+1
        bne @on
        jmp vdone
@on     jsr chseq
        jmp vgo

; a part that came wrong, or one that was passed: again, or good enough
verr    jsr pause
        lda #2
        sta $d020
        lda #<v_bad
        ldy #>v_bad
        jsr vyn
        bcs vdone
        jsr back
        lda #<v_more
        sta vmsg
        lda #>v_more
        sta vmsg+1
        jmp vask
vdone   inc vst
        jmp vexit

; silence: the end, if something came. if not, from further back
vsil    jsr pause
        lda chunk
        cmp vfrom
        bne vdone
        lda chunk+1
        cmp vfrom+1
        bne vdone
        lda vfrom
        cmp vside
        bne @back
        lda vfrom+1
        cmp vside+1
        bne @back
        lda #<v_nil             ; (from its start on, and nothing at all)
        ldy #>v_nil
        jsr vyn
        bcs vdone
        jmp @say
@back   lda vfrom               ; twice as many: vfrom - (vto - vfrom)
        asl a
        tax
        lda vfrom+1
        rol a
        tay
        txa
        sec
        sbc vto
        sta vnew
        tya
        sbc vto+1
        sta vnew+1
        bcc @all
        lda vnew                ; no further than the side's first
        cmp vside
        lda vnew+1
        sbc vside+1
        bcs @set
@all    lda vside
        sta vnew
        lda vside+1
        sta vnew+1
@set    lda vnew
        sta vfrom
        lda vnew+1
        sta vfrom+1
@say    lda #<v_far
        ldy #>v_far
        jmp vtry

; vexit: what came of it, and the way back
vexit   sei
        lda #$35
        sta $01
        lda vst
        sta vpar
        ldx #1
@p      lda chunk,x
        sta vpar+1,x
        lda vfrom,x
        sta vpar+3,x
        dex
        bpl @p
        jmp gbk

; vyn: the text at a/y (the part's number in it), y or n.  c set: n
vyn     jsr print
        lda #<v_yn
        ldy #>v_yn
        jsr print
        lda chunk
        ldx chunk+1
        ldy #6
        jsr vone
@k      jsr getkey
        cmp #3
        bne @a
        jmp vexit
@a      cmp #$4e
        beq @n
        cmp #$59
        bne @k
        lda #0
        sta $d020
        jsr clrmsg
        clc
        rts
@n      sec
        rts

; vone: a/x and one more.  vnum: a/x (up to 999) at place y, three wide
vone    clc
        adc #1
        bcc vnum
        inx
vnum    sta t0
        stx t1
        lda vplace,y
        sta p0
        lda vplace+1,y
        sta p0+1
        ldx #$30
@h      lda t0
        cmp #100
        lda t1
        sbc #0
        bcc @d
        sta t1
        lda t0
        sbc #100
        sta t0
        bcs @c
        dec t1
@c      inx
        bne @h                  ; (always)
@d      ldy #0
        cpx #$30
        bne @w
        ldx #$20                ; (no leading noughts)
@w      txa
        sta (p0),y
        lda t0
        jsr dec2                ; (y is kept)
        cmp #$30
        bne @t
        lda (p0),y
        cmp #$20
        beq @t
        lda #$30
@t      iny
        sta (p0),y
        txa
        iny
        sta (p0),y
        rts
vplace  word $0400+8*40+9,$0400+8*40+16,$0400+10*40+9,$0400+17*40+6

vfrom   word 0                  ; (vpar's ten)
vto     word 0
vside   word 0
vseqb   word 0
vid     byte 0
vmin    byte 0
vst     byte 0
vnew    word 0
vmsg    word 0

v_page  at 1,30,"Read back",14r
        at 4,1,"What has come through on this side?{>38}",1
        at 5,1,"Its last parts are read back:{>38}",15
        at 8,1,"Parts",12
        at 8,13,"to"
        at 10,1,"Good to",12
        done
v_wind  at 17,1,"Wind back 5 minutes, or more.{>38}"
        done
v_more  at 17,1,"Wind back some more.{>38}"
        done
v_far   at 17,1,"Not heard. Wind back twice as far.{>38}"
        done
v_set   at 18,1,"The motor is free. Stop the tape{>38}"
        at 19,1,"there, then press SPACE.{>38}"
        at 23,1,"RUN/STOP: go on without this",12
        done
v_bad   at 17,1,"Part     did not come back right.{>38}"
        done
v_nil   at 17,1,"Part     and the rest: not heard.{>38}"
        done
v_yn    at 18,1,"Wind back, and read it once more?{>38}"
        at 19,1,"N: it goes on the next tape as well.{>38}"
        at 23,1,"Y/N{>38}",15
        done
vend
