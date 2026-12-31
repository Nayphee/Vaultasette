; ------------------------------------------------------------
; the tape. a chunk is first made into pulses, a byte each, in the REU's
; banks 1 to 5; then one loop plays them out at 1 MHz with nothing else on
;   a code is a place in ta, tb (the halves' delays) and wt (its length in
;   16 cycles): 18 a speed (sets m = 2, 3, 4 by classes 0 to 5), the
;   KERNAL's three after them. in the m = 4 set class 0 is the pilot (4h)
;   and class 3 the sync (10h)
; ------------------------------------------------------------

; ------------------------------------------------------------
; wrchunk the chunk to tape (all that comes before it, if it is the first).
;         where it does not fit the side any more the tape is turned over
;         first
; ------------------------------------------------------------
wrchunk jsr fast
        jsr mkchunk
        jsr slow
        jsr secsof              ; its seconds
        lda side
        beq @go
        lda sideu
        ora sideu+1
        beq @go                 ; (a side of its own)
        lda sideu
        clc
        adc psec
        sta t0
        lda sideu+1
        adc psec+1
        sta t1
        lda side                ; minutes * 60, less the block that ends a side
        sta t2
        lda #0
        ldy #60
        sta p0
        sta p0+1
@m      lda p0
        clc
        adc t2
        sta p0
        bcc @m1
        inc p0+1
@m1     dey
        bne @m
        lda p0
        sec
        sbc #4
        sta p0
        lda p0+1
        sbc #0
        sta p0+1
        lda p0
        cmp t0
        lda p0+1
        sbc t1
        bcs @go
        jsr chseq               ; no: "side's end". then it is read back, and the
        jsr ebeg                ; next one goes on with what did not come through
        jsr gaplead
        jsr sideblk
        jsr eend
        jsr play
        jmp turn
@go     jsr sktime

; play: what is in the REU, out; again if the tape is stopped on the way
play    ldx #r_note+1
        jsr wipe
        ldx #r_note
        jsr wipe
        lda #<m_write
        ldy #>m_write
        jsr print
        jsr secsof
        lda psec
        ldx psec+1
        jsr prmin
        jsr wtape
        php                     ; the side's seconds. (stopped on the way: it may
        lda sideu               ; not have been wound back)
        clc
        adc psec
        sta sideu
        lda sideu+1
        adc psec+1
        sta sideu+1
        plp
        bcs @s
        jmp used
@s      jsr pgdeck
        ldx #r_key              ; (RUN/STOP is no answer)
        jsr wipe
        ldx #8
        lda #<m_stopd
        ldy #>m_stopd
        jsr askat
        ldx #9
        lda #<m_full
        ldy #>m_full
        jsr askat
        jsr yesno
        beq @no
        jmp turn
@no     jsr pgdeck
        ldx #8
        lda #<m_again
        ldy #>m_again
        jsr askat
        jsr waitrec
        jsr pgwork
        jmp play

; secsof: psec = the seconds of what has been made (units: 4,096 cycles, 240
; a second)
secsof  lda units
        sta t0
        lda units+1
        sta t1
        lda #0
        sta psec
        sta psec+1
@l      inc psec
        bne @a
        inc psec+1
@a      lda t0
        sec
        sbc #240
        sta t0
        lda t1
        sbc #0
        sta t1
        bcs @l
        rts

; chseq: seq: the number of the chunk's first block (abi.asm's dh_mag)
chseq   lda cnum+1
        sta seq+1
        lda cnum
        ldx #4
@l      asl a
        rol seq+1
        dex
        bne @l
        clc
        adc seqb
        sta seq
        lda seq+1
        adc seqb+1
        sta seq+1
        rts
seqb    word 0                  ; chunk 0's

; ------------------------------------------------------------
; mkchunk the pulses of the chunk
; ------------------------------------------------------------
mkchunk jsr ebeg
        lda #0
        sta nshow
        sta nshow+1
        lda cnum
        ora cnum+1
        beq @first
        jsr chseq
        jmp @desc
