; ------------------------------------------------------------
; rdchunk the next chunk's sectors: up to 2,048, of them up to 200 of data
;         to bank 2 (dt, ds, lt, ls); the others are bits in map
;   a sector that is full of one byte (after its first) is a bit, if the
;   chunk has no other such pair of bytes yet (one pair for track 1, one for
;   the others). with unused blocks left out only those are bits
; ------------------------------------------------------------
rdchunk ldx #r_note             ; (what the last part left there)
        jsr wipe
        ldx #0
        txa
@z      sta map,x
        inx
        bne @z
        sta nd
        sta ccnt
        sta ccnt+1
        sta bpf
        sta bpf+1
        sta bpu
        sta bpu+1
        sta bpv
        sta bpv+1
        sta lasttr
        jsr frnew
        lda lba
        sta clba
        lda lba+1
        sta clba+1
        lda #<map
        sta @mpl+1
        lda #$80
        sta mpb
@s      lda lba                 ; the disk's end?
        cmp secs
        bne @m
        lda lba+1
        cmp secs+1
        bne @m
        lda #1
        sta last
        rts
@m      lda ccnt+1
        cmp #>2048
        beq @full
        lda wk
        cmp lasttr
        beq @sh
        sta lasttr
        jsr showtr
@sh     lda held
        beq @rd
        lda #0
        sta held
        beq @is                 ; (always)
@rd     lda leave
        beq @r1
        jsr unused
        bcs @bit
@r1     jsr rdsec
@is     jsr isblank
        bcs @bit
        lda nd
        cmp #maxdata
        beq @hold
        jsr keep
        jmp @n
@hold   inc held
@full   rts
@bit    lda mpb
        ldx @mpl+1
        ora map,x
@mpl    sta map
@n      lsr mpb
        bcc @n1
        ror mpb
        inc @mpl+1
@n1     inc ccnt
        bne @n2
        inc ccnt+1
@n2     inc lba
        bne @n3
        inc lba+1
@n3     inc wk+1                ; the walk
        lda wk
        ldx dkind
        jsr spt
        cmp wk+1
        bne @s2
        lda #0
        sta wk+1
        inc wk
@s2     jmp @s

; keep: secbuf is data sector nd
keep    ldx nd
        lda wk
        sta dt,x
        lda wk+1
        sta ds,x
        lda secbuf
        sta lt,x
        lda secbuf+1
        sta ls,x
        lda #<secbuf
        sta xc
        lda #>secbuf
        sta xc+1
        lda #0
        sta xr
        sta xl
        stx xr+1
        lda #2
        sta xr+2
        lda #1
        sta xl+1
        lda #stash
        jsr reu
        inc nd
        rts

; isblank: c set: secbuf is a blank sector, of the pattern (or the first)
isblank clc
        lda leave
        bne @x
        ldx #1
        lda secbuf+1
@l      cmp secbuf,x
        bne @no
        inx
        bne @l
        ldy wk                  ; (x: 0, or 1 on track 1)
        dey
        bne @p
        inx
@p      lda bpf,x
        bne @have
        inc bpf,x
        lda secbuf
        sta bpu,x
        lda secbuf+1
        sta bpv,x
        sec
        rts
@have   lda secbuf
        cmp bpu,x
        bne @no
        lda secbuf+1
        cmp bpv,x
        bne @no
        sec
        rts
@no     clc
@x      rts

; rdsec: the walk's sector to secbuf. unreadable (four tries): zeros
rdsec   lda isimg
        bne @img
        jsr frsec               ; (fread.asm, if the drive and the disk are
        bcc @x                  ; right)
        lda #4
        sta tries
@t      lda wk
        ldx wk+1
        jsr readsec
        bcc @x
        dec tries
        bne @t
        cmp #$30                ; not 20 to 29: no bad block, but no drive, no
        bcs @gone               ; disk, or one that was switched off and on
        ldy #0
@z      lda #0
@z1     sta secbuf,y
        iny
        bne @z1
        jsr clrchn
        inc nbad
        bne @x
        inc nbad+1
@x      rts
@gone   ldx #r_err+1
        jsr wipe
        ldx #r_err
        lda #<m_gone
        ldy #>m_gone
        jsr askat
@k      jsr getin
        cmp #3
        beq @stop
        cmp #13
        bne @k
        jsr ready
        bcs @gone
        jsr frnew
        jsr pgwork
        jsr showtr
        jmp rdsec
@stop   jsr motoff
        lda #<m_none
        ldy #>m_none
        jmp gomenu
@off    jsr motoff              ; (an image: there is no way back into the file)
        jmp nodrv
@img    jsr present
        bcs @off
        ldx #2
        jsr chkin
        bcs @off
        ldy #0
@l      jsr chrin
        sta secbuf,y
        jsr readst
        bne @e
        iny
        bne @l
        jmp clrchn
