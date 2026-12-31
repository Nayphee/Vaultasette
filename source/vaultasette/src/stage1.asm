; ------------------------------------------------------------
; stage1  the start of a self-extracting tape: a KERNAL file that takes
; over as LOAD ends (BASIC's idle vector $0302) and loads the core
;
; SlopLoad's stage 1 with this format's pulses (8 cycles more each, taken
; off by reading the count before the quantum timer restarts). it polls;
; the screen is off; bytes are 4 pulses of 2 bits, (4 + 2k)h + 8 cycles.
; RESTORE is locked out by a cia2 interrupt never read.
; s1lo to $0303 is the file's data; the rest rides in the header block
; after the name, in the tape buffer
; ------------------------------------------------------------
s1sr    = $02
s1chk   = $03
s1cal   = $04
s1h     = 122
*=s1lo
s1getb  lda #1
@pl     sta s1sr
        jsr s1getp
        lda s1sr
        asl a
        asl a
        ora s1dtab,x
        bcc @pl
        rts
; x = 11 less the quanta since the last edge
s1getp  lda #$10
@w      bit $dc0d
        beq @w
        ldx $dd06
        lda #$11
        sta $dd0e
        lda #$59
        sta $dd0f
        stx $d020
        rts
s1dtab  byte 3,3,3,2,2,1,1,0,0,0,0,0
s1low
*=$0300
        word $e38b
        word s1
*=$0351
s1      sei
        cld
        lda #<s1rti
        sta $0318
        lda #>s1rti
        sta $0319
        lda #$7f
        sta $dc0d
        sta $dd0d
        lda #$81                ; cia2's timer a: its first underflow holds the
        sta $dd0d               ; nmi line low
        lda #$0b
        sta $d011
        lda #0
        sta $dd05
        sta $dd07
        lda #11
        sta $dd06
        lda #$7f
        sta $dc06
        lda #$ff
        sta $dc07
        lda $01
        and #$1f                ; the motor on
        sta $01
s1again lda #>core
        sta s1dst+2
        lda #s1pages
        sta s1left
s1sync  lda #s1h-1
        sta $dd04
        ldy #0
        sty s1cal
@p      jsr s1getp
        cpx #7
        bcc @n0
        cpx #11
        bcs s1sync
        iny
        cpy #16
        bne @n1
        lda #$11
        sta $dc0f
@n1     cpy #80
        bne @p
        lda #$fc                ; 64 pulses: 256h + 512 cycles; less 2, and 1
        sec                     ; for the latch
        sbc $dc07
        sta $dd04
        sta s1cal
        bne @p                  ; (always)
@n0     cpx #3
        bcs s1sync
        lda s1cal
        beq s1sync
        ldy #0
        sty s1chk
s1ld    jsr s1getb
s1dst   sta core,y
        eor s1chk
        sta s1chk
        iny
        bne s1ld
        inc s1dst+2
        dec s1left
        bne s1ld
        jsr s1getb
        cmp s1chk
        bne s1bad
        jmp core
s1bad   lda #2                  ; red: rewind a little and press PLAY
        sta $d020
        bne s1again             ; (always)
s1rti   rti
s1left  byte 0
s1end
