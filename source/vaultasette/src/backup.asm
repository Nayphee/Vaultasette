; ------------------------------------------------------------
; vaultasette: the backup program. what the user sees, and the order of work
;
; REU while a chunk is made (512 KB):
;   bank 0    the payload (the packer's input). from $f000 on: where each chunk
;             began (side.asm)
;   bank 2    the chunk's sectors as they were read (before it packs)
;   1 to 7    the packer's; the stream is left in 6 or 7 (and 8, in an REU
;             that has it)
;   1 to 5    then the tape's pulses, a byte each (to 7, for one that did not
;             pack)
;   bank 1    this program's memory, while the restorer is in its place
; ------------------------------------------------------------
kt      = $7e           ; a track and sector (kind.asm)
ks      = $7f
xc      = $80           ; (2) an REU transfer: the C64's address
xr      = $82           ; (3)                  the REU's
xl      = $85           ; (2)                  bytes
cd      = $87           ; the writer: the next pulse's code
nb      = $88           ;             and its second half
xrun    = $89           ; zeros so far
xcode   = $8a           ; the class codes' base
xbyte   = $8b
ey      = $8c           ; the place in ebuf
acc     = $8d           ; pulse time, 16 cycles each
pt      = $8e           ; (2)

blob    = $dd00         ; the restorer: header, stage 1, the image from $0800
                        ; (under the I/O and the KERNAL)
over    = $a400         ; what goes to $2b00 for its start (the packer ends before)
sideov  = $d000         ; the same for reading a side's end back (vfy.asm): there
                        ; from $2c00 on
