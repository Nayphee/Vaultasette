; ------------------------------------------------------------
; greygoo's packer: what the user sees, and the disk
; ------------------------------------------------------------
chrin   = $ffcf
chrout  = $ffd2
setlfs  = $ffba
setnam  = $ffbd
open    = $ffc0
close   = $ffc3
chkin   = $ffc6
chkout  = $ffc9
clrchn  = $ffcc
readst  = $ffb7
clall   = $ffe7

start   lda $01                 ; BASIC out: the states are under it
        sta old01
        ldx #$8e                ; BASIC's zero page comes back at the end
@z      lda $02-1,x
        sta oldzp-1,x
        dex
        bne @z
        tsx
        stx oldsp
        lda #$36
        sta $01
        cld
        lda #0
        sta $d020
        sta $d021
        lda #<m_hello
        ldy #>m_hello
        jsr print
        jsr findfast
        jsr findreu
        bcc @reu
        jsr print
        jmp quit
@reu    ldx turbo
        beq @ask
        lda #<m_turbo
        ldy #>m_turbo
        jsr print
        lda turbo
        asl a
        tax
        lda turbos-2,x
        ldy turbos-1,x
        jsr print

@ask    lda #<m_drive           ; the drive: the last one used, or 8
        ldy #>m_drive
        jsr print
        lda $ba
        cmp #8
        bcc @d8
        cmp #31
        bcc @dv
@d8     lda #8
@dv     sta device
        ldx #0
        jsr prdec
        lda #<m_drv2
        ldy #>m_drv2
        jsr print
        jsr input
        lda inlen
        beq @src
        jsr getdec
        bcs @ask
        lda val+1
        bne @ask
        lda val
        cmp #8
        bcc @ask
        cmp #31
        bcs @ask
        sta device
@src    lda #<m_src             ; the program
        ldy #>m_src
        jsr print
        jsr input
        lda inlen
        beq @src
        jsr toname
        jsr readprg
        bcc @have
        jsr print
        jmp @ask
@have   jsr sysaddr             ; where it starts
        bcc @go
@addr   lda #<m_addr
        ldy #>m_addr
        jsr print
        jsr input
        jsr getdec
        bcs @addr
        lda val
        sta entry
        lda val+1
        sta entry+1
@go     lda #<m_dst             ; the packed file
        ldy #>m_dst
        jsr print
        jsr input
        lda inlen
        beq @go
        jsr toname
        lda #<m_size
        ldy #>m_size
        jsr print
        lda n
        ldx n+1
        jsr prdec
        lda #<m_from
        ldy #>m_from
        jsr print
        lda entry
        ldx entry+1
        jsr prdec
        lda #13
        jsr chrout
        lda #0                  ; the clock from 0
        sei
        sta $a0
        sta $a1
        sta $a2
        cli
        jsr fast                ; the REU at that speed first
        jsr reutest
        bcc @pk
        jsr slow                ; if it fails: at 1 MHz
        jsr reutest
        bcs @noreu
        lda #1
        sta nofast
        lda #<m_slow
        ldy #>m_slow
        jsr print
        jmp @pk
@noreu  lda #<m_odd
        ldy #>m_odd
        jsr print
        jmp @more
@pk     lda #0                  ; (no key from before)
        sta $c6
        jsr hide
        lda $0318               ; RUN/STOP and RESTORE would end it too: not
        sta oldnmi              ; while it packs
        lda $0319
        sta oldnmi+1
        lda #<nonmi
        ldx #>nonmi
        jsr setnmi
        jsr pack
        php
        lda oldnmi
        ldx oldnmi+1
        jsr setnmi
        jsr show
        jsr showline            ; (the line as it ended)
        jsr slow
        lda #13
        jsr chrout
        plp
        bcc @ok
        lda err
        asl a
        tax
        lda errs-2,x
        ldy errs-1,x
        jsr print
        jmp @more