@first  sta seq                 ; (0: all that comes before it)
        sta seq+1
        sta newside             ; (it has a long pilot of its own)
        lda selfx
        bne @self
        lda #f_disk+f_stop      ; a data tape: ten seconds of pilot, the disk's
        sta bf                  ; block
        jsr biglead
        jsr atspd
        jsr dhblk
        jmp @base
@self   jsr unblob
        jsr romfile
        jsr s1blk
        lda #<(blobw+blobimg+corepg*256)
        sta sa                  ; the restorer behind its core, 4 KB a block
        lda #>(blobw+blobimg+corepg*256)
        sta sa+1
        lda #$ff                ; (from the C64's memory)
        sta sa+2
        lda #0
        sta ba
        lda #$08+corepg
        sta ba+1
        lda #imgpg-corepg
        sta t4
@r      lda #0
        sta bln
        sta bf
        lda t4
        cmp #17
        bcc @r1
        lda #16
@r1     sta bln+1
        lda t4
        sec
        sbc bln+1
        sta t4
        jsr nolead
        jsr atspd
        jsr eblk
        lda t4
        bne @r
        lda #<over              ; and its start, which goes where it unpacks later
        sta sa
        lda #>over
        sta sa+1
        lda #$ff
        sta sa+2
        lda #0
        sta ba
        sta bln
        lda #>r_startup
        sta ba+1
        lda #ovpg
        sta bln+1
        lda #f_rest
        sta bf
        jsr nolead
        jsr atspd
        jsr eblk
        lda #f_disk+f_stop      ; (the tape stops: it looks for the drives)
        sta bf
        jsr nolead
        jsr atshow
        jsr dhblk
        lda #1                  ; the stream's first block while the screen is on
        sta nshow+1
@base   lda seq
        sta seqb
        lda seq+1
        sta seqb+1

@desc   lda #<desc              ; the descriptor
        sta sa
        lda #>desc
        sta sa+1
        lda #$ff
        sta sa+2
        lda #<r_desc
        sta ba
        lda #>r_desc
        sta ba+1
        lda #32
        sta bln
        lda #0
        sta bln+1
        sta bf
        lda nshow+1
        beq @d1
        ldx #4
        jsr gapx
        jsr atshow
        jmp @d2
@d1     jsr gaplead
        lda newside
        beq @d3
        jsr biglead
        lda #0
        sta newside
@d3     jsr atspd
@d2     jsr eblk
        lda sbeg                ; the stream: blocks of 4 KB or less, each to a
        sta sa                  ; page's end
        lda sbeg+1
        sta sa+1
        lda sbeg+2
        sta sa+2
        lda ds_at
        sta ba
        lda ds_at+1
        sta ba+1
        lda slenz
        sta sl
        lda slenz+1
        sta sl+1
        lda #0
        sta sdone
        sta sdone+1
        jsr nolead
@b      lda #0                  ; 4,096 less the place in the page
        sec
        sbc ba
        sta bln
        lda #16
        sbc #0
        sta bln+1
        lda #0
        sta bf
        lda bln
        cmp sl
        lda bln+1
        sbc sl+1
        bcc @more
        lda sl                  ; the last of it
        sta bln
        lda sl+1
        sta bln+1
        lda #f_stop+f_chunk
        ldx last
        beq @l1
        ora #f_last
@l1     sta bf
@more   lda sl
        sec
        sbc bln
        sta sl
        lda sl+1
        sbc bln+1
        sta sl+1
        lda sdone               ; still in the part for the screen?
        cmp nshow
        lda sdone+1
        sbc nshow+1
        bcs @norm
        jsr atshow
        lda sdone
        clc
        adc bln
        sta sdone
        lda sdone+1
        adc bln+1
        sta sdone+1
        lda sdone
        cmp nshow
        lda sdone+1
        sbc nshow+1
        bcc @w
        lda bf                  ; its end: a stop
        ora #f_stop
        sta bf
        jsr eblk
        lda sl
        ora sl+1
        beq @e
        jsr gaplead
        jmp @b