vkeep   = $7800         ; and that while the restorer is in our place (the packer's)
blobw   = $8000         ; the same while its pulses are made (the packer's then)
crch    = $cc00
crcl    = $cd00
secbuf  = $be00
ibuf    = secbuf
bambuf  = $bf00
dt      = $c000         ; the chunk's data sectors: track, sector, link
ds      = $c100
lt      = $c200
ls      = $c300
ord     = $c400         ; the order they go to tape in
taken   = $c500
map     = $c600
pbuf    = $c700
ebuf    = $c800
stbuf   = $cb00
fname   = $cb40
pinfo   = $cb60         ; (31) what a CMD drive says of a partition
mover   = $cf00
vpar    = $cff0         ; what vfy.asm is told, and what it says (side.asm)
gapn    = 20            ; pulses of pilot after a chunk, times 50

start   jmp init                ; (init.asm)

; ---- the menu
menu    ldx #$ff
        txs
        lda #<p_menu
        ldy #>p_menu
        jsr page
        lda #<w_menu
        ldy #>w_menu
        jsr put
        lda turbo               ; (its own processor port: no tape)
        cmp #2
        bne @tr
        ldx #21
        lda #<m_scno
        ldy #>m_scno
        jsr askat
        lda #0
        sta reuok
        beq @r                  ; (always)
@tr     ldx #21                 ; what the machine has
        lda reuok
        beq @nr
        lda #<m_ready
        ldy #>m_ready
        jsr askat
        lda turbo
        beq @k
        lda #<m_turbo
        ldy #>m_turbo
        jsr print
        lda turbo
        asl a
        tax
        lda turbos-2,x
        ldy turbos-1,x
        jsr print
        jmp @k
@nr     lda #<m_need
        ldy #>m_need
        ldx byhand
        beq @nr1
        lda #<m_byh
        ldy #>m_byh
@nr1    ldx #21
        jsr askat
@r      lda reuok
        bne @k
        ldx #27                 ; what needs it: dark
        lda #11
@d      sta $d800+11*40+7,x
        sta $d800+13*40+7,x
        dex
        bpl @d
        ldx turbo               ; (a SuperCPU: the tape's two as well)
        cpx #2
        bne @k
        ldx #27
@d2     sta $d800+15*40+7,x
        sta $d800+17*40+7,x
        dex
        bpl @d2
@k      jsr getin
        ldx #1
        cmp #$87                ; f5
        beq @rest
        inx
        cmp #$88                ; f7
        beq @rest
        cmp #$51                ; q
        beq @quit
        ldx reuok
        beq @k
        ldx #0
        cmp #$85                ; f1
        beq @bk
        inx
        cmp #$86                ; f3
        bne @k
@bk     stx isimg
        jmp backup
@rest   lda turbo
        cmp #2
        beq @k
        jmp dorest
@quit   sei
        jsr unfast
        lda #$37
        sta $01
        jmp $fce2

getin   jsr $ffe4
        beq getin
@x      rts

; back: a message at a/y, a key, the menu
gomenu  pha
        tya
        pha
        ldx #r_err+2            ; (its rows clear)
@w      stx t0
        jsr wipe
        ldx t0
        dex
        cpx #r_err
        bcs @w
        ldx #r_err
        jsr rowat
        lda #$96
        jsr chrout
        pla
        tay
        pla
        jsr print
back2   jsr clall
        lda opart               ; the drive's partition as it was found
        beq @k
        cmp pnow
        beq @k0
        jsr opencmd
        bcs @k0
        lda opart
        jsr setpart
        jsr clall
@k0     lda #0
        sta opart
@k      ldx #r_key
        lda #<m_key
        ldy #>m_key
        jsr askat
        lda #0
        sta $c6
        jsr getin
        jmp menu

; ------------------------------------------------------------
; dorest  the restorer in place of this program. x: its rmode (1 or 2)
; ------------------------------------------------------------
dorest  stx blob+blobimg+rmode-$0800
        jsr clall
        jsr mvout
; dogo: off with it, as mvout has laid it out
dogo    lda reuok
        beq @m
        lda #2                  ; this program and what it needs, $0002 to
        sta xc                  ; $ceff, to the REU's bank 1 (the chunk's pulses,
        sta xr                  ; which are made again)
        lda #0
        sta xc+1
        sta xr+1
        lda #1
        sta xr+2
        lda #<(mover-2)
        sta xl
        lda #>(mover-2)
        sta xl+1
        lda #stash
        jsr reu
        lda #1
@m      jmp mover
mvout   jsr upblob              ; (the restorer itself too: the tape's streams
        sei                     ; load over it, and over sideov. from there they
        lda #>sideov            ; are saved with us)
        ldx #>vkeep
        jsr vcopy
        cli
        ldx #0
@c      lda moveit,x
        sta mover,x
        inx
        bne @c
        rts
vcopy   sta pt+1                ; (interrupts off)
        stx xc+1
        lda #0
        sta pt
        sta xc
        ldx #vfpg
        jmp pagecp
moveit                          ; (runs at mover.  a: 0 no way back)
        sei
        pha
        ldx #gbend-goback-1
mvg     lda goback,x
        sta gbk,x
        dex
        cpx #$ff
        bne mvg
        lda #$34
        sta $01
        lda #<(blob+blobimg)
        sta pt
        lda #>(blob+blobimg)
        sta pt+1
        lda #0
        sta xc
        lda #$08
        sta xc+1
        ldx #imgpg+ovpg
        ldy #0
mvl     lda (pt),y
        sta (xc),y
        iny
        bne mvl
        inc pt+1
        inc xc+1
        cpx #ovpg+1
        bne mvn
mvo     lda #>over              ; its start, which goes where it unpacks later
        sta pt+1
        lda #<over
        sta pt
        lda #>r_startup
        sta xc+1
mvn     dex
        bne mvl
        lda #$35
        sta $01
        pla
        beq mvx
        lda #$4c                ; its end: back here instead of a reset
        sta byex
        lda #<gbk
        sta byex+1
        lda #>gbk
        sta byex+2
        lda #<(gbk+gbye-goback)
        sta bye2+1
        lda #>(gbk+gbye-goback)
        sta bye2+3
        lda #<(gbk+gset-goback)
        sta askset+1
        lda #>(gbk+gset-goback)
        sta askset+3
mvx     jmp rstart

; goback  the way back (at gbk, in the restorer): this program out of the REU
goback  sei
        lda #$35
        sta $01
        ldx #gbye-gbf-1
gbl     lda gbk+gbf-goback,x
        sta mover,x
        dex
        bpl gbl
        jmp mover
gbf     ldx #8                  ; (at mover: what comes back ends before it)
gbr     lda mover+gbtab-gbf,x
        sta rc64,x
        dex
        bpl gbr
        lda #fetch
        sta rcmd
        bit $d020
        jmp comeback
gbtab   word 2                  ; the registers from rc64: the C64's address,
        byte 2,0,1              ; the REU's,
        word mover-2            ; the bytes, no interrupt, both counting
        byte 0,0
gbye    at 23,1,"Press SPACE for the menu",15
        done
gset    at 18,1,"The motor is free. Stop the tape{>38}"
        at 19,1,"there, then press SPACE.{>38}"
        at 23,1,"RUN/STOP: back to the menu",12
        done
gbend

; rstkey: RESTORE does nothing
rstkey  lda #<nonmi
        ldx #>nonmi
        sta $fffa               ; (and while the KERNAL is out)
        stx $fffb
        jmp setnmi

; comeback: all is as it was at dorest but the chips and the picture's colours
comeback
        ldx #$ff
        txs
        lda #$36
        sta $01
        jsr $ff84               ; ioinit
        lda #$36
        sta $01
        jsr upback              ; the restorer where it belongs (dorest)
        lda #>vkeep
        ldx #>sideov
        jsr vcopy
        jsr rstkey
        lda #0
        sta $d020
        sta $d021
        sta $c6
        jsr slow
        lda #$1b
        sta $d011
        jsr motoff
cbj     jmp menu                ; (or where side.asm goes on)

; ------------------------------------------------------------
; backup  isimg: 0 a disk, 1 an image file
; ------------------------------------------------------------
backup  jsr pgask
        jsr askdrv
        jsr askpart
        lda isimg
        beq @disk
        jsr askimg
        jmp @have
@disk   jsr lookdisk
@have   jsr pgask
        lda #<m_found
        ldy #>m_found
        jsr print
        jsr prkind
        lda isimg
        bne @tape
        ldx #6
        lda #<m_unus
        ldy #>m_unus
        jsr askat
        jsr yesno
        sta leave
@tape
        ldx #8
        lda #<m_self
        ldy #>m_self
        jsr askat
        jsr yesno
        sta selfx
@sp
        ldx #10
        lda #<m_speed
        ldy #>m_speed
        jsr askat
@sk     jsr getin
        cmp #$31
        bcc @sk
        cmp #$35
        bcs @sk
        and #7
        tax
        dex
        stx spd
        lda sp_base,x
        sta spb
        lda sp_m,x
        sta spm
        ldx #10
        jsr rowat
        jsr ans
        jsr prspd
        jsr esttape
        jsr askpack
@sd     lda #<p_line            ; (a long answer goes on over the next row, and
        ldy #>p_line            ; the KERNAL moves those below it down)
        jsr put
        ldx #r_key
        jsr wipe
        ldx #20
@sw     stx t4
        jsr wipe
        ldx t4
        dex
        cpx #18
        bcs @sw
        lda #<m_side
        ldy #>m_side
        jsr askat
        jsr ans
        jsr input
        jsr getdec
        bcs @sd
        lda val+1
        bne @sd
        lda val
        beq @sd0
        cmp #5
        bcc @sd
@sd0    sta side
        ldx #19
        lda #<m_name
        ldy #>m_name
        jsr askat
        jsr input
        ldx inlen
        beq @nm
        ldy #0
@nc     lda #$a0
        cpy inlen
        bcs @np
        lda inbuf,y
@np     sta dh_pnam,y
        iny
        cpy #16
        bne @nc
@nm     jsr mkhdr
        jsr pgdeck
        jsr waitrec
        lda #0
        sta wk+1
        sta lba
        sta lba+1
        sta cnum
        sta cnum+1
        sta held
        sta nbad
        sta nbad+1
        sta seq
        sta seq+1
        sta sideu
        sta sideu+1
        sta sidet
        sta sidet+1
        sta sfirst
        sta sfirst+1
        sta sidn
        sta newside
        sta last
        sta ubtr
        sta ubt
        sta clba
        sta clba+1
        lda #1
        sta wk
        jsr pgwork
; mainr: a chunk at a time, from where the walk is.  mainw: the one that has been
; made, to tape.  maind: all of them are there
mainr   jsr skeep
        jsr rdchunk
        jsr order
        jsr mkpay
        jsr packit
        jsr mkdesc
mainw   jsr wrchunk
        lda #<b_tape
        ldx #0
        jsr bar
        inc cnum
        bne @l
        inc cnum+1
@l      lda last
        beq mainr
        jsr sendck
maind   jsr clall
        lda #<p_done
        ldy #>p_done
        jsr page
        ldx #10
        lda #<m_done
        ldy #>m_done
        jsr askat
        lda #<w_done
        ldy #>w_done
        jsr put
        jsr disktap             ; (its name, its kind, the tape)
        jsr used
        ldx #12
        lda #<m_check
        ldy #>m_check
        jsr askat
        lda nbad
        ora nbad+1
        beq @x
        ldx #14
        jsr rowat
        lda #$96
        jsr chrout
        lda nbad
        ldx nbad+1
        jsr prdec
        lda #<m_bad
        ldy #>m_bad
        jsr print
@x      jmp back2

; pgask: the page with the questions
pgask   lda #<p_disk
        ldy #>p_disk
        ldx #6
        stx askrw
        ldx isimg
        beq @d
        lda #<p_img
        ldy #>p_img
@d      jmp page
askrw   byte 0                  ; the row an image's name is asked for on

; esttape: the blocks to go, and the most tape they can take: what does not
;          pack at all (sprate: such blocks a minute at each speed)
esttape jsr totsec
        lda leave
        beq @say
        ldx #13
        lda #<m_count
        ldy #>m_count
        jsr askat
        lda #0                  ; the used ones counted
        sta secs
        sta secs+1
        sta wk+1
        sta ubtr
        sta ubt
        lda #1
        sta wk
@c      jsr unused
        bcs @f
        inc secs
        bne @f
        inc secs+1
@f      inc wk+1
        lda wk
        ldx dkind
        jsr spt
        cmp wk+1
        bne @c
        lda #0
        sta wk+1
        inc wk
        beq @say                ; (255 tracks)
        lda trks
        cmp wk
        bcs @c
@say    jsr hours
        ldx #13                 ; (over "counting")
        jsr rowat
        lda #5
        jsr chrout
        lda secs
        ldx secs+1
        jsr prdec
        lda #<m_est
        ldy #>m_est
        jsr print
        ldx spd                 ; divided by the rate; two minutes for its odds
        lda #2                  ; and ends
        sta estm
        lda #0
        sta estm+1
@d      lda secs
        sec
        sbc sprate,x
        sta secs
        lda secs+1
        sbc #0
        sta secs+1
        bcc @p
        inc estm
        bne @d
        inc estm+1
        bne @d                  ; (always)
@p      lda estm
        ldx estm+1
        jsr prdec
        lda #<m_est2
        ldy #>m_est2
        jmp print
estm    byte 0,0
sprate  byte 128,157,180,204

; totsec: secs: the disk's sectors
totsec  lda #0
        sta secs
        sta secs+1
        lda trks
        sta t0
@s      lda t0
        ldx dkind
        jsr spt
        cmp #0
        beq @v256
        clc
        adc secs
        sta secs
        bcc @n
@v256   inc secs+1
@n      dec t0
        bne @s
        rts

; askpack: is it to be packed? return is yes on a machine of four times a C64's
;          speed or more (init measured it), and no on others: those are told
;          how long it can take
askpack ldx depth
        inx
        beq @f
        ldx #16
        lda #<m_1mhz
        ldy #>m_1mhz
        jsr askat
        lda turbo
        cmp #3
        bne @n
        ldx #16                 ; (a C128 is not quite as slow)
        lda #<m_2mhz
        ldy #>m_2mhz
        jsr askat
@n      lda #<m_slow
        ldy #>m_slow
        jsr print
        lda pkh
        ldx #0
        jsr prdec
        lda #<m_hour
        ldy #>m_hour
        jsr print
        ldx pkh
        dex
        beq @o
        lda #$53                ; (hours)
        jsr chrout
@o      ldx #15
        lda #<m_pakn
        ldy #>m_pakn
        jsr askat
        lda #0
        beq @a                  ; (always)
@f      ldx #15
        lda #<m_paky
        ldy #>m_paky
        jsr askat
        lda #1
@a      jsr yesnor
        eor #1
        sta plain
        ldx #16
        jmp wipe

; hours: pkh = the most that packing secs blocks takes at 1 MHz: 342 an hour
hours   lda secs
        sta t0
        lda secs+1
        sta t1
        lda #0
        sta pkh
@l      inc pkh
        lda t0
        sec
        sbc #<342
        sta t0
        lda t1
        sbc #>342
        sta t1
        bcs @l
        rts

; yesno: a: 1 for y, 0 for n (shown).  yesnor: and return for what a is
yesno   lda #$ff                ; (return is no answer)
yesnor  sta yn
@g      jsr getin
        ldx #1
        cmp #$59
        beq @x
        dex
        cmp #$4e
        beq @x
        cmp #13
        bne @g
        ldx yn
        bmi @g
@x      stx yn
        jsr ans
        lda yn
        beq @n
        lda #<m_yes
        ldy #>m_yes
        bne @p                  ; (always)
@n      lda #<m_no
        ldy #>m_no
@p      jsr print
        lda yn
        rts

askdrv
        ldx #r_top
        lda #<m_drive
        ldy #>m_drive
        jsr askat
        lda dev
        ldx #0
        jsr prdec
        lda #<m_drv2
        ldy #>m_drv2
        jsr print
        jsr input
        lda inlen
        beq @x
        jsr getdec
        bcs askdrv
        lda val+1
        bne askdrv
        lda val
        cmp #8
        bcc askdrv
        cmp #31
        bcs askdrv
        sta dev
@x      rts

; askpart: a CMD drive: its partitions, and which of them (this one and the
;          drive's own way of finding things then stay with it)
askpart lda #0
        sta pcur
        jsr clall
        jsr opencmd
        bcc @o
        jmp nodrv
@o      jsr status              ; (a message left from before)
        lda #0
        jsr getpart
        bcc @bx1
        jmp @x
@bx1
        lda pinfo
        sta pcur
        lda pinfo+2
        sta pnow
        sta opart
        jsr partdir
        bcs @cl
        jsr dirall
@cl     jsr clrchn
        lda #3
        jsr close
        lda nlin                ; only one: nothing to ask
        cmp #2
        bcc @x
@ask
        ldx #21
        lda #<m_part
        ldy #>m_part
        jsr askat
        lda pnow
        ldx #0
        jsr prdec
        lda #<m_part2
        ldy #>m_part2
        jsr print
        jsr input
        lda inlen
        beq @same
        jsr getdec
        bcs @bad
        lda val+1
        bne @bad
        lda val
        beq @bad
        cmp #255
        beq @bad
        jsr getpart
        bcs @bad
        lda pinfo               ; one that holds a disk?
        beq @bad
        cmp #6
        bcs @bad
        sta pcur
        lda pinfo+2
        cmp pnow
        beq @x
        sta pnow
        jsr setpart
        bcc @x
        jmp drverr
@bad    ldx #20
        lda #<m_nopar
        ldy #>m_nopar
        jsr askat
        jmp @ask
@same   lda pnow                ; (what is known may be a wrong one's)
        jmp getpart
@x      rts
pnow    byte 0
opart   byte 0
nlin    byte 0

; waitrec: the tape set, SPACE, then RECORD and PLAY. the deck has one line
; for all its keys, so REWIND looks like RECORD: first the motor runs while
; any of them is down, for the tape to be wound (the KERNAL's interrupt does
; the same while $c0 is 0, but JiffyDOS's leaves the motor alone). after SPACE
; the motor is off and ours ($c0 not 0), and the next key down starts it
waitrec jsr waitup              ; (RECORD still down from before: up first)
        lda #<m_wind
        ldy #>m_wind
        ldx #k_rew+k_ffwd+k_stop
        jsr tell
        lda #0
        sta $c0
        jsr keyup
@l      sei
        lda $01
        ora #$20
        tax
        and #$10
        bne @up
        txa
        and #$df
        tax
@up     stx $01
        cli
        jsr $ffe4
        cmp #3
        beq nowrite
        cmp #$20
        bne @l
        jsr waitup              ; one still down (REWIND, say): not that one
        lda #<m_rec
        ldy #>m_rec
        ldx #k_rec+k_play
        jsr tell
        lda stuck
        beq @w
        lda #<m_then
        ldy #>m_then
        jsr print
        jsr keyup
@w      jsr $ffe4
        cmp #3
        beq nowrite
        ldx stuck               ; (a switch that sticks: SPACE says it)
        beq @s
        cmp #$20
        bne @w
        beq @x
@s      jsr deckdn              ; down, and it stays down: not a flicker, and
        bcc @w                  ; no second SPACE either
@x                              ; (the KERNAL's interrupt has put it on)
; motoff: the motor off, and it stays so while a key on the deck is down (the
;         KERNAL's interrupt sets $c0 to 0 when all are up, and then the next
;         one down puts it on)
motoff  sei
        lda #1
        sta $c0
        lda $01
        ora #$20
        sta $01
        cli
        rts
nowrite jsr motoff              ; RUN/STOP: no tape after all
        lda #<m_none
        ldy #>m_none
        ldx #0
        jsr tell
        jmp back2
; waitup: the motor off until every key on the deck is up. one that sticks:
;         SPACE says that they are up (stuck)
waitup  jsr motoff
        jsr deckup
        bcs @up
        lda stuck
        bne @x
        lda #<m_stopk
        ldy #>m_stopk
        ldx #k_stop
        jsr tell
        jsr keyup
@d      jsr deckup
        bcs @up
        jsr $ffe4
        cmp #$20
        bne @d
        byte $2c
@up     lda #0
        sta stuck
@x      rts
stuck   byte 0                  ; not 0: a key seems down when none is
; deckup: c set: every key on the deck is up, and stays so for a third of a
; second (a switch chatters).  deckdn: c set: one is down, and stays so for as
; long. timed by the picture, so that it is as long on a fast CPU.   uses: a, y
deckup  lda #$10
        byte $2c
deckdn  lda #0
        sta dkw
        ldy #20
@a      jsr dksame
        bne @no
        bit $d011
        bpl @a
@b      jsr dksame
        bne @no
        bit $d011
        bmi @b
        dey
        bne @a
        sec
        rts
@no     clc
        rts
dksame  lda $01
dkline  and #$10
        cmp dkw
        rts
dkw     byte 0
; keyup: until SPACE has been up for 3 jiffies (held, it repeats; let go, it
;        bounces), and no key waits: the next one is a new one.   uses: a, x
keyup   ldx #3
@l      lda $a2
@j      cmp $a2
        beq @j
        lda $cb
        cmp #$3c
        beq keyup
        dex
        bne @l
        stx $c6
        rts

; lookdisk: the disk in the drive: kind, trks, dh_pnam, dh_id
lookdisk
        jsr ready
        bcs @err
        jsr whatkind
        bcs @err
        stx dkind
        cmp #0
        bne @tk
        lda ptrk                ; (a partition whose map says nothing)
@tk     sta trks
        lda namet,x             ; the block its name is in
        pha
        lda names,x
        tax
        pla
        jsr readsec
        bcs @err
        ldx dkind
        ldy nameo,x
        ldx #0
@n      lda secbuf,y
        sta dh_pnam,x
        iny
        inx
        cpx #16
        bne @n
        lda secbuf+2,y
        sta dh_id
        lda secbuf+3,y
        sta dh_id+1
        rts
@err    jmp drverr
; drverr: what the drive said, or that it said nothing; the menu
drverr  lda #13
        jsr chrout
        lda #<stbuf
        ldy #>stbuf
        ldx stbuf
        beq nodrv
        jmp gomenu
nodrv   lda #<m_nodrv
        ldy #>m_nodrv
        jmp gomenu
; ready: files 15 and 2 (a buffer) open, the drive ready to read a disk. c set:
;        it is not (stbuf: why; empty if it is not there)
ready   jsr clall
        lda #0
        sta stbuf
        jsr opencmd
        bcs @x
        jsr status              ; (a message left from before)
        lda pcur                ; (a CMD drive has no such command)
        bne @i0
        ldx #<m_e5c6            ; (a 1570, by the last digits in its ROM, has one
        ldy #>m_e5c6            ; head, and stops talking after this)
        jsr sendcm
        jsr status
        lda stbuf+1
        cmp #$b0
        beq @i0
        ldx #<m_u0m             ; a 1571: both sides, if it has them
        ldy #>m_u0m
        jsr sendcm
        jsr status
@i0     ldx #<m_i0
        ldy #>m_i0
        jsr sendcm
        jsr status
        bcs @x
        jmp openbuf
@x      rts
namet   byte 18,18,40,1
names   byte 0,0,0,1
nameo   byte $90,$90,4,4
m_e5c6  byte $4d,$2d,$52,$c6,$e5,2,0 ; m-r: "70", "71", "41"
m_u0m   byte $55,$30,$3e,$4d,$31,13,0
m_i0    byte $49,$30,13,0

; sendcm: the text at x/y (to a 0) to the drive's command channel
sendcm  stx pt
        sty pt+1
        ldx #15
        jsr chkout
        bcs @e                  ; (or it would go to the screen)
        ldy #0
@l      lda (pt),y
        beq @e
        jsr chrout
        iny
        bne @l
@e      jmp clrchn

; ------------------------------------------------------------
; askimg  an image file: its name ($: the directory), its kind by its length
;         in the directory; open as file 2
; ------------------------------------------------------------
askimg  ldx askrw               ; (what is on the row it is typed on would be
        inx                     ; read with it)
        jsr wipe
        ldx askrw
        lda #<m_img
        ldy #>m_img
        jsr askat
        jsr input
        lda inlen
        beq askimg
        cmp #17
        bcs askimg
        lda inbuf
        cmp #$24
        bne @f
        lda inlen
        cmp #1
        bne @f
        jsr clall
        lda #0                  ; the directory
        sta dirfn+1
        lda #1
        jsr dirop
        bcc @bx0
        jmp nodrv
@bx0
        jsr dirall
        jsr clall
        jmp askimg
@f      ldx #0
        ldy #3
        lda #$30
        sta dirfn+1
        lda #$3a
        sta dirfn+2
@c      lda inbuf,x
        cmp #$2c                ; (",a" would write to it)
        bne @c1
        jmp askimg
@c1
        sta dirfn,y
        sta fname,x
        sta dh_pnam,x
        iny
        inx
        cpx inlen
        bne @c
        lda #0
        sta fname,x
        lda #$a0
@p      cpx #16
        beq @pe
        sta dh_pnam,x
        inx
        bne @p
@pe     jsr clall
        jsr opencmd
        bcs @nodrv
        jsr status
        lda inlen
        clc
        adc #3
        jsr dirop
        bcs @nodrv
        jsr dirsize
        php
        lda #3
        jsr close
        plp
        bcs @none
        jsr imgkind
        bcs @what
        jsr opimg
        lda $dc04               ; (an id for a disk formatted from it)
        and #15
        ora #$41
        sta dh_id
        lda $d012
        and #15
        ora #$41
        sta dh_id+1
        lda #0
        sta leave
        rts
@nodrv  jmp nodrv
@none   jsr status              ; (or no disk to look on)
        bcs @err
        lda #<m_nofil
        ldy #>m_nofil
        jmp gomenu
@what   lda #<m_noimg
        ldy #>m_noimg
        jmp gomenu
@err    jmp drverr
; opimg: the image file fname (in dirfn as well) open as file 2
opimg   ldx #$ff                ; with "0:" before it: a name with $ or # in
@n      inx                     ; front is only that
        lda fname,x
        bne @n
        inx
        inx
        txa
        ldx #<(dirfn+1)
        ldy #>(dirfn+1)
        jsr setnam
        lda #2
        ldx dev
        ldy #2
        jsr setlfs
        jsr open
        bcs @nodrv
        jsr status
        bcs @err
        rts
@nodrv  jmp nodrv
@err    jmp drverr

; dirop: the directory of dirfn (a characters) as file 3.  c set: no drive
dirop   ldx #<dirfn
        ldy #>dirfn
        jsr setnam
        lda #3
        ldx dev
        ldy #0
        jsr setlfs
        jsr open
        bcs @x
        jsr readst
        asl a
        bcs @x
        ldx #3
        jsr chkin
@x      rts
dirfn   byte $24,$30,$3a,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; dirsize: past the title line; the first file's blocks in val. c set: none
dirsize ldy #6                  ; load address, link, number
@a      jsr chrin
        dey
        bne @a
@t      jsr chrin
        jsr @st
        bne @no
        cmp #0
        bne @t
        jsr chrin               ; the link
        jsr chrin
        jsr chrin
        sta val
        jsr chrin
        sta val+1
@q      jsr chrin               ; a file has quotes, "blocks free" none
        jsr @st
        bne @no
        cmp #0
        beq @no
        cmp #$22
        bne @q
        clc
        bcc @x                  ; (always)
@no     sec
@x      php
        jsr clrchn
        plp
        rts
@st     sta yn                  ; z: more to come. a kept
        jsr readst
        cmp #0
        php
        lda yn
        plp
        rts

; dirall: file 3's lines to the screen; a key at each screenful
;         nlin: those numbered 1 to 254 (a CMD drive's partitions)
dirall  jsr pgask
        lda #20
        sta askrw
        jsr chrin
        jsr chrin
        lda #0
        sta nlin
        lda #15
        sta yn2
@l      ldx #3
        jsr chkin
        jsr chrin               ; the link
        jsr readst
        bne @x
        jsr chrin
        beq @x
        jsr chrin
        sta val2
        jsr chrin
        tax
        bne @nc
        lda val2
        beq @nc
        cmp #255
        beq @nc
        inc nlin
@nc     lda val2
        jsr prdec
        lda #$20
@c      jsr chrout
        jsr readst
        bne @x
        jsr chrin
        cmp #0
        bne @c
        lda #13
        jsr chrout
        lda #$20
        jsr chrout
        dec yn2
        bne @l
        lda #15
        sta yn2
        jsr clrchn
        ldx #r_key
        lda #<m_more
        ldy #>m_more
        jsr askat
        jsr getin
        jsr pgask
        lda #20
        sta askrw
        jmp @l
@x      jmp clrchn

; imgkind: kind and trks by val, a file's blocks.  c set: not an image's
imgkind ldx #imgn-1
@f      lda imgl,x
        cmp val
        bne @n
        lda imgh,x
        cmp val+1
        beq @hit
@n      dex
        bpl @f
        lda #0                  ; native: 65,536 bytes a track, 258 blocks and
        sta t0                  ; 4 bytes
        sta t1
        sta t2
        sta trks
@t      inc trks
        beq @no
        lda t0
        clc
        adc #2
        sta t0
        lda t1
        adc #1
        sta t1
        bcs @no
        lda t2                  ; (the odd bytes, 1 to 254: 254 make a block)
        cmp #251
        bcs @w
        adc #4
        bcc @o                  ; (always)
@w      sbc #250
        inc t0
        bne @o
        inc t1
        beq @no
@o      sta t2
        lda t0                  ; and one more for the bytes left
        clc
        adc #1
        tax
        lda t1
        adc #0
        cpx val
        bne @t
        cmp val+1
        bne @t
        lda #k_nat
        sta dkind
        clc
        rts
@no     sec
        rts
@hit    lda imgk,x
        sta dkind
        lda imgt,x
        sta trks
        clc
        rts
imgn    = 10                    ; (each with and without a byte of error a sector)
imgl    byte <689,<692,<775,<778,<809,<812,<1377,<1383,<3226,<3238
imgh    byte >689,>692,>775,>778,>809,>812,>1377,>1383,>3226,>3238
imgk    byte 0,0,0,0,0,0,1,1,2,2
imgt    byte 35,35,40,40,42,42,70,70,80,80

; ------------------------------------------------------------
; mkhdr   the disk's block (dh_pnam and dh_id are in it)
; ------------------------------------------------------------
mkhdr   lda #$44
        sta dh_mag
        lda #$54
        sta dh_mag+1
        lda #2
        sta dh_mag+2
        lda leave
        sta dh_flg
        lda dkind
        sta dh_kind
        lda trks
        sta dh_trk
        lda #0
        sta dh_chk              ; (chunks: not known yet)
        sta dh_chk+1
        jsr totsec
        lda secs
        sta dh_secs
        lda secs+1
        sta dh_secs+1
        ldx #15
@c      lda dh_pnam,x           ; the name in screen codes
        cmp #$a0
        beq @sp
        cmp #$20
        bcc @sp
        cmp #$80
        bcc @lo
        cmp #$c0
        bcc @sp
        and #$7f
        ora #$40
        bne @st                 ; (always)
@sp     lda #$20
@lo     cmp #$40
        bcc @st
        and #$3f
@st     sta dh_name,x
        dex
        bpl @c
        ldx #0                  ; and for a file: letters, digits; not a dos sign
@f      lda dh_pnam,x
        cmp #$a0
        beq @fe
        ldy #6
@g      cmp @sg,y
        beq @us
        dey
        bpl @g
        bmi @fs                 ; (always)
@us     lda #$2e
@fs     sta dh_file,x
        inx
        cpx #16
        bne @f
@fe     lda #0
        cpx #0
        bne @fz
        lda #$44                ; (no name: "d")
        sta dh_file
        inx
        lda #0
@fz     cpx #16
        beq @fx
        sta dh_file,x
        inx
        bne @fz
@fx     lda dh_file             ; ("$" there is the directory, "#" a buffer)
        cmp #$23
        beq @fd
        cmp #$24
        bne @fo
@fd     lda #$2e
        sta dh_file
@fo     lda #0
        sta dhdr+60
        sta dhdr+61
        sta dhdr+62
        sta dhdr+63
        lda $dc04               ; the tape's id
        eor $d012
        sta tid
        rts
@sg     byte $2c,$3a,$2a,$3f,$3d,$22,$40

; ------------------------------------------------------------
; packit  the payload (n bytes in bank 0): its crc, the stream or not
;   out: stored, sbeg (3), slenz (2), crcp, crcs
; ------------------------------------------------------------
packit  lda n
        sta dlen
        lda n+1
        sta dlen+1
        lda #<b_read
        ldx #0
        jsr bar
        ldx #r_note
        lda plain
        beq @p
        lda #<m_make
        ldy #>m_make
        bne @p1                 ; (always)
@p      lda #<m_pack
        ldy #>m_pack
@p1     jsr askat
        lda cnum
        clc
        adc #1
        pha
        lda cnum+1
        adc #0
        tax
        pla
        jsr prdec
        lda #<m_pack2
        ldy #>m_pack2
        jsr print
        lda lba
        ldx lba+1
        jsr prdec
        lda #<m_pack3
        ldy #>m_pack3
        jsr print
        lda secs
        ldx secs+1
        jsr prdec
        lda #13
        jsr chrout
        sei
        lda #0
        sta $a0
        sta $a1
        sta $a2
        cli
        sta $c6
        jsr fast                ; (the crcs as well as the packer)
        jsr hide
        jsr whole
        jsr crcreu
        lda crc
        sta crcp
        lda crc+1
        sta crcp+1
        lda plain
        bne @store              ; (it is not to be packed)
        jsr pack
        bcs @store              ; (it does not pack)
        lda total+1             ; no shorter?
        cmp dlen+1
        bcc @fit
        bne @store
        lda total
        cmp dlen
        bcs @store
@fit    lda #<r_buftop          ; does it unpack where it loads? its start past
        sec                     ; the payload's start and the lead
        sbc total
        sta t0
        lda #>r_buftop
        sbc total+1
        sta t1
        lda #<(r_pay+8)
        clc
        adc exl
        sta t2
        lda #>(r_pay+8)
        adc exh
        bcs @store
        sta t3
        lda t0
        cmp t2
        lda t1
        sbc t3
        bcc @store
        lda outbeg
        sta sbeg
        lda outbeg+1
        sta sbeg+1
        lda outbeg+2
        sta sbeg+2
        lda total
        sta slenz
        lda total+1
        sta slenz+1
        lda #0
        beq @c                  ; (always)
@store  jsr whole
        lda #$80
@c      sta stored
        jsr strm
        jsr crcreu
        lda crc
        sta crcs
        lda crc+1
        sta crcs+1
        jsr show
        jsr slow
        lda #13
        jmp chrout

; whole: the payload as it is as the stream.  strm: the stream to xr and xl
whole   lda #0
        sta sbeg
        sta sbeg+1
        sta sbeg+2
        lda dlen
        sta slenz
        lda dlen+1
        sta slenz+1
strm    lda sbeg
        sta xr
        lda sbeg+1
        sta xr+1
        lda sbeg+2
        sta xr+2
        lda slenz
        sta xl
        lda slenz+1
        sta xl+1
        rts

; mkdesc: the chunk's descriptor
mkdesc  ldx #31
        lda #0
@z      sta desc,x
        dex
        bpl @z
        ldx #1
@c      lda cnum,x
        sta ds_num,x
        lda clba,x
        sta ds_lba,x
        lda ccnt,x
        sta ds_cnt,x
        lda slenz,x
        sta ds_len,x
        lda dlen,x
        sta ds_pay,x
        lda crcp,x
        sta ds_crcp,x
        lda crcs,x
        sta ds_crcs,x
        dex
        bpl @c
        lda nd
        sta ds_dat
        lda stored
        sta ds_flg
        lda #<r_buftop
        sec
        sbc slenz
        sta ds_at
        lda #>r_buftop
        sbc slenz+1
        sta ds_at+1
        lda bpu
        sta ds_blu
        lda bpv
        sta ds_blv
        lda bpu+1
        sta ds_b1u
        lda bpv+1
        sta ds_b1v
        rts

; ------------------------------------------------------------
; the REU, and crcs.  reu: command a, xl bytes, the C64's xc, the REU's xr
; ------------------------------------------------------------
reu     pha
        lda #0
        sta rctl
        lda xc
        sta rc64
        lda xc+1
        sta rc64+1
        lda xr
        sta rreu
        lda xr+1
        sta rreu+1
        lda xr+2
        sta rreu+2
        lda xl
        sta rlen
        lda xl+1
        sta rlen+1
        pla
rgo                             ; (init's are done from here too)
        sta rcmd
        bit $d020
@x      rts

; crcreu: crc-16 (ccitt, from $ffff) of xl bytes at xr, to crc
crcreu  lda #$ff
        sta crc
        sta crc+1
@p      jsr nextpg
        beq @x
        ldy #0
@l      lda pbuf,y
        eor crc+1
        tax
        lda crc
        eor crch,x
        sta crc+1
        lda crcl,x
        sta crc
        iny
        cpy pgn
        bne @l
        beq @p                  ; (always)
@x      rts

; nextpg: the next page (or what is left) of xl bytes at xr into pbuf: pgn
;         bytes (0: 256).  z set: none were left
nextpg  lda xl
        ora xl+1
        beq @x
        lda xl
        sta todo
        lda xl+1
        sta todo+1
        beq @part
        lda #0
        beq @a                  ; (always)
@part   lda xl
@a      sta pgn
        sta xl
        cmp #1                  ; (c clear: a whole page)
        lda #0
        bcs @b
        lda #1
@b      sta xl+1
        lda #<pbuf
        sta xc
        lda #>pbuf
        sta xc+1
        lda #fetch
        jsr reu
        lda xr                  ; (a transfer can't go on past 512 KB: the REU's
        beq @on                 ; address comes round to 0 there)
        lda xr+2
        cmp #7
        bne @on
        lda xr+1
        cmp #$ff
        bne @on
        jsr past
@on     lda xr                  ; on
        clc
        adc xl
        sta xr
        lda xr+1
        adc xl+1
        sta xr+1
        bcc @c
        inc xr+2
@c      lda todo
        sec
        sbc xl
        sta xl
        lda todo+1
        sbc xl+1
        sta xl+1
        lda #1
@x      rts

; past: the end of that page of pbuf, from the next bank
past    lda xl
        pha
        lda xl+1
        pha
        lda xr
        pha
        sta xl
        eor #$ff
        clc
        adc #1
        sta xc
        lda #0
        sta xl+1
        sta xr
        sta xr+1
        inc xr+2
        lda #fetch
        jsr reu
        dec xr+2
        lda #$ff
        sta xr+1
        pla
        sta xr
        pla
        sta xl+1
        pla
        sta xl
        rts

dev     byte 8
reuok   byte 0
byhand  byte 0                  ; not 0: the processor can't be brought to 1 MHz
reutop  byte 8                  ; the bank a stream has to end before
depth   byte 32                 ; places the packer looks at for each match
isimg   byte 0
leave   byte 0                  ; 1: unused blocks are left out
plain   byte 0                  ; 1: nothing is packed
pkh     byte 0                  ; hours
selfx   byte 0
spd     byte 0
spb     byte 0                  ; the speed's codes, its data's pulse set
spm     byte 0
side    byte 0                  ; minutes a side (0: no end)
sideu   word 0                  ; seconds used of it
sidet   word 0                  ;         on the sides before
dkind    byte 0
trks    byte 0
secs    word 0
wk      byte 0,0                ; the walk: track, sector
lba     word 0
cnum    word 0
clba    word 0                  ; the chunk's first sector, sectors, data
ccnt    word 0
nd      byte 0
held    byte 0
last    byte 0
nbad    word 0
bpf     byte 0,0                ; blank patterns: seen, first byte, the others
bpu     byte 0,0                ; (the second: on track 1)
bpv     byte 0,0
stored  byte 0
sbeg    byte 0,0,0
slenz   word 0
dlen    word 0
crc     word 0
crcp    word 0
crcs    word 0
pgn     byte 0
todo    word 0
yn      byte 0
yn2     byte 0
val2    byte 0
tid     byte 0
seq     word 0

; ($05, white: the answer after a question; $96 red, $99 green, $9e yellow)
m_noreu                         ; (findreu's two: the menu says one thing)
m_odd
m_need  byte $96
        text "No 512 KB REU: F1 and F3 need one"
        byte 0
m_ready text "REU ready"
        byte 0
m_turbo text ".  Turbo: "
        byte 0
m_ult   text "Ultimate"
        byte 0
m_scpu  text "SuperCPU"
        byte 0
m_c128  text "C128, 2 MHz"
        byte 0
m_cham  text "Chameleon"
        byte 0
m_card  text "65C02 card"
        byte 0
m_mega  text "MEGA65 or C65"
        byte 0
turbos  byte <m_ult,>m_ult,<m_scpu,>m_scpu,<m_c128,>m_c128,<m_cham,>m_cham,<m_card,>m_card,<m_mega,>m_mega
m_more  text "Press a key for more"
        byte 0
m_key   text "Press a key for the menu"
        byte 0
m_drive text "Drive ("
        byte 0
m_drv2  text ")? "
        byte 5,0
m_found text "Found: "
        byte 5,0
m_k41   text "1541 disk, "
        byte 0
m_k71   text "1571 disk, "
        byte 0
m_k81   text "1581 disk, "
        byte 0
m_knat  text "CMD native, "
        byte 0
kinds   byte <m_k41,>m_k41,<m_k71,>m_k71,<m_k81,>m_k81,<m_knat,>m_knat
m_trks  text " tracks"
        byte 0
spds    byte <m_sp1,>m_sp1,<m_sp2,>m_sp2,<m_sp3,>m_sp3,<m_sp4,>m_sp4
m_sp1   text "Safe"
        byte 0
m_sp2   text "Normal"
        byte 0
m_sp3   text "Fast"
        byte 0
m_sp4   text "Turbo"
        byte 0
m_selfx text ", restores itself"
        byte 0
m_yes   text "Yes"
        byte 0
m_no    text "No"
        byte 0
m_part  text "Which partition ("
        byte 0
m_part2 text ")? "
        byte 5,0
m_nopar byte $96
        text "Not a partition with a disk in it"
        byte 0
m_unus  text "Leave out unused blocks?  Y/N"
        byte 0
m_count text "Counting its blocks"
        byte 0
m_est   text " blocks: at most "
        byte 0
m_est2  text " min of tape"
        byte 0
m_byh   byte $96
        text "Set the computer to 1 MHz for a backup"
        byte 0
m_scno  byte $96
        text "Switch the SuperCPU off to use a tape"
        byte 0
m_self  text "A self-restoring tape?    Y/N"
        byte 0
m_paky  text "Pack it? (RETURN: yes)    Y/N"
        byte 0
m_pakn  text "Pack it? (RETURN: no)     Y/N"
        byte 0
m_1mhz  byte $9e
        text "No turbo"
        byte 0
m_2mhz  byte $9e
        text "At 2 MHz"
        byte 0
m_slow  text ": packing can take "
        byte 0
m_hour  text " hour"
        byte 0
m_speed text "The tape's speed"
        byte 13
        text "1 Safe  2 Normal  3 Fast  4 Turbo"
        byte 0
m_side  text "Minutes a side (0: no end)"
        byte 0
m_name  text "Name on tape (RETURN: the disk's)"
        byte 13,$3f,$20,5,0
m_wind  byte $9e
        text "Wind the tape to where it is to start,"
        byte 13
        text "then press STOP on it, and SPACE here."
        byte 0
m_stopk byte $9e
        text "Press STOP on tape first."
        byte 13
        text "(Already up? Then SPACE)"
        byte 0
m_then  text "Then press SPACE."
        byte 0
m_none  byte $96
        text "Stopped. Nothing more is written."
        byte 0
m_rec   byte $9e
        text "Press RECORD and PLAY on tape."
        byte 13,0
m_img   text "Image file ($ for a list)"
        byte 13,$3f,$20,5,0
m_nofil text "No such file"
        byte 0
m_noimg text "Not an image's length"
        byte 0
m_nodrv text "No answer from the drive"
        byte 0
m_gone  byte $96
        text "The drive is off, or has no disk."
        byte 13
        text "RETURN: go on   RUN/STOP: give up"
        byte 0
m_read  text "Reading track "
        byte 0
m_make  text "Making part "
        byte 0
m_pack  text "Packing part "
        byte 0
m_pack2 text ", block "
        byte 0
m_pack3 text " of "
        byte 0
m_pass  text "Pass "
        byte 0
m_at    text "/2 in "
        byte 0
m_out   text " out "
        byte 0
m_write text "Writing tape: "
        byte 0
m_min   text " min "
        byte 0
m_s     text " s"
        byte 0
m_stopd byte $96
        text "The tape stopped."
        byte 0
m_full  text "Has it run to its end?   Y/N"
        byte 0
m_again text "Then this part is written again."
        byte 0
m_done  byte $99,$ba
        text " Done. The backup is on tape."
        byte 0
m_check text "F7 on the menu checks the tape"
        byte 0
m_bad   text " unreadable blocks written as zeros"
        byte 0