@ok     jsr fill                ; the self-extractor round the stream
        bcc @save
        jsr print
        jmp @more
@save   jsr writeprg
        bcc @saved
        jsr print
        lda #<m_again
        ldy #>m_again
        jsr print
        jsr input
        lda inlen
        beq @save
        jsr toname
        jmp @save
@saved  lda #<m_done
        ldy #>m_done
        jsr print
        lda flen
        ldx flen+1
        jsr prdec
        lda #<m_bytes
        ldy #>m_bytes
        jsr print
        jsr prtime
@more   lda #<m_more
        ldy #>m_more
        jsr print
        jsr input
        lda inbuf
        ldx inlen
        beq quit
        cmp #$59
        bne quit
        jmp @ask

; setnmi: the RESTORE key's vector.  nonmi: RESTORE does nothing
setnmi  sta $0318
        stx $0319
        rts
nonmi   rti

; quit: back to BASIC as it was
quit    ldx oldsp
        txs
        jsr unfast
        ldx #$8e
@z      lda oldzp-1,x
        sta $02-1,x
        dex
        bne @z
        lda old01
        sta $01
        rts

; ------------------------------------------------------------
; findreu an REU of 512 KB or more that compares as the packer needs
;   out: c clear, vadj set; or c set and a/y: what is wrong
; ------------------------------------------------------------
findreu lda #0
        sta rctl
        sta rmask
        ldx #7                  ; each bank's number to its first byte, from
@w      stx t0                  ; the top down: a smaller one keeps the last
        stx t1
        jsr @reg
        lda #stash
        sta rcmd
        bit $d020
        dex
        bpl @w
        inx
@r      stx t0
        lda #$ff
        sta t1
        jsr @reg
        lda #fetch
        sta rcmd
        bit $d020
        cpx t1
        bne @none
        inx
        cpx #8
        bne @r
        ldx #15                 ; 16 bytes there; here the same but one
@c      txa
        sta iob,x
        dex
        bpl @c
        jsr @blk
        lda #stash
        sta rcmd
        bit $d020
        ldx #5                  ; the difference: at 5, then at the last, 15
@v      txa
        pha
        inc iob,x
        jsr @blk
        lda rstat
        lda #verify
        sta rcmd
        bit $d020
        lda rstat
        and #$20
        beq @bad
        pla
        tax
        dec iob,x
        stx t0
        lda rc64
        sec
        sbc t0
        cpx #15
        beq @last
        sta vadj                ; (1 on a 1700, 1764 or 1750)
        ldx #15
        bne @v                  ; (always)
@last   cmp vadj
        bne @odd
        jsr @blk                ; and no difference
        lda rstat
        lda #verify
        sta rcmd
        bit $d020
        lda rstat
        and #$20
        bne @odd
        clc
        rts
@bad    pla
@odd    lda #<m_odd
        ldy #>m_odd
        sec
        rts
@none   lda #<m_noreu
        ldy #>m_noreu
        sec
        rts
@reg    lda #<t1                ; a byte at t1 and bank t0
        sta rc64
        lda #0
        sta rc64+1
        sta rreu
        sta rreu+1
        sta rlen+1
        lda t0
        sta rreu+2
        lda #1
        sta rlen
        rts
@blk    lda #<iob               ; (iob starts a page)
        sta rc64
        lda #>iob
        sta rc64+1
        lda #0
        sta rreu
        sta rreu+2
        sta rlen+1
        lda #1
        sta rreu+1
        lda #16
        sta rlen
        rts

; ------------------------------------------------------------
; readprg the program named in fname to the REU's bank 0: n, load
;   out: c clear; or c set and a/y: what is wrong
; ------------------------------------------------------------
readprg ldx #0                  ; (the last page may be part full)
        txa
