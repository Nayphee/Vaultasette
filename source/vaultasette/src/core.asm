; ------------------------------------------------------------
; core    the tape loader: an interrupt on every tape edge
;
; after SlopLoad's core (the same timer chain, pilot measurement and speed
; tracking), for one job: packed data with the screen off. no key, no pulse
; sets by block: a pulse of class k is k zeros and a one, class 5 five
; zeros. cia2 timer a ticks quanta of h cycles, timer b counts them down
; from 17.
;   cycles from the interrupt: 98 a pulse, 139 when it ends a byte, 153 at a
;   page's end (25 more when the speed moves a step); the shortest pulse is
;   168
; ------------------------------------------------------------
h_def   = 122           ; the quantum assumed until the pilot is measured
tbs     = 17

corego  jmp cinit

irq     sta irqa+1
        stx irqx+1
        sty irqy+1
        ldy #$11
        ldx $dd06               ; the quanta left
        lda $dc0d
        sty $dd0e               ; the quantum timer from 0: 8 cycles after the
        lda #$59                ; read (a pulse is (m + 2k)h + 8)
        sta $dd0f               ; count from 17 again
irqm    jmp pilot               ; pilot or dvote

; ---- a data pulse. its nominal length lies on the edge between two
; counts, so each pulse votes early or late: past 32 votes h moves by 1
dvote   lda #0
        clc
dptab   adc ptab+2,x
        sta dvote+1
        bvs adj
dpos    lda #0                  ; bits of the byte so far
        clc
dctab   adc ctab+2,x
        tay
        cmp #8
        bcs dfull
        lda bits,y
dbyte   ora #0
        sta dbyte+1
        iny
        sty dpos+1
irqa    lda #0
irqx    ldx #0
irqy    ldy #0
nmi     rti
adj     bmi @late               ; (the overflow turns the sign round)
        dec cal
        bne @set                ; (always)
@late   inc cal
@set    lda cal
        sta $dd04
        lda #0
        sta dvote+1
        beq dpos                ; (always)
dfull   cmp #16
        bcs dlast
dcomp   lda dbyte+1             ; a whole byte
dvec    jmp hbyte               ; hbyte, dpad, dstore or dcheck
dlast   cmp #24                 ; class 5: five zeros
        bcs dcomp
        lda npt-8,y
        sta dpos+1
        jmp irqa
dstore  ldx #$14                ; (under the i/o too)
        stx $01
dptr    sta $ffff
        inx
        stx $01
dsum    eor #0
        sta dsum+1
        lda nbt-8,y                ; the bits left over start the next
        sta dbyte+1
        lda npt-8,y
        sta dpos+1
        inc dptr+1
        bne irqa
        inc dptr+2
        dec dpages
        bne irqa
        lda #<dcheck
        sta dvec+1
        lda #>dcheck
        sta dvec+2
        jmp irqa

dpad    lda #<dstore            ; the byte before the data: thrown away
        sta dvec+1
        lda #>dstore
        sta dvec+2
dnext   lda nbt-8,y
        sta dbyte+1
        lda npt-8,y
        sta dpos+1
        jmp irqa

; the check byte. a tape stopped in the block, or a hole in it, leaves noise
; after it, and noise fits one time in 256. (SlopLoad 1.0-rc25.) but no pulse
; is longer than 14 quanta, and timer b, which each edge starts again, has run
; out after a longer one: bit 1 of $dd0d says so until it is read
dcheck  cmp dsum+1
        bne dbad
        lda $dd0d
        and #2
        bne dbad
        inc want
        bne @a
        inc want+1
@a      lda hbuf+6
        ora ev
        sta ev
        inc goods
        jmp prst
dbad    lda #1
        sta lerr
prst    lda #<pilot             ; look for a pilot
        sta irqm+1
        lda #>pilot
        sta irqm+2
        lda #0
        sta pcnt
        sta cal
        lda #h_def-1
        sta $dd04
        jmp irqa