@norm   jsr atspd
@w      jsr eblk
        jsr nolead
        lda sl
        ora sl+1
        beq @bx2
        jmp @b
@bx2
@e      jmp eend

; dhblk: the disk's block, bf and the pilot set
dhblk   lda #<dhdr
        sta sa
        lda #>dhdr
        sta sa+1
        lda #$ff
        sta sa+2
        lda #<r_dhdr
        sta ba
        lda #>r_dhdr
        sta ba+1
        lda #64
        sta bln
        lda #0
        sta bln+1
        jmp eblk
; sideblk: nothing but "this side ends here"
sideblk lda #<map
        sta sa
        lda #>map
        sta sa+1
        lda #$ff
        sta sa+2
        lda #<r_secbuf
        sta ba
        lda #>r_secbuf
        sta ba+1
        lda #0
        sta bln
        lda #1
        sta bln+1
        lda #f_side+f_stop
        sta bf
        jsr atspd
        jmp eblk

; the pilot before the next block: none to speak of, two seconds, or ten.
; atspd, atshow: its speed
nolead  lda #<128
        sta ld
        lda #>128
        sta ld+1
        rts
gaplead ldx spd
gapx
        lda gapl,x
        sta ld
        lda gaph,x
        sta ld+1
        rts
biglead ldx spd
        lda bigl,x
        sta ld
        lda bigh,x
        sta ld+1
        rts
atspd   lda spb
        sta bs
        lda spm
        sta bm
        rts
atshow  lda #c_show
        sta bs
        lda #0
        sta bm
        rts

; ------------------------------------------------------------
; eblk    a block: ld pulses of pilot, sync, header, the data (bl bytes from
;         sa, to be loaded at ba; they end a page), check
;           bf: its flags   bs: its speed's codes   bm: its data's set
;         sa's third byte is the REU's bank, or $ff: the C64's memory
;         sa and ba are left behind the data
; ------------------------------------------------------------
eblk    ldx #5                  ; near the end of the room (bank 6 has the packer's
        ldy #$80                ; tables, and the stream): out with it first.
        lda stored              ; a chunk that did not pack needs neither, and it
        beq @rm                 ; may have a pulse a bit: it has to be made whole,
        ldx #7                  ; or it could not be told if the side has room
        ldy #$70                ; for it
@rm     cpx eptr+2
        bcc @out
        bne @ok
        cpy eptr+1
        beq @out
        bcs @ok
@out    jsr eend
        jsr slow
        jsr play
        jsr fast
        jsr ebeg
        jsr gaplead
@ok     jsr epilot
        lda ba+1                ; pages: to the end, less the first
        sta ebp
        lda ba
        clc
        adc bln
        lda ba+1
        adc bln+1
        sec
        sbc ebp
        sta hd+5
        lda tid
        sta hd
        lda seq
        sta hd+1
        lda seq+1
        sta hd+2
        lda ba
        sta hd+3
        lda ba+1
        sta hd+4
        lda bf
        ora bm
        sta hd+6
        lda #$a5
        ldx #6
@x      eor hd,x
        dex
        bpl @x
        sta hd+7
        lda #0
        sta hx
@h      ldx hx
        lda hd,x
        jsr ebyte8
        inc hx
        lda hx
        cmp #8
        bne @h
        jsr eflush
        lda bm                  ; the data's set: m * 6
        asl a
        sta ebp
        asl a
        adc ebp
        adc bs
        sta xcode
        lda #1
        jsr ebyte8
        lda bln
        sta xl
        lda bln+1
        sta xl+1
        lda sa
        sta xr
        lda sa+1
        sta xr+1
        lda sa+2
        sta xr+2
        lda #0
        sta echk