@z      sta iob,x
        inx
        bne @z
        lda #$52                ; ",P,R"
        jsr opendisk
        bcs @rx
        ldx #2
        jsr chkin
        bcs @io
        jsr chrin
        sta load
        jsr chrin
        sta load+1
        jsr readst
        tax
        bne @short
        lda #0
        sta n
        sta n+1
@b      jsr chrin
        ldy n
        sta iob,y
        jsr readst
        sta t0
        inc n
        bne @s
        jsr @page
        inc n+1
        lda n+1
        cmp #$d0
        bcs @big
@s      lda t0
        beq @b
        and #$bf                ; (bit 6: the end; anything else: an error)
        bne @io
        lda n
        beq @e
        jsr @page
@e      jsr shut
        lda n+1                 ; 16 bytes at least
        bne @l
        lda n
        cmp #16
        bcc @sh2
@l      lda load+1              ; from $0400 to $cfff
        cmp #4
        bcc @sh2
        lda load
        clc
        adc n
        sta pend
        lda load+1
        adc n+1
        sta pend+1
        bcs @bg2
        cmp #$d0
        bcc @ok
        bne @bg2
        lda pend
        bne @bg2
@ok     clc
@rx     rts
@io     jsr shut
        lda #<m_io
        ldy #>m_io
        sec
        rts
@short  jsr shut
@sh2    lda #<m_short
        ldy #>m_short
        sec
        rts
@big    jsr shut
@bg2    lda #<m_big
        ldy #>m_big
        sec
        rts
@page   lda #<iob
        sta p0
        lda #>iob
        sta p0+1
        lda #0
        ldy n+1
        ldx #1
        jsr setreu
        lda #stash
        sta rcmd
        bit $d020
        rts

; opendisk fname and ",P," and a (R or W) as file 2, and the drive's own
;         channel as 15.  out: c clear; or c set and a/y: what it says
opendisk
        pha
        lda #0
        jsr setnam
        lda #15
        ldx device
        ldy #15
        jsr setlfs
        jsr open
        pla
        bcs @no
        ldx fnlen
        sta fname+3,x
        lda #$2c                ; (a comma)
        sta fname,x
        sta fname+2,x
        lda #$50
        sta fname+1,x
        txa
        clc
        adc #4
        ldx #<fname
        ldy #>fname
        jsr setnam
        lda #2
        ldx device
        ldy #2
        jsr setlfs
        jsr open
        bcs @no
        jsr readst              ; (nothing answers at that number)
        and #$80
        bne @no
        jsr status
        bcc @x
        jsr shut
        sec
        lda #<inbuf
        ldy #>inbuf
@x      rts
@no     jsr shut
        lda #<m_nodrv
        ldy #>m_nodrv
        sec
        rts

; shut: both files
shut    jsr clrchn
        lda #2
        jsr close
        lda #15
        jsr close
        jmp clrchn

; status: the drive's message to inbuf.  c set: an error (20 or more)
status  ldx #15
        jsr chkin
        ldx #0
@l      jsr chrin
        sta inbuf,x
        cmp #13
        beq @e
        inx
        cpx #39
        bne @l
        lda #13
        sta inbuf,x
@e      lda #0
        sta inbuf+1,x
        jsr clrchn
        lda inbuf
        cmp #$32
        rts

; ------------------------------------------------------------
; sysaddr the address in the program's SYS line, to entry.  c set: none
;   (as the PC's ggsfx.py: loaded at $0801, the first line's first token
;   SYS, then spaces and a bracket or not, then digits)
; ------------------------------------------------------------
sysaddr lda load
        cmp #1
        bne @no
        lda load+1
        cmp #8
        bne @no
        lda #<iob
        sta p0
        lda #>iob
        sta p0+1
        lda #0
        tay
        ldx #1
        jsr setreu
        lda #fetch
        sta rcmd
        bit $d020
        ldx #4
        lda iob,x
        cmp #$9e
        bne @no
@sp     inx
        lda iob,x
        cmp #$20
        beq @sp
        cmp #$28
        beq @sp
        ldy #0