; ---- the pilot: 4h + 8 cycles a pulse. 16, then 64 measured, over and
; over until the sync (10h + 8)
pilot   cpx #12
        bcc @not
        cpx #tbs
        bcs prst                ; a gap, or a glitch
        inc pcnt
        lda pcnt
        cmp #16
        beq @go
        cmp #80
        bne @x
        lda $dd0d               ; (timer b's flag cleared, for hbyte)
        lda $dc07               ; 256h + 512 cycles, counted down from $ff7f:
        eor #$ff                ; the high byte rounds
        sbc #3                  ; (c set) less 2, and 1 for the latch
        sta $dd04
        sta cal
        lda #16
        sta pcnt
@go     lda #$11
        sta $dc0f
@x      jmp irqa
@not    cpx #6
        bcc prst
        cpx #10
        bcs prst
        lda cal
        beq prst
        lda #<dvote             ; the sync: the header, in the m = 4 set
        sta irqm+1
        lda #>dvote
        sta irqm+2
        ldx #4
        jsr setm
        lda #<hbyte
        sta dvec+1
        lda #>hbyte
        sta dvec+2
        lda #0
        sta hidx
        sta dvote+1
        sta dpos+1
        sta dbyte+1
        jmp irqa

; setm: the tables for pulse set x (2 to 4)
setm    txa
        clc
        adc #<ptab
        sta dptab+1
        txa
        adc #<ctab
        sta dctab+1
        rts

; ---- a header byte
hbyte   ldx hidx
        sta hbuf,x
        inx
        stx hidx
        cpx #8
        beq @all
        jmp dnext
@all    lda #0
@c      eor hbuf-1,x
        dex
        bne @c
        cmp #$a5
        bne @no
        lda $dd0d               ; (a gap in it: its address may be any)
        and #2
        beq @good
@no     jmp prst                ; (not a header)
@good   lda anyd                ; the disk's block looked for: any id, any
        beq @n                  ; number, but its flag and its address. (what
        lda hbuf+6              ; is passed over has pilots and headers in it
        bpl @no                 ; that are none, and one in 256 has a right
        lda hbuf+3              ; sum)
        cmp #<dhdr
        bne @no
        lda hbuf+4
        cmp #>dhdr
        bne @no
        lda hbuf
        sta id
        lda hbuf+1
        sta want
        lda hbuf+2
        sta want+1
        lda #0
        sta anyd
@n      lda hbuf
        cmp id
        beq @id
        lda anyid
        beq @ig
@id     lda hbuf+1              ; the block wanted?
        cmp want
        bne @other
        lda hbuf+2
        cmp want+1
        bne @other
        lda hbuf+5              ; a damaged one that fits by chance is not to
        beq @miss               ; write over the loader, or round to page 0
        sta dpages
        clc
        adc hbuf+4
        bcs @miss
        lda hbuf+4
        cmp minpg
        bcc @miss
        sta dptr+2
        lda hbuf+3
        sta dptr+1
        lda #0
        sta dsum+1
        sta dpos+1
        sta dbyte+1
        sta dvote+1
        lda hbuf+6
        and #3
        clc
        adc #2
        tax
        jsr setm
        lda #<dpad
        sta dvec+1
        lda #>dpad
        sta dvec+2
        jmp irqa
@other  lda hbuf+1              ; a later one, by up to 1,023 (4 mb): one was
        sec                     ; missed. an earlier one is passed over, and
        sbc want                ; so is one from nowhere
        lda hbuf+2
        sbc want+1
        cmp #4
        bcs @ig
@miss   lda #1
        sta lerr
@ig     jmp prst

want    word 0                  ; the next block's number
id      byte 0                  ; the tape's id
anyid   byte 1                  ; not 0: any id will do (the restorer's block)
anyd    byte 0                  ; not 0: only the disk's block will do
minpg   byte $0c                ; no block loads below this page (the core's end; rgo: the restorer's)
ev      byte 0                  ; the flags of the blocks in, or-ed
goods   byte 0                  ; blocks in
lerr    byte 0                  ; not 0: a bad or missed block
cal     byte 0
pcnt    byte 0
hidx    byte 0
dpages  byte 0
hbuf    byte 0,0,0,0,0,0,0,0

; the tables. ctab, ptab: from m + the timer's count (17 less the quanta q),
; that is 17 - (q - m): the class (5 as 21), the vote. neither crosses a page
;       q - m: 17  16  15  14  13  12  11  10   9   8   7   6   5   4   3   2   1   0  -1  -2  -3  -4
ctab    byte  21, 21, 21, 21, 21, 21, 21, 21, 21,  4,  4,  3,  3,  2,  2,  1,  1,  0,  0,  0,  0,  0
ptab    byte   0,  0,  0,  0,  0,  0,  0,  4,$fc,  4,$fc,  4,$fc,  4,$fc,  4,$fc,  4,$fc,  0,  0,  0
; by the bit's place: the bit; then for a byte that is whole (8 on: a one ended
; the code, 24 on: five zeros) the next byte's bits so far (nb) and its
; place (np; at 21 to 23 five zeros that stay in this byte)
bits    byte $80,$40,$20,$10,$08,$04,$02,$01
nbt
        byte $80,$40,$20,$10,$08,$04,$02,$01
        byte 0,0,0,0,0,0,0,0
        byte 0,0,0,0,0,0,0,0
npt
        byte 1,2,3,4,5,6,7,8
        byte 0,0,0,0,0,5,6,7
        byte 0,1,2,3,4,5,6,7

; ------------------------------------------------------------
; tapeon  the interrupt on, the motor on, looking for a pilot (want, id and
;         anyd as they are).   uses: a
; tapeoff the motor and the interrupt off; the KERNAL still out
; ------------------------------------------------------------
tapeon  sei
        lda #$7f
        sta $dc0d
        sta $dd0d
        lda $dc0d
        lda $dd0d
        lda #0
        sta $dd05
        sta $dd07
        sta lerr
        sta $d01a
        lda #tbs
        sta $dd06
        lda #$7f
        sta $dc06
        lda #$ff
        sta $dc07
        lda #<irq
        sta $fffe
        lda #>irq
        sta $ffff
        lda #<nmi
        sta $fffa
        lda #>nmi
        sta $fffb
        lda #<pilot
        sta irqm+1
        lda #>pilot
        sta irqm+2
        lda #0
        sta pcnt
        sta cal
        lda #h_def-1
        sta $dd04
        lda #$90
        sta $dc0d
        lda #$15
        sta $01
        cli
        rts
tapeoff sei
        lda #$35
        sta $01
        lda #$7f
        sta $dc0d
        lda $dc0d
        rts

; ------------------------------------------------------------
; cinit   from stage 1: load the restorer and go to it
; ------------------------------------------------------------
cinit   ldx #$ff
        txs
        jsr tapeon
@w      lda dptr+1              ; a sign of life in the border
        sta $d020
        bit ev
        bvs @in
        lda lerr
        beq @w
        lda #2                  ; a bad block: red until it comes round again
        sta $d020
        lda #0
        sta lerr
@r      bit ev
        bvs @in
        lda irqm+1              ; (stripes again when a block is read)
        cmp #<pilot
        beq @r
        bne @w                  ; (always)
@in     lda #0
        sta rmode
        jmp rgo
coreend
