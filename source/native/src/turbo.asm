; ------------------------------------------------------------
; the faster machines. findfast says which (turbo):
;   0 none (or one with no switch: it runs as it is)
;   1 the Ultimate's turbo registers    2 a SuperCPU
;   3 a C128 in C64 mode, 2 MHz         4 a Turbo Chameleon
;   5 a 65C02 card with a speed switch (Turbo Master CPU)
;   6 a MEGA65 or C65 in C64 mode
; fast and slow: top speed to pack, 1 MHz for the disk. unfast: as it was
; found. nofast: not 0, fast does nothing (the REU failed at top speed)
;   an REU command is always followed by an I/O read (a SuperCPU runs on
;   from its own memory until then). a C128 goes to 1 MHz for each: fast
;   turns every such pair of instructions into a call of dma2, slow back
;   4, 5 and 6 are written from their documentation: none has been run on.
;   a Flash 8 takes no REU. for the Turbo Process and the Swisscomp no
;   switch for software was found: they run as they are set
; ------------------------------------------------------------
findfast
        ldx #0
        stx turbo
        stx nofast
        lda #1
        byte $3a                ; (a 65C02 or 65816 counts a down; a 6510 does
        bne @nmos               ; nothing)
        clc
        byte $e2,$01            ; (a 65816 sets c, a 65C02 does nothing)
        bcc @c02
        lda $d0bc
        bmi @x0
        sta $d07e               ; a SuperCPU: every write to the C64's memory
        sta $d077               ; too: the REU reads it there
        sta $d07f
        ldx #2
        bne @x                  ; (always)
@c02    jmp findcard
@nmos   ldy $d0fe               ; a Chameleon answers there once $2a is written
        lda #$2a
        sta $d0fe
        lda $d0fe
        cmp #$ff
        beq @nocham
        lda $d0f3
        sta oldspd
        cpy #$ff                ; (its registers closed again if they were)
        bne @c
        sty $d0fe
@c      ldx #4
        bne @x                  ; (always)
@nocham lda $d031               ; $ff: no such register
        cmp #$ff
        beq @noult
        sta oldspd
        ldx #1
        bne @x                  ; (always)
@noult  lda $d030               ; bit 0 follows only on a C128
        eor #1
        tay
        sty $d030
        cpy $d030
        bne @x0
        ldx #3
@x      stx turbo
@x0
; slow: 1 MHz.  fast: top speed
slow    lda #0
        beq setspd              ; (always)
fast    lda nofast
        bne spx
        lda #1
setspd  sta spdv
        lda turbo
        beq spx
        asl a
        tax
        lda spdtab-1,x
        pha
        lda spdtab-2,x
        pha
        lda spdv                ; (z: slow)
spx     rts
spdtab  byte <sp_ult-1,>sp_ult-1,<sp_scpu-1,>sp_scpu-1,<sp_128-1,>sp_128-1
        byte <sp_cham-1,>sp_cham-1,<sp_card-1,>sp_card-1,<sp_65-1,>sp_65-1

sp_ult  beq @s
        lda #$0f
@s      sta $d031
        rts
sp_scpu beq @s
        sta $d07b
        rts
@s      sta $d07a
        rts
sp_cham beq @s
        lda #$80                ; (no limit; it still slows for the serial bus)
@s
; chamset: a to the Chameleon's turbo register
chamset ldy $d0fe
        pha
        lda #$2a
        sta $d0fe
        pla
        sta $d0f3
        cpy #$ff
        bne @o
        sty $d0fe
@o      rts
sp_card beq @s
        lda #$80                ; bit 7 of $00, whichever way round it is
@s      eor cardinv
        sta spdv
        lda $00
        and #$7f
        ora spdv
        sta $00
        rts
; a MEGA65 takes 65 and 64 written to $00 as its top speed and its normal
; one (and does not keep them there); a C65 has bit 6 of $d031, open after
; $a5 and $96 to $d02f
sp_65   ora #64
        ldy ismega
        beq @c65
        sta $00
        rts
@c65    lsr a                   ; (c: fast)
        lda #$a5
        sta $d02f
        lda #$96
        sta $d02f
        lda $d031
        and #$bf
        bcc @s
        ora #$40
@s      sta $d031
        sta $d02f               ; (closed again)
        rts
sp_128  bne @fast
        lda #0
        sta $d030
        lda $d011
        and #$7f
        ora #$10
        sta $d011
        lda dmaon
        beq @x
        lda #0
        sta dmaon
        ldy #5
@o      lda dmaplain,y
        sta dmabuf,y
        dey
        bpl @o
        jmp dmapatch
@fast   lda $d011               ; no picture at 2 MHz
        and #$6f
        sta $d011
        lda #1
        sta dmaon
        ldy #5
@p      lda dmacall,y
        sta dmabuf,y
        dey
        bpl @p
        jsr dmapatch
        lda #1
        sta $d030
@x      rts

; unfast: the speed the user had
unfast  ldx turbo
        lda oldspd
        dex
        bne @a
        sta $d031