@p      jsr srcpg
        beq @done
        ldx #0
@b      stx hx
        lda pbuf,x
        tay
        eor echk
        sta echk
        tya
        jsr ebyte8
        ldx hx
        inx
        cpx pgn
        bne @b
        beq @p                  ; (always)
@done   lda echk
        jsr ebyte8
        jsr eflush
        lda xr
        sta sa
        lda xr+1
        sta sa+1
        lda ba
        clc
        adc bln
        sta ba
        lda ba+1
        adc bln+1
        sta ba+1
        lda sa+2
        cmp #$ff
        beq @s
        lda xr+2
        sta sa+2
@s      inc seq
        bne @r
        inc seq+1
@r      rts

; srcpg: as nextpg, from the C64's memory if the bank is $ff
srcpg   lda xr+2
        cmp #$ff
        beq @c64
        jmp nextpg
@c64    lda xl
        ora xl+1
        beq @x
        lda xr
        sta pt
        lda xr+1
        sta pt+1
        ldy #0
        ldx xl+1
        bne @w
        ldy xl
@w      sty pgn
        ldy #0
@l      lda (pt),y
        sta pbuf,y
        iny
        cpy pgn
        bne @l
        tya
        bne @part
        inc xr+1
        dec xl+1
        lda #1
        rts
@part   clc
        adc xr
        sta xr
        bcc @n
        inc xr+1
@n      lda #0
        sta xl
        lda #1
@x      rts

; epilot: ld pulses and the sync; the header's codes follow
epilot  lda bs
        clc
        adc #12
        sta xcode
        lda ld
        sta ec
        lda ld+1
        sta ec+1
@l      lda ec
        bne @a
        lda ec+1
        beq @s
        dec ec+1
@a      dec ec
        lda xcode
        jsr emit
        jmp @l
@s      lda xcode
        clc
        adc #3
        jsr emit
        lda #0
        sta xrun
        rts

; ebyte8: the byte in a, first its top bit: k zeros and a one: class k; five
;         zeros: class 5
ebyte8  sta xbyte
        lda #8
        sta ebc
@l      asl xbyte
        bcs @one
        ldx xrun
        inx
        stx xrun
        cpx #5
        bne @n
        txa
        clc
        adc xcode
        jsr emit
        lda #0
        sta xrun
        sta eopen                ; (nothing left over)
        beq @n2                 ; (always)
@one    lda xrun
        clc
        adc xcode
        jsr emit
        lda #0
        sta xrun
@n      lda #1
        sta eopen
@n2     dec ebc
        bne @l
        rts
; eflush: what is left over is ended with a one
eflush  lda eopen
        beq @x
        lda xrun
        clc
        adc xcode
        jsr emit
        lda #0
        sta xrun
        sta eopen
@x      rts

; emit: a pulse of code a.   uses: a, x, y
emit    ldy ey
        sta ebuf,y
        tax
        lda wt,x
        clc
        adc acc
        sta acc
        bcc @a
        inc units
        bne @a
        inc units+1
@a      inc ey
        beq eout
        rts
; eout: ebuf to the REU
eout    lda #<ebuf
        sta rc64
        lda #>ebuf
        sta rc64+1
        lda #0
        sta rctl
        sta rreu
        sta rlen
        lda eptr+1
        sta rreu+1
        lda eptr+2
        sta rreu+2
        lda #1
        sta rlen+1
        lda #stash
        sta rcmd
        bit $d020
        inc eptr+1
        bne @x
        inc eptr+2
@x      rts

; ebeg: from the start.  eend: some pilot for the tape to stop in, the end
ebeg    lda #0
        sta ey
        sta acc
        sta units
        sta units+1
        sta eptr
        sta eptr+1
        lda #1
        sta eptr+2
        rts
eend    lda #gapn
        sta ebc
        lda bs
        clc
        adc #12
        sta xcode
