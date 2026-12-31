gghook  lda ggout+1             ; the border, a step a page
        and #3
        tax
        lda gggrey,x
        sta $d020
        lda #$0f                ; the Ultimate 64's turbo register at its top speed
        sta $d031
        rts
gggrey  byte $0b,$0c,$0f,$0c
ggdone
ggturb  lda #$ff                ; (the stub: the turbo register as it was)
        sta $d031
ggbord  lda #$00                ; (the stub: the border as it was)
        sta $d020
        lda #0                  ; the zero page clear for BASIC
        ldx #ggzlen-(ggv-ggzp)
@z      sta ggv-1,x
        dex
        bne @z
        lda #<ggend             ; BASIC's end of program as a LOAD
        ldx #>ggend             ; leaves it
        sta $2d
        stx $2e
        sta $2f
        stx $30
        sta $31
        stx $32
        lda #$37
        jmp ggzp+12             ; (RAM that stays: sta $01, cli, jmp)