@a      dex
        bne @b
        sta $d07b
@b      dex
        dex
        bne @c
        jmp chamset
@c      dex
        bne @x
        sta $00
@x      rts                     ; (a MEGA65 or C65: at its normal speed)

; ------------------------------------------------------------
; findcard  a 65C02 card: does bit 7 of $00 change its speed, and which
;           way (the sources disagree)? cardinv: 0, set is fast; $80, clear
;           is. both the same: no switch, $00 as it was
; ------------------------------------------------------------
findcard
        lda $00
        sta oldspd
        php
        sei
        lda #0                  ; a 65CE02 (C65, MEGA65) loads its z register
        byte $a3,$a3,$6b        ; and copies it to a; a 65C02 does nothing
        cmp #$a3
        bne @card
        lda #0
        byte $4b                ; (its z back to 0)
        ldx #0
        lda #65
        sta $00
        cmp $00                 ; kept like any other value: no MEGA65
        beq @c65
        inx
@c65    stx ismega
        txa
        bne @m
        lda oldspd
        sta $00
@m      ldx #6
        stx turbo
        jsr slow
        jsr meas
        stx t0
        jsr fast
        jsr meas
        stx t1
        plp
        ldx t1                  ; does it make a difference?
        lda t0
        jsr quicker
        bcs @no
        lda #0
        sta turbo
        beq @no                 ; (always)
@card   lda oldspd
        and #$7f
        sta $00
        jsr meas
        stx t0
        lda oldspd
        ora #$80
        sta $00
        jsr meas
        stx t1
        lda oldspd
        sta $00
        plp
        ldy #0                  ; which of the two is a turbo?
        ldx t1
        lda t0
        jsr quicker
        bcs @is
        ldy #$80
        ldx t0
        lda t1
        jsr quicker
        bcc @no
@is     sty cardinv
        lda #5
        sta turbo
@no     jmp slow
; quicker: c set if count x is half as many again as a, or more (keeps y)
quicker sta t2
        stx t3
        lsr a
        clc
        adc t2
        bcs @n
        cmp t3
        beq @y
        bcc @y
@n      clc
        rts
@y      sec
        rts
; meas: x = turns of a loop in lines 251 to 254 (18 or 19 at 1 MHz), 255
;       or more: 255
meas    ldx #0
        lda #250
@w      cmp $d012
        bne @w
@e      cmp $d012
        beq @e
@l      inx
        bne @m
        dex
@m      lda $d012
        cmp #255
        bne @l
        rts

; ------------------------------------------------------------
; reutest  the REU at the speed it is about to be used: a page out and
;          back and compared four times, with a difference and without
;   out: c set: it fails.   uses: a, x, y, t0, iob, a page of bank 5
; ------------------------------------------------------------
reutest lda #3
        sta t0
@r      jsr @fill
        jsr @reg
        lda #stash
        sta rcmd
        bit $d020
        ldx #0
@c      lda iob,x
        eor #$ff
        sta iob,x
        inx
        bne @c
        jsr @reg
        lda #fetch
        sta rcmd
        bit $d020
        ldx #0
@k      jsr @byte
        cmp iob,x
        bne @bad
        inx
        bne @k
        inc iob+200             ; a difference: found where it is
        jsr @reg
        lda rstat
        lda #verify
        sta rcmd
        bit $d020
        lda rstat
        and #$20
        beq @bad
        lda rc64
        sec
        sbc vadj
        cmp #200
        bne @bad
        dec iob+200             ; and none
        jsr @reg
        lda rstat
        lda #verify
        sta rcmd
        bit $d020
        lda rstat
        and #$20
        bne @bad
        dec t0
        bpl @r
        clc
        rts
@bad    sec
        rts
@fill   ldx #0
@f      jsr @byte
        sta iob,x
        inx
        bne @f
        rts
@byte   ldy t0                  ; (another pattern each round)
        txa
        eor @pat,y
        rts
@pat    byte $00,$5a,$ff,$93
@reg    lda #<iob
        sta p0
        lda #>iob
        sta p0+1
        lda #5
        ldy t0
        ldx #1
        jmp setreu

; dmapatch: the 6 bytes at dmabuf over every REU command (dmal, dmah)
dmapatch
        ldx #dma_n-1
@s      lda dmal,x
        sta p0
        lda dmah,x
        sta p0+1
        ldy #5
@b      lda dmabuf,y
        sta (p0),y
        dey
        bpl @b
        dex
        bpl @s
        rts
dma2    dec $d030
        byte $8d,$01,$df        ; (sta rcmd)
        inc $d030
        rts
dmaplain
        byte $8d,$01,$df,$2c,$20,$d0
dmacall byte $20,<dma2,>dma2,$ea,$ea,$ea
dmabuf  byte 0,0,0,0,0,0
dmaon   byte 0
turbo   byte 0
nofast  byte 0
spdv    byte 0
oldspd  byte 0
cardinv byte 0
ismega  byte 0