@d      lda iob,x
        cmp #$30
        bcc @e
        cmp #$3a
        bcs @e
        sta inbuf,y
        iny
        inx
        cpy #6
        bne @d
@e      sty inlen
        cpy #0
        beq @no
        jsr getdec
        bcs @no
        lda val
        sta entry
        lda val+1
        sta entry+1
        clc
        rts
@no     sec
        rts

; ------------------------------------------------------------
; fill    the self-extractor's fields for this program and stream
;   out: flen: the file's length; c clear. or c set and a/y: why not
; ------------------------------------------------------------
fill    lda total               ; the stream from its third byte
        sec
        sbc #2
        sta slen
        lda total+1
        sbc #0
        sta slen+1
        lda load                ; its place: 3 bytes past where the output
        clc                     ; would catch it, but not below where it loads
        adc exl
        sta f_place
        lda load+1
        adc exh
        sta f_place+1
        lda f_place
        clc
        adc #3
        sta f_place
        bcc @c
        inc f_place+1
@c      lda f_place
        cmp #<sfxend
        lda f_place+1
        sbc #>sfxend
        bcs @p
        lda #<sfxend
        sta f_place
        lda #>sfxend
        sta f_place+1
@p      lda f_place             ; it must end by $cfff
        clc
        adc slen
        tax
        lda f_place+1
        adc slen+1
        bcs @no
        cmp #$d0
        bcc @fits
        bne @no
        cpx #0
        beq @fits
@no     lda #<m_nofit
        ldy #>m_nofit
        sec
        rts
@fits   lda slen
        sta f_vals              ; 0: the bytes in the first page moved
        sec
        sbc #1
        lda slen+1
        sbc #0
        tax
        inx
        stx f_vals+1            ; 1: the pages
        clc
        adc #>sfxend
        sta f_vals+3            ; 2, 3: from
        lda #<sfxend
        sta f_vals+2
        dex
        txa
        clc
        adc f_place+1
        sta f_vals+5            ; 4, 5: to
        lda f_place
        sta f_vals+4
        lda pend
        sta f_vals+6            ; 6, 7: the program's end
        lda pend+1
        sta f_vals+7
        lda f_place
        sta f_vals+8            ; 8, 9: where the unpacker reads on
        lda f_place+1
        sta f_vals+9
        lda outbeg              ; 10, 11: the stream's first two bytes
        sta rreu
        lda outbeg+1
        sta rreu+1
        lda outbeg+2
        sta rreu+2
        lda #<f_vals+10
        sta rc64
        lda #>f_vals+10
        sta rc64+1
        lda #2
        sta rlen
        lda #0
        sta rlen+1
        lda #fetch
        sta rcmd
        bit $d020
        lda load
        sta f_vals+12           ; 12, 13: the program's start
        sec
        sbc #1
        sta f_vals+14           ; 14, 15: less 1
        lda load+1
        sta f_vals+13
        sbc #0
        sta f_vals+15
        lda entry
        sta f_vals+16           ; 16, 17: where it is entered
        lda entry+1
        sta f_vals+17
        ldx #0
@f      lda f_tabl,x            ; each field's place in the file, and value
        sta p0
        lda f_tabh,x
        sta p0+1
        ldy f_tabv,x
        lda f_vals,y
        ldy #0
        sta (p0),y
        inx
        cpx #f_count
        bne @f
        lda #<sfxlen+2          ; (with its load address)
        clc
        adc slen
        sta flen
        lda #>sfxlen+2
        adc slen+1
        sta flen+1
        clc
        rts

; ------------------------------------------------------------
; writeprg the packed file as fname
;   out: c clear; or c set and a/y: what is wrong
; ------------------------------------------------------------
writeprg
        lda #<m_write
        ldy #>m_write
        jsr print
        lda #$57                ; ",P,W"
        jsr opendisk
        bcc @far1
        jmp @rx
