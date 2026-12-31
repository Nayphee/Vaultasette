; ------------------------------------------------------------
; side    the end of a side: what was written last may lie on the tape's leader,
;         or past its end, and nothing tells while it is written. so before the
;         next tape goes in the last parts are read back, and the next one goes
;         on with the first that did not come through. it lies behind the fast
;         reader (dtbuild.py); vfy.asm is the part that reads
;   where each chunk's reading began is kept in the REU's bank 0, from $f000 on
;   (the payload ends before): 8 bytes a chunk (328 at most): the walk, lba,
;   nbad, and the seconds of the side when it went to tape
; ------------------------------------------------------------
wback   = 240                   ; read back: so many seconds of tape or more,
mostb   = 60                    ; but no more parts than this
late    = 300                   ; the last side too, if it ends so near its end
nolimit = 1500                  ; (no length given: if it is as long as this)

; skeep: where chunk cnum begins
skeep1  lda cnum
        ldx cnum+1
        jsr sat
        ldx #1
@c      lda wk,x
        sta sbuf,x
        lda lba,x
        sta sbuf+2,x
        lda nbad,x
        sta sbuf+4,x
        lda sideu,x
        sta sbuf+6,x
        dex
        bpl @c
        lda #stash
        jmp reu
; sktime: when it goes to tape (on another side than it seemed, perhaps)
sktime1 lda cnum
        ldx cnum+1
        jsr sat
        lda xr
        ora #6
        sta xr
        lda #<sideu
        sta xc
        lda #>sideu
        sta xc+1
        lda #2
        sta xl
        lda #stash
        jmp reu
; sat: xr, xc, xl for chunk a/x's 8 bytes and sbuf
sat     sta xr
        stx xr+1
        ldy #3
@l      asl xr
        rol xr+1
        dey
        bne @l
        lda xr+1
        ora #$f0
        sta xr+1
        lda #0
        sta xr+2
        sta xl+1
        lda #8
        sta xl
        lda #<sbuf
        sta xc
        lda #>sbuf
        sta xc+1
        rts

; sendck: the disk's last part is out: read the side's end back? (back here: no)
sendck1 lda #<nolimit
        sta t0
        lda #>nolimit
        sta t1
        ldy side
        beq @c
        lda #<(0-late)          ; minutes * 60 - late
        sta t0
        lda #>(0-late)
        sta t1
@m      lda t0
        clc
        adc #60
        sta t0
        bcc @n
        inc t1
@n      dey
        bne @m
@c      lda sideu
        cmp t0
        lda sideu+1
        sbc t1
        bcs @y
        rts
@y      lda #1
        byte $2c
; turn: the side is full, or has run out. chunk cnum is the next one
turn1   lda #0
        sta send
        lda cnum
        sta sx
        lda cnum+1
        sta sx+1
        cmp sfirst+1            ; (not one of its parts was finished)
        bne @l
        lda cnum
        cmp sfirst
        bne @l
        jmp @none
@l      lda sx                  ; from which one on: wback seconds or more
        cmp sfirst
        bne @b
        lda sx+1
        cmp sfirst+1
        beq @go
@b      lda sx
        bne @b1
        dec sx+1
@b1     dec sx
        lda sx
        ldx sx+1
        jsr sat
        lda #fetch
        jsr reu
        lda sideu
        sec
        sbc sbuf+6
        sta t0
        lda sideu+1
        sbc sbuf+7
        sta t1
        bne @go
        lda t0
        cmp #wback
        bcs @go
        lda cnum
        sec
        sbc sx
        cmp #mostb
        bcc @l
@go     ldx #1                  ; the minutes of that, and one more
@m      inx
        lda t0
        sec
        sbc #60
        sta t0
        lda t1
        sbc #0
        sta t1
        bcs @m
        stx smin
        lda #2                  ; the restorer in our place, with vfy.asm for its
        sta blob+blobimg+rmode-$0800
        jsr mvout               ; start (as dorest)
        lda #>(sideov-$0100)
        sta mover+mvo+1-moveit
        lda #<vstart
        sta mover+mvx+1-moveit
        lda #>vstart
        sta mover+mvx+2-moveit
        ldx #1                  ; what it is told (vfy.asm)
@p      lda sx,x
        sta vpar,x
        lda cnum,x
        sta vpar+2,x
        lda sfirst,x
        sta vpar+4,x
        lda seqb,x
        sta vpar+6,x
        dex
        bpl @p
        lda tid
        sta vpar+8
        lda smin
        sta vpar+9
        lda #<sback
        sta cbj+1
        lda #>sback
        sta cbj+2
        jmp dogo
@none   lda #2
        bne sres                ; (always)