@e      cmp #$40                ; the file's end: this byte is its last, and
        bne @ez                 ; zeros for those there should be
        iny
        beq @e1                 ; (it was the sector's last too)
@ez     jsr @z
        jsr status              ; (the file's end, or the drive's trouble?)
        cmp #$30
        bcs @off
        rts
@e1     jmp clrchn

; unused: c set: the disk's block map has the walk's sector as free
unused  lda wk
        cmp ubtr
        beq @have
        sta ubtr
        jsr ubam
@have   lda ubok                ; (tracks the map says nothing of: used)
        beq @no
        lda wk+1
        lsr a
        lsr a
        lsr a
        clc
        adc ubat
        tax
        lda wk+1
        and #7
        ldy dkind
        cpy #k_nat              ; (a partition's bits run the other way)
        bne @o
        eor #7
@o      tay
        lda bambuf,x
        and bitt,y
        cmp #1
        rts
@no     clc
        rts
bitt    byte 1,2,4,8,16,32,64,128
; ubam: the part of the map for the walk's track: ubat, its place in bambuf
ubam    lda #1
        sta ubok
        ldy wk
        lda dkind
        beq @v41
        cmp #k_1581
        beq @v81
        bcs @nat
        cpy #36                 ; a 1571: the second side's is in 53, 0
        bcc @v41
        tya
        sbc #36
        sta ubat
        asl a
        adc ubat
        sta ubat
        lda #53
        ldx #0
        beq @get                ; (always)
@v41    cpy #36
        bcs @none
        tya
        asl a
        asl a
        ora #1
        sta ubat
        lda #18
        ldx #0
        beq @get                ; (always)
@v81    ldx #1
        dey
        cpy #40
        bcc @a
        inx
        tya
        sbc #40
        tay
@a      tya                     ; track * 6 + $11
        asl a
        sta ubat
        asl a
        adc ubat
        adc #$11
        sta ubat
        lda #40
        bne @get                ; (always)
@nat    tya                     ; 32 bytes a track, from 1, 2
        and #7
        lsr a
        ror a
        ror a
        ror a
        sta ubat
        tya
        lsr a
        lsr a
        lsr a
        clc
        adc #2
        tax
        lda #1
@get    cmp ubt
        bne @rd
        cpx ubs
        beq @x
@rd     sta ubt
        stx ubs
        lda #0                  ; (this may go to the buffer our code is in)
        sta frkrn
        lda #4
        sta tries
@t      lda ubt
        ldx ubs
        jsr readsec
        bcc @ok
        dec tries
        bne @t
        lda #0
        sta ubt
@none   lda #0
        sta ubok
@x      rts
@ok     ldx #0
@c      lda secbuf,x
        sta bambuf,x
        inx
        bne @c
        rts

; showtr: "reading track n" over itself
showtr  jsr motoff              ; (it may have been put on: motoff)
        lda #<b_read
        ldx #0
        jsr bar
        ldx #r_note
        jsr rowat
        lda #<m_read
        ldy #>m_read
        jsr print
        lda wk
        ldx #0
        jsr prdec
        lda #$20
        jmp chrout

; ------------------------------------------------------------
; order   ord: the data sectors along their links; where a link leaves the
;         chunk (or comes back), on from the lowest not taken
; ------------------------------------------------------------
order   ldx #0
        txa
@z      sta taken,x
        inx
        bne @z
        sta low
        sta cur
        tay
        lda nd
        beq @x
@n      ldx cur
        txa
        sta ord,y
        lda #1
        sta taken,x
        lda lt,x
        sta kt
        lda ls,x
        sta ks
        iny
        cpy nd
        beq @x
        ldx #0
@f      lda dt,x
        cmp kt
        bne @fn
        lda ds,x
        cmp ks
        beq @hit
@fn     inx
        cpx nd
        bne @f
@low    ldx low
@lw     lda taken,x
        beq @tk
        inx
        bne @lw                 ; (always)
@tk     stx low
        stx cur
        jmp @n
@hit    lda taken,x
        bne @low
        stx cur
        jmp @n
@x      rts

; ------------------------------------------------------------
; mkpay   the payload to bank 0: map, link tracks, link sectors, the rest of
;         each sector.  n: its length (16 or more)
; ------------------------------------------------------------
mkpay   lda #0
        sta n
        sta n+1
        lda ccnt                ; (ccnt + 7) / 8 bytes of map
        clc
        adc #7
        sta xl
        lda ccnt+1
        adc #0
        lsr a
        ror xl
        lsr a
        ror xl
        lsr a
        ror xl
        sta xl+1
        lda #<map
        ldy #>map
        jsr @put
        ldy #0
        lda nd
        beq @pad
@a      ldx ord,y
        lda lt,x
        sta pbuf,y
        iny
        cpy nd
        bne @a
        jsr @lnk
        ldy #0
@b      ldx ord,y
        lda ls,x
        sta pbuf,y
        iny
        cpy nd
        bne @b
        jsr @lnk
        lda #0
        sta cur
@s      ldx cur                 ; sector ord(cur), from its third byte
        lda ord,x
        sta xr+1
        lda #2
        sta xr
        sta xr+2
        lda #254
        sta xl
        lda #0
        sta xl+1
        lda #<pbuf
        sta xc
        lda #>pbuf
        sta xc+1
        lda #fetch
        jsr reu
        lda #<pbuf
        ldy #>pbuf
        jsr @put
        inc cur
        lda cur
        cmp nd
        bne @s
@pad    lda n+1
        bne @x
        lda #16
        sec
        sbc n
        bcc @x
        beq @x
        sta xl
        lda #0
        sta xl+1
        tax
@z      sta pbuf,x
        inx
        cpx #16
        bne @z
        lda #<pbuf
        ldy #>pbuf
        jmp @put
@x      rts
@lnk    lda nd
        sta xl
        lda #0
        sta xl+1
        lda #<pbuf
        ldy #>pbuf
; xl bytes at a/y to bank 0 at n
@put    sta xc
        sty xc+1
        lda n
        sta xr
        lda n+1
        sta xr+1
        lda #0
        sta xr+2
        lda #stash
        jsr reu
        lda n
        clc
        adc xl
        sta n
        lda n+1
        adc xl+1
        sta n+1
        rts

lasttr  byte 0
mpb     byte 0
tries   byte 0
ubtr    byte 0                  ; the track ubat is for, the sector in bambuf
ubt     byte 0
ubs     byte 0
ubat    byte 0
ubok    byte 0
cur     byte 0
low     byte 0