@far1
        ldx #2
        jsr chkout
        bcc @ck
        jmp @io
@ck
        lda #$01
        jsr chrout
        lda #$08
        jsr chrout
        lda #<sfx               ; the self-extractor
        sta p0
        lda #>sfx
        sta p0+1
        lda #<sfxlen
        sta p1
        lda #>sfxlen
        sta p1+1
        jsr @out
        bcs @io
        lda outbeg              ; and the stream from its third byte
        clc
        adc #2
        sta outp
        lda outbeg+1
        adc #0
        sta outp+1
        lda outbeg+2
        adc #0
        sta outp+2
@pg     lda slen
        ora slen+1
        beq @end
        lda #<iob
        sta rc64
        sta p0
        lda #>iob
        sta rc64+1
        sta p0+1
        lda outp
        sta rreu
        lda outp+1
        sta rreu+1
        lda outp+2
        sta rreu+2
        lda #0
        sta rlen
        sta p1
        lda #1
        sta rlen+1
        sta p1+1
        lda #fetch
        sta rcmd
        bit $d020
        inc outp+1
        bne @o
        inc outp+2
@o      lda slen+1              ; the last page: what is left
        bne @full
        lda slen
        sta p1
        lda #0
        sta p1+1
        sta slen
        beq @w                  ; (always)
@full   dec slen+1
@w      jsr @out
        bcc @pg
@io     jsr shut
        lda #<m_io
        ldy #>m_io
        sec
@rx     php                     ; (slen again, for another try)
        pha
        lda total
        sec
        sbc #2
        sta slen
        lda total+1
        sbc #0
        sta slen+1
        pla
        plp
        rts
@end    jsr clrchn
        lda #2
        jsr close
        jsr status              ; (a full disk shows here)
        php
        jsr shut
        lda #<inbuf
        ldy #>inbuf
        plp
        jmp @rx
; p1 bytes from p0.  c set: the drive did not take them
@out    ldy #0
@l      lda p1
        ora p1+1
        clc
        beq @x
        lda (p0),y
        jsr chrout
        jsr readst
        cmp #1
        bcs @x
        inc p0
        bne @i
        inc p0+1
@i      lda p1
        bne @j
        dec p1+1
@j      dec p1
        jmp @l
@x      rts

; ------------------------------------------------------------
; tick    (from the search, every 32 positions) the picture off: the
;         border a grey on. any key turns the picture on, or off again.
;         no key ends the packing (a long one could be lost by accident)
; progress (after every window) the picture on: how far, on one line
;   uses: a, x, y, t0-t3, val, cnt, p0
; ------------------------------------------------------------
tick    lda $c6                 ; a key in the KERNAL's buffer?
        bne @key
        lda shown
        bne @x
        inc grey
        lda grey
        and #3
        tax
        lda greys,x
        sta $d020
@x      rts
@key    lda #0
        sta $c6
        lda shown
        eor #1
        beq hide
        jsr show
; progress
progress
        lda shown
        bne showline
        rts
greys   byte $0b,$0c,$0f,$0c

; hide: the picture off (nothing stops the processor then: 5% faster at 1
; MHz), in the lower border.  show: on. a C128 has no picture at 2 MHz:
; it goes to 1 MHz meanwhile
hide    lda #0
        sta shown
        jsr border
        lda $d011
        and #$6f
        sta $d011
        lda turbo
        cmp #3
        bne @x
        jmp fast
@x      rts
show    lda #1
        sta shown
        lda turbo
        cmp #3
        bne @n
        jsr slow
@n      jsr border
        lda $d011
        and #$7f
        ora #$10
        sta $d011
        lda #0
        sta $d020
        rts
; border: wait for the lower border (line 256)
border  lda $d011
        bpl border
        rts