; sback: and back: vpar: 0 not read, 1 read; the first part that is missing; the
;   first one read
sback   lda #<menu
        sta cbj+1
        lda #>menu
        sta cbj+2
        lda vpar+1
        sta sx
        lda vpar+2
        sta sx+1
        lda vpar+3
        sta sfrom
        lda vpar+4
        sta sfrom+1
        lda vpar
sres    sta sst
        cmp #1
        beq @s
        lda cnum                ; (all of them, for what is known)
        sta sx
        lda cnum+1
        sta sx+1
@s      lda sx
        cmp cnum
        bne @lost
        lda sx+1
        cmp cnum+1
        bne @lost
        lda send
        beq @side
        jmp maind
@lost   lda #1
        sta slost
        bne @page               ; (always)
@side   lda #0
        sta slost
@page   jsr pgdeck
        inc sidn
        ldx #8
        lda #<m_side1
        ldy #>m_side1
        jsr askat
        lda sidn
        ldx #0
        jsr prdec
        lda sst
        bne @r
        lda #<m_unread
        ldy #>m_unread
        bne @w                  ; (always)
@r      lda sx                  ; (nothing on it)
        cmp sfirst
        bne @some
        lda sx+1
        cmp sfirst+1
        bne @some
        lda #<m_empty
        ldy #>m_empty
@w      jsr print
        jmp @to
@some   lda sx                  ; how many were read, and good
        sec
        sbc sfrom
        bne @some1
        lda sx+1                ; (none: more than 255 cannot be)
        cmp sfrom+1
        bne @many
        lda #<m_one
        ldy #>m_one
        jsr print
        lda sx
        ldx sx+1
        jsr prone
        lda #<m_bad1
        ldy #>m_bad1
        bne @w                  ; (always)
@some1  cmp #1
        bne @many
        lda #<m_one
        ldy #>m_one
        jsr print
        lda sx
        ldx sx+1
        jsr prdec
        lda #<m_good0
        ldy #>m_good0
        bne @w                  ; (always)
@many   lda #<m_parts
        ldy #>m_parts
        jsr print
        lda sfrom
        ldx sfrom+1
        jsr prone
        lda #<m_upto
        ldy #>m_upto
        jsr print
        lda sx
        ldx sx+1
        jsr prdec
        lda #<m_good1
        ldy #>m_good1
        jsr print
@to     ldx #9
        lda #<m_next
        ldy #>m_next
        jsr askat
        lda sx
        ldx sx+1
        jsr prone
        lda #<m_next2
        ldy #>m_next2
        jsr print
        lda sidet
        clc
        adc sideu
        sta sidet
        lda sidet+1
        adc sideu+1
        sta sidet+1
        lda #0
        sta sideu
        sta sideu+1
        lda sx
        sta sfirst
        lda sx+1
        sta sfirst+1
        jsr waitrec
        lda #1
        sta newside
        lda slost
        bne @back
        jsr pgwork              ; what has been made goes there
        jmp mainw
@back   lda sx                  ; the walk back to where that one began
        sta cnum
        ldx sx+1
        stx cnum+1
        jsr sat
        lda #fetch
        jsr reu
        ldx #1
@c      lda sbuf,x
        sta wk,x
        lda sbuf+2,x
        sta lba,x
        sta clba,x
        dex
        bpl @c
        lda #0
        sta held
        sta last
        jsr pgwork
        lda isimg
        beq @nb
        jsr clall               ; (a file has no way back: from its start)
        jsr opencmd
        bcs @nd
        jsr status
        jsr opimg
        lda lba
        sta scnt
        lda lba+1
        sta scnt+1
@f      lda scnt
        ora scnt+1
        beq @nb
        jsr rdsec
        lda scnt
        bne @f1
        dec scnt+1
@f1     dec scnt
        jmp @f
@nb     lda sbuf+4              ; (what could not be read is counted again)
        sta nbad
        lda sbuf+5
        sta nbad+1
        jmp mainr
@nd     jmp nodrv

; prone: a/x and one more: a part's number
prone   clc
        adc #1
        bcc @p
        inx
@p      jmp prdec

sx      word 0                  ; the first part read back, then the first missing
sfrom   word 0                  ; the first part read
scnt    word 0
send    byte 0                  ; not 0: the disk's last part is out
sst     byte 0                  ; 0 not read back, 1 read back, 2 nothing to read
slost   byte 0                  ; not 0: some are written once more
smin    byte 0
sbuf    byte 0,0,0,0,0,0,0,0
m_side1 text "Side "
        byte 0
m_unread text " was not read back."
        byte 0
m_empty text ": no whole part is on it."
        byte 0
m_parts text ": parts "
        byte 0
m_one   text ": part "
        byte 0
m_good0 text " is good."
        byte 0
m_bad1  text " did not come back."
        byte 0
m_upto  text " to "
        byte 0
m_good1 text " are good."
        byte 0
m_next  text "Part "
        byte 0
m_next2 text " goes on the next side or tape."
        byte 0
