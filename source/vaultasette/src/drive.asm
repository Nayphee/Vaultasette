; ------------------------------------------------------------
; the drive's part of the fast writer (fast.asm): for a 1541, 1570 or 1571
; it runs as a job ($e0) in buffer 2, so the DOS has the motor on and the head
; on the track. the C64 clocks every bit both ways, and may take its time
; (bad lines, an interrupt): the drive answers each edge of CLK within 14
; cycles. ATN ends it at any moment: the KERNAL's next command does
;
; a command: 0         the end of the track
;            1         a sector: 8 bytes of its header as they lie on the disk
;                      and 325 of its data block; found, and written over
;            $80 + n   n sectors read as they pass: back come for each 2
;                      bytes of its header and 2 sums of its data
; ------------------------------------------------------------
dport   = $1800         ; bits 0 DATA, 2 CLK, 7 ATN in; 1 DATA out
rbyte   = $1c01
res     = $0300         ; (84) the sums
hdr     = $03b3         ; a packet: the header, then the block's first 69 bytes
blk     = $0400         ; and its other 256
cnt     = $0360         ; (what lies between the sums and the packet is free)
cnt2    = $0361
xs      = $0362
oldbt   = $0363
olds2   = $0364
bt      = $1b           ; (both put back)
s2      = $3b
        *=$0500
        lda #2                  ; busy: DATA down, long enough to be seen
        sta dport
        lda bt
        sta oldbt
        lda s2
        sta olds2
;       (the C64 looks for it 3 ms after the job is asked for: it must outlast
;       that at 2 MHz, for a job that starts at once, its head there already)
        ldx #0
        ldy #10
dl      dex
        bne dl
        dey
        bne dl
cmd     lda #0                  ; ready
        sta dport
        ldy #$ff
        lda #>$0300
        jsr recv
        cmp #0
        beq done
        bpl cs
        jmp vfy
cs
        ldy #<hdr
        lda #>hdr
        jsr recv
        lda #>blk
        jsr recv                ; (y: 0)
        lda #2
        sta dport
        jsr write
        jmp cmd
done    ldx #1
        byte $2c
abort   ldx #2                  ; (ATN: whatever it was doing)
        lda oldbt
        sta bt
        lda olds2
        sta s2
        lda #0
        sta dport
        txa
        jmp $f969

rab     jmp abort
; recv: bytes to page a, from y to the page's end. a: the last
recv    sta rto+2
rb      ldx #4
;bits
        dex
        bne r0
        lda bt
rto     sta $0300,y
        iny
        bne rb
        rts

; write: the sector whose header is at hdr. not there: its sums will say so.
;        a protected disk is left alone here, not by the drive: this must stay
write   lda $1c00
        and #$10
        beq nf
        ldx #45
w0      jsr sync
        bcs nf
        ldy #$f8
w1      bvc w1
        clv
        lda rbyte
        cmp hdr-$f8,y
        bne w2
        iny
        bne w1
        ldx #9                  ; the rest of it and the gap, as the DOS does
w3      bvc w3
        clv
        dex
        bne w3
        lda #$ff
        sta $1c03
        lda $1c0c
        and #$1f
        ora #$c0
        sta $1c0c
        lda #$ff
        ldx #5
        sta rbyte
        clv
w4      bvc w4
        clv
        dex
        bne w4
        ldy #<(hdr+8)
w5      lda $0300,y
w6      bvc w6
        clv
        sta rbyte
        iny
        bne w5
w7      lda blk,y
w8      bvc w8
        clv
        sta rbyte
        iny
        bne w7
w9      bvc w9
        lda $1c0c
        ora #$e0
        sta $1c0c
        lda #0
        sta $1c03
        rts
w2      dex
        bne w0
nf      rts

; sync: the next one. c set: none came.  keeps x
sync    lda #16
        sta cnt
        ldy #0
sy      bit $1c00
        bpl sy2
        dey
        bne sy
        dec cnt
        bne sy
        sec
        rts
sy2     lda rbyte
        clv
        clc
        rts

; vfy: the sums of the sectors as they pass
vfy     asl a
        asl a
        sta cnt2                ; (bytes: 4 a sector)
        lda #2
        sta dport
        ldx #0
        beq v0                  ; (always)
vs      jmp send
v0      jsr sync
        bcs vs
v1      bvc v1
        clv
        lda rbyte
        cmp #$52                ; (a header's first byte)
        bne v0
v2      bvc v2                  ; (every byte that comes is read: the port holds
        clv                     ; one that is not, and would give it for the next)
        lda rbyte
        sta res,x
v4      bvc v4
        clv
        lda rbyte
        sta res+1,x
        jsr sync
        bcs vs
        stx xs
        ldy #65
        lda #0
        sta s2
        clc
        jmp u2                  ; (323 bytes: the last two of the block mean
v5                              ; nothing, and the DOS cuts the last short)
;sums
        dey
        beq v6
        jmp v5
v6      ldx xs
        sta res+2,x
        lda s2
        sta res+3,x
        inx
        inx
        inx
        inx
        cpx cnt2
        beq send
        jmp v0
; send: 4 bytes for each sector there should be (what x says fell short of
;       that is whatever lay there)
send    ldy #0
        sty dport               ; ready
s0      lda res,y
        iny
        sta bt
        ldx #4
s3      lda dport
        bmi vs2
        and #4
        beq s3
        jsr put
s4      lda dport
        bmi vs2
        and #4
        bne s4
        jsr put
        dex
        bne s3
        cpy cnt2
        bne s0
        ldx #54                 ; the last bit stands: the c64 reads it 58
                                ; cycles after its edge, 101 with a bad line
                                ; in between, and this may run at 2 MHz (152
                                ; us there, 304 at 1). not longer: the c64
                                ; takes DATA for this drive's answer after 350
s5      dex
        bne s5
        jmp cmd
vs2     jmp abort
put     lda #0
        asl bt
        bcc p1
        lda #2
p1      sta dport
        rts
