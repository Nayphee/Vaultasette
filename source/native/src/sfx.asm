; ------------------------------------------------------------
; the start of every packed file: 10 SYS2061, a stub that moves the
; unpacker under the KERNAL and the stream up to where the program will
; end, and the unpacker (greygoo 1.3's at --speed 0 with delta matches).
; the packer fills in what differs from file to file (build.py finds the
; places). the work area is $e000-$e6ff, so a program can reach $cfff.
; ------------------------------------------------------------
ggzp    = $55
ggilen  = 18
ggwork  = $e000
*=$0801
        byte $0b,$08,$0a,$00,$9e,$32,$30,$36,$31,$00,$00,$00
        sei
        lda #$35                ; BASIC and the KERNAL out
        sta $01
        ldx #0                  ; the unpacker
@d      lda decat,x
        sta $e700,x
        lda decat+$100,x
        sta $e800,x
        lda decat+$200,x
        sta $e900,x
        inx
        bne @d
        lda $d031               ; the turbo register as it is
        sta ggturb+1
        lda $d020               ; the border as it is
        sta ggbord+1
sfcnt   ldy #f_cnt              ; the stream, from its top down
sfpag   ldx #f_pag
sfl     dey
sfsrc   lda f_src,y
sfdst   sta f_dst,y
        tya
        bne sfl
        dec sfsrc+2
        dec sfdst+2
        dex
        bne sfl
        jmp ggdec               ; (y = 0)
decat