showline
        lda #0                  ; (the KERNAL's cursor column)
        sta $d3
        lda #<m_pass
        ldy #>m_pass
        jsr print
        lda final
        clc
        adc #$31
        jsr chrout
        lda #<m_at
        ldy #>m_at
        jsr print
        lda epl
        ldx eph
        jsr prdec
        lda final
        beq @t
        lda #<m_out
        ldy #>m_out
        jsr print
        lda obytes
        ldx obytes+1
        jsr prdec
@t      lda #$20
        jsr chrout
; prtime: h:mm:ss since the clock was set to 0 (60 jiffies a second)
prtime  sei
        lda $a2
        sta t0
        lda $a1
        sta t1
        lda $a0
        sta t2
        cli
        ldx #0                  ; hours: 216000 jiffies
@h      lda t0
        sec
        sbc #$c0
        tay
        lda t1
        sbc #$4b
        sta t3
        lda t2
        sbc #$03
        bcc @hx
        sta t2
        lda t3
        sta t1
        sty t0
        inx
        bne @h
@hx     txa
        ora #$30
        jsr chrout
        lda #$3a
        jsr chrout
        ldx #0                  ; minutes: 3600
@m      lda t0
        sec
        sbc #$10
        tay
        lda t1
        sbc #$0e
        sta t3
        lda t2
        sbc #0
        bcc @mx
        sta t2
        lda t3
        sta t1
        sty t0
        inx
        bne @m
@mx     jsr two
        lda #$3a
        jsr chrout
        ldx #0                  ; seconds: 60
@s      lda t0
        sec
        sbc #60
        tay
        lda t1
        sbc #0
        bcc two
        sta t1
        sty t0
        inx
        bne @s
; two: x as two digits
two     txa
        ldx #$2f
        sec
@t      inx
        sbc #10
        bcs @t
        adc #$3a
        pha
        txa
        jsr chrout
        pla
        jmp chrout

; ------------------------------------------------------------
; print   the text at a/y (low, high), to a 0
; prdec   a/x (low, high) in decimal
; input   a line to inbuf (inlen characters, at most 40)
; getdec  val = the number in inbuf.  c set: not one, or past 65535
; toname  inbuf to fname (at most 16 characters)
; ------------------------------------------------------------
print   sta @l+1
        sty @l+2
        ldx #0
@l      lda $ffff,x
        beq @x
        jsr chrout
        inx
        bne @l
@x      rts
prdec   sta val
        stx val+1
        ldy #0
        sty cnt                 ; (no digit yet)
        ldy #4
@d      ldx #$30
@s      lda val
        sec
        sbc @lo,y
        pha
        lda val+1
        sbc @hi,y
        bcc @n
        sta val+1
        pla
        sta val
        inx
        bne @s                  ; (always)
@n      pla
        cpx #$30
        bne @p
        lda cnt
        bne @p
        cpy #0
        bne @z
@p      inc cnt
        txa
        jsr chrout
@z      dey
        bpl @d
        rts
@lo     byte 1,10,100,232,16
@hi     byte 0,0,0,3,39
input   ldx #0
@l      jsr chrin
        cmp #13
        beq @e
        cpx #40
        bcs @l
        sta inbuf,x
        inx
        bne @l
@e      cpx #0                  ; (no spaces at the end)
        beq @x
        lda inbuf-1,x
        cmp #$20
        bne @x
        dex
        bpl @e
@x      stx inlen
        lda #0
        sta inbuf,x
        lda #13
        jmp chrout
getdec  lda #0
        sta val
        sta val+1
        ldx #0
        lda inlen
        beq @no
@d      lda inbuf,x
        sec
        sbc #$30
        cmp #10
        bcs @no
        sta t2
        lda val                 ; val * 10 + the digit
        sta t0
        lda val+1
        sta t1
        asl val
        rol val+1
        bcs @no
        asl val
        rol val+1
        bcs @no
        lda val
        clc
        adc t0
        sta val
        lda val+1
        adc t1
        sta val+1
        bcs @no
        asl val
        rol val+1
        bcs @no
        lda val
        clc
        adc t2
        sta val
        bcc @i
        inc val+1
        beq @no
