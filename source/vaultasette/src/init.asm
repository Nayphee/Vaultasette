; ------------------------------------------------------------
; init    what runs once, at the start: it lies behind the program, where
;         the packer's tables come later. findfast, findcard, reutest and
;         findreu come after it (dtbuild.py)
; ------------------------------------------------------------
init    sei
        lda #$36
        sta $01
        cld
        ldx #$ff
        txs
        lda #<blobin            ; the restorer out of the way (the packer's
        sta pt                  ; tables come where it was loaded)
        lda #>blobin
        sta pt+1
        lda #<blob
        sta xc
        lda #>blob
        sta xc+1
        jsr blobcp
        lda #<over
        sta xc
        lda #>over
        sta xc+1
        ldx #ovpg+frpg          ; (and the fast reader, at $ad00 behind it)
        jsr pagecp
        lda #<sideov            ; what reads a side's end back
        sta xc
        lda #>sideov
        sta xc+1
        ldx #vfpg
        jsr pagecp
        jsr rstkey
        cli
        jsr mkcrc
        lda #0
        sta $d020
        sta $d021
        sta reuok
        jsr findfast
        jsr findreu
        bcs @no
        jsr more
        jsr fast                ; the REU at top speed first
        jsr reutest
        bcc @ok
        jsr slow
        lda #1
        sta nofast
        jsr reutest
        bcs @no
@ok     inc reuok
        sei                     ; four times a C64's speed, or more: it has the
        jsr meas                ; time to look further back
        cli
        cpx #72
        bcc @no
        lda #255
        sta depth
@no     jsr slow
        sei                     ; not at 1 MHz even so (18 or 19)? a turbo set by
        jsr meas                ; hand: a tape is written by counting cycles
        cli
        cpx #28
        bcc @one
        inc byhand
        lda #0
        sta reuok
@one    lda $ba
        cmp #8
        bcc @v8
        cmp #31
        bcc @dv
@v8     lda #8
@dv     sta dev
        jmp menu

; more: over 512 KB? a byte to bank 8, another to bank 0 (bank 8 is that one
; in a smaller REU). if the first is still there a stream may go on into bank 8
more    lda #1
        sta xl
        lda #<t1
        sta xc
        ldx #0
        stx xl+1
        stx xc+1
        stx xr
        stx xr+1
        lda #$5a
        ldy #8
        jsr @st
        lda #0
        tay
        jsr @st
        lda #8
        sta xr+2
        lda #fetch
        jsr reu
        lda t1
        cmp #$5a
        bne @x
        inc reutop
@x      rts
@st     sta t1
        sty xr+2
        lda #stash
        jmp reu

; mkcrc: the crc's tables
mkcrc   ldx #0
@b      txa
        sta t1
        lda #0
        sta t0
        ldy #8
@s      asl t0
        rol t1
        bcc @n
        lda t0
        eor #$21
        sta t0
        lda t1
        eor #$10
        sta t1
@n      dey
        bne @s
        lda t0
        sta crcl,x
        lda t1
        sta crch,x
        inx
        bne @b
        rts