@o      lda #50
        sta ebp
@l      lda xcode
        jsr emit
        dec ebp
        bne @l
        dec ebc
        bne @o
        lda #$ff
        ldy ey
        sta ebuf,y
        jmp eout

; ------------------------------------------------------------
; unblob  the restorer from under the KERNAL to blobw (the packer is done)
; ------------------------------------------------------------
unblob  jsr upblob
        ldx #15                 ; the disk's name as the KERNAL file's
@b      lda dh_pnam,x
        cmp #$a0
        bne @bs
        lda #$20
@bs     sta blobw+5,x
        dex
        bpl @b
        rts
; upblob: the restorer from under the ROMs to blobw.  upback: the other way
;         (interrupts off, and it leaves them so)
upblob  lda #>blob
        ldx #>blobw
        sei
        jsr bothlo
        cli
        rts
upback  lda #>blobw
        ldx #>blob
bothlo  sta pt+1
        stx xc+1
        lda #<blob              ; (0, as blobw's)
        sta pt
        sta xc
; blobcp: the restorer from pt to xc, one of them under the ROMs and the I/O
;         (interrupts off)
blobcp  ldx #blobpg
pagecp  lda #$34                ; (x pages)
        sta $01
        ldy #0
@l      lda (pt),y
        sta (xc),y
        iny
        bne @l
        inc pt+1
        inc xc+1
        dex
        bne @l
        lda #$36
        sta $01
        rts

; ------------------------------------------------------------
; romfile the KERNAL's file: header and data twice each, as SAVE writes them
; ------------------------------------------------------------
romfile lda #c_rom
        ldx #<$6a00
        ldy #>$6a00
        jsr srun
        lda #<blobw
        ldx #>blobw
        ldy #192
        jsr rblk2
        ldx #<$1500
        ldy #>$1500
        lda #c_rom
        jsr srun
        lda #<(blobw+192)
        ldx #>(blobw+192)
        ldy #blobdat
        jmp rblk2
; rblk2: the block of y bytes at a/x, twice, 79 short pulses after each
rblk2   sta pt
        stx pt+1
        sty rn
        lda #$80
        jsr rblk
        lda #0
rblk    sta rsy
        ldx #9
@s      stx hx
        txa
        ora rsy
        jsr rbyte
        ldx hx
        dex
        bne @s
        stx echk
        stx hx
@d      ldy hx
        lda (pt),y
        pha
        eor echk
        sta echk
        pla
        jsr rbyte
        inc hx
        lda hx
        cmp rn
        bne @d
        lda echk
        jsr rbyte
        lda #c_rom+2
        jsr emit
        lda #c_rom
        jsr emit
        lda #c_rom
        ldx #79
        ldy #0
; srun: y/x pulses of code a
srun    sta xcode
        stx ec
        sty ec+1
@l      lda ec
        bne @a
        lda ec+1
        beq @x
        dec ec+1
@a      dec ec
        lda xcode
        jsr emit
        jmp @l
@x      rts
; rbyte: a byte: long, medium; its bits from the low one, a 1 medium short, a
;        0 short medium; odd parity
rbyte   sta xbyte
        lda #1
        sta par
        lda #c_rom+2
        jsr emit
        lda #c_rom+1
        jsr emit
        lda #8
        sta ebc
@l      lsr xbyte
        jsr @bit
        dec ebc
        bne @l
        lsr par
@bit    bcs @one
        lda #c_rom
        jsr emit
        lda #c_rom+1
        jmp emit
@one    lda par
        eor #1
        sta par
        lda #c_rom+1
        jsr emit
        lda #c_rom
        jmp emit

; s1blk: the core as stage 1 reads it: two bits a pulse, in the m = 4 set
s1blk   jsr atspd
        jsr gaplead
        jsr epilot
        lda #<(blobw+blobimg)
        sta pt
        lda #>(blobw+blobimg)
        sta pt+1
        lda #0
        sta echk
        lda #corepg
        sta rn
        lda #0
        sta hx
