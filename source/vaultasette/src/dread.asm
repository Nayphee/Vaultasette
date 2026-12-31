; ------------------------------------------------------------
; the drive's part of the fast reader (fread.asm): for a 1541, 1570 or 1571
; it runs as a job ($e0) in buffer 2, as the fast writer's does. the C64 says
; which of the track's sectors it wants (64 bytes: want), and gets each as it
; comes by, as it lies on the disk: 8 bytes of its header, 323 of its data
; block. nothing is checked here: the C64 does that
;   the C64 clocks every bit with an edge of CLK, and may take its time: the
; answer is on DATA within 17 cycles, and stays until the next edge. one edge
; more after a sector's last bit: DATA goes down (busy) until the next one is
; here. ATN ends it, whenever it waits for the C64
;   it is over when all have been sent, or when no more are found: DATA is
; let go, and the C64 reads a sector of nothing but zeros
; ------------------------------------------------------------
dport   = $1800         ; bits 0 DATA, 2 CLK, 7 ATN in; 1 DATA out
rbyte   = $1c01
cnt     = $0300
oldbt   = $0301
rpk     = $03b5         ; the sector, to $04ff
want    = $06c0         ; by five bits of gcr and the one before: not 0, it is
                        ; wanted. the first (no sector's): how many there are
bt      = $1b           ; (put back)
        *=$0500
        lda #2                  ; busy, long enough to be seen (drive.asm)
        sta dport
        lda bt
        sta oldbt
        ldx #0
        ldy #10
dl      dex
        bne dl
        dey
        bne dl
        lda #0                  ; ready
        sta dport
        ldy #<want
        lda #>want
        jsr recv
        lda #2
        sta dport
next    ldx #90                 ; two turns of the disk, and no more
nh      dex
        beq none
        jsr sync
        bcs none
n1      bvc n1
        clv
        lda rbyte
        cmp #$52                ; (a header's first byte)
        bne nh
        sta rpk
        ldy #1
n2      bvc n2
        clv
        lda rbyte
        sta rpk,y
        iny
        cpy #8
        bne n2
        lda rpk+3               ; the last bit of its sector's high nibble, and
        lsr a                   ; the low one's five
        lsr a
        tay
        lda want,y
        beq nh
        lda #0
        sta want,y
        jsr sync                ; its block. (none there: it is the next header
        bcs none                ; that goes out, and is no block)
        ldy #0
n3      bvc n3
        clv
        lda rbyte
        sta rpk+8,y
        iny
        bne n3
n4      bvc n4
        clv
        lda rbyte
        sta rpk+8+256,y
        iny
        cpy #323-256
        bne n4
        beq go                  ; (always)
none    jmp done
go      ldy #<rpk
        lda #0
        sta dport               ; ready
;send
o1      bit dport               ; the last bit has been read:
        bmi abort
        beq o1
        lda #2                  ; busy
        sta dport
        lda #4
o2      bit dport               ; (it lets CLK go before it looks)
        bmi abort
        bne o2
        dec want
        beq done
        jmp next
done    lda #1
        byte $2c
abort   lda #2
        ldx oldbt
        stx bt
        ldx #0
        stx dport
        jmp $f969
;recv
;sync