@i      inx
        cpx inlen
        bne @d
        clc
        rts
@no     sec
        rts
toname  ldx #0
@l      lda inbuf,x
        cpx inlen
        bcs @e
        sta fname,x
        inx
        cpx #16
        bne @l
@e      stx fnlen
        rts

m_hello byte $93,$9b
        text "GREYGOO PACKER 1.3 FOR THE C64 AND REU"
        byte 13
        text "BY NATHAN BUTCHER,"
        byte 13
        text "DRIVEN BY CLAUDE AND CHATGPT"
        byte 13,13
        text "IT PACKS WITH THE SCREEN OFF: FASTER."
        byte 13
        text "ANY KEY SHOWS PROGRESS, OR HIDES IT."
        byte 13,13,0
m_turbo text "TURBO: "
        byte 0
m_ult   text "ULTIMATE"
        byte 13,0
m_scpu  text "SUPERCPU"
        byte 13,0
m_c128  text "C128 (1 MHZ WHILE PROGRESS SHOWS)"
        byte 13,0
m_cham  text "CHAMELEON"
        byte 13,0
m_card  text "65C02 CARD"
        byte 13,0
m_mega  text "MEGA65 OR C65"
        byte 13,0
m_slow  text "THE REU FAILS AT TOP SPEED: 1 MHZ THEN"
        byte 13,0
turbos  byte <m_ult,>m_ult,<m_scpu,>m_scpu,<m_c128,>m_c128,<m_cham,>m_cham,<m_card,>m_card,<m_mega,>m_mega
m_drive text "DRIVE ("
        byte 0
m_drv2  text ")? "
        byte 0
m_src   text "PROGRAM TO PACK? "
        byte 0
m_dst   text "SAVE IT AS? "
        byte 0
m_addr  text "NO SYS LINE. START ADDRESS? "
        byte 0
m_size  byte 13
        byte 0
m_from  text " BYTES, STARTED AT "
        byte 0
m_pass  text "PASS "
        byte 0
m_at    text "/2 IN "
        byte 0
m_out   text " OUT "
        byte 0
m_write text "WRITING..."
        byte 13,0
m_again text "PRESS RETURN TO TRY AGAIN, OR A NEW NAME"
        byte 0
m_done  text "PACKED TO "
        byte 0
m_bytes text " BYTES IN "
        byte 0
m_more  byte 13
        text "ANOTHER (Y/N)? "
        byte 0
m_noreu text "THIS NEEDS A 512 KB REU (1750 OR LARGER)"
        byte 13,0
m_odd   text "THE REU DOES NOT WORK AS A 1750 DOES"
        byte 13,0
m_nodrv text "NO ANSWER FROM THE DRIVE"
        byte 13,0
m_io    text "DISK ERROR"
        byte 13,0
m_short text "TOO SHORT, OR LOADS BELOW 1024"
        byte 13,0
m_big   text "IT REACHES PAST $CFFF"
        byte 13,0
m_nofit text "NO ROOM TO UNPACK IT BELOW $D000"
        byte 13,0
m_bug   text "INTERNAL ERROR"
        byte 13,0
m_full  text "IT DOES NOT PACK"
        byte 13,0
errs    byte <m_bug,>m_bug,<m_full,>m_full

old01   byte 0
oldnmi  byte 0,0
shown   byte 0                  ; the picture is on while it packs
grey    byte 0
oldsp   byte 0
device  byte 0
load    byte 0,0
pend    byte 0,0                ; the program's end (exclusive)
entry   byte 0,0
slen    byte 0,0
flen    byte 0,0
f_place byte 0,0
f_vals  byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
inlen   byte 0
fnlen   byte 0
fname   byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