@l      ldy hx
        lda (pt),y
        pha
        eor echk
        sta echk
        pla
        jsr @byte
        inc hx
        bne @l
        inc pt+1
        dec rn
        bne @l
        lda echk
@byte   sta xbyte
        lda #4
        sta ebc
@b      lda #0
        asl xbyte
        rol a
        asl xbyte
        rol a
        adc xcode               ; (c clear)
        jsr emit
        dec ebc
        bne @b
        rts

; ------------------------------------------------------------
; wtape   the pulses from the REU's bank 1 on, to a code $ff.  c set: the
;         deck's key came up
;   a pulse is 68 + 5 (ta + tb) cycles: the line high, then low. one DMA of
;   a byte in each. nothing else runs: no picture, no interrupts, 1 MHz
; ------------------------------------------------------------
wtape   jsr border
        lda $d011
        sta w11
        and #$6f
        sta $d011
        sei
        lda #0
        sta $d020
        lda #$16                ; the motor on
        sta $01
        ldx #0                  ; a third of a second for it to run up
        ldy #0
@m      dex
        bne @m
        dey
        bne @m
        lda #<cd
        sta rc64
        lda #>cd
        sta rc64+1
        lda #0
        sta rreu
        sta rreu+1
        sta rlen+1
        lda #1
        sta rreu+2
        sta rlen
        lda #$80                ; (the C64's address stays)
        sta rctl
        lda #fetch
        sta rcmd
        bit $d020
        ldy cd
        lda ta,y
        sta w_d1+1
        lda tb,y
        sta nb
        lda #1
        sta rlen
        lda #fetch
        sta rcmd
        bit $d020
        jmp loop0
wend0   lda #$1e                ; the last pulse's end
        sta $01
        ldx #40
@e      dex
        bne @e
        clc
        bcc wdone               ; (always)
wstop   sec
wdone   lda #$36
        sta $01
        lda #0
        sta rctl
        lda w11
        and #$7f
        sta $d011
        lda $dc0d
        lda #1                  ; (the KERNAL's interrupt leaves the motor alone)
        sta $c0
        cli
        rts

psec    word 0
units   word 0
eptr    byte 0,0,0
nshow    word 0                  ; bytes of the first stream at the show's speed
sdone   word 0
sl      word 0
bf      byte 0
ba      word 0
bln      word 0
bs      byte 0
bm      byte 0
sa      byte 0,0,0
ld      word 0
ec      word 0
hd      byte 0,0,0,0,0,0,0,0
hx      byte 0
echk    byte 0
ebp     byte 0
ebc     byte 0
newside byte 0
par     byte 0
rn      byte 0
rsy     byte 0
eopen   byte 0
w11     byte 0
t4      byte 0

;%page
; the loop and its tables, in one page
loop0   lda #$1e                ; 2     the line high: a pulse begins
        sta $01                 ; 3
w_d1    ldx #0                  ; 5a+1
@a      dex
        bne @a
        lda #$16                ; 2     low
        sta $01                 ; 3     (6 + 5a since it went high)
        lda nb                  ; 3
        sta w_d2+1              ; 4
        ldy cd                  ; 3     the next pulse
        lda ta,y                ; 4
        sta w_d1+1              ; 4
        lda tb,y                ; 4
        sta nb                  ; 3
        lda #1                  ; 2     the one after it
        sta rlen                ; 4
        lda #fetch              ; 2
        sta rcmd                ; 4 + 1
        bit $d020               ; 4
        lda $01                 ; 3     the deck's key still down?
        and #$10                ; 2
        bne w_st                 ; 2
        nop                     ; 2
w_d2    ldx #0                  ; 5b+1
@b      dex
        bne @b
        cpy #$ff                ; 2
        bne loop0               ; 3     (62 + 5b)
        jmp wend0
w_st    jmp wstop
