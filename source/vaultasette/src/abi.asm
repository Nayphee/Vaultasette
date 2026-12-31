; ------------------------------------------------------------
; vaultasette: what the loader, the restorer and the writer agree on
; ------------------------------------------------------------
; block flags (header byte 6)
f_stop  = $04           ; a long pilot follows: the motor may stop
f_chunk = $08           ; a chunk's last block
f_side  = $10           ; the side's last block
f_last  = $20           ; the tape's last block
f_rest  = $40           ; the restorer
f_disk  = $80           ; the disk's own block
; what kind of disk
k_1541  = 0
k_1571  = 1
k_1581  = 2
k_nat   = 3
; the restorer's memory
core    = $0800
dhdr    = $28c0         ; the disk's block (64 bytes, to the page's end: the
desc    = $29e0         ; tape says so); a chunk's descriptor (32 bytes, the same)
gbk     = $2900         ; (192) the way back to the backup program, if that started it
crchi   = $2a00         ; crc tables
crclo   = $2b00
startup = crclo         ; what the restorer needs only until the first chunk is unpacked
ibuf    = crchi         ; a block read meanwhile (the crc tables are made after it)
ggwork  = $2c00         ; 7 pages: the unpacker's; then what is needed to write:
ot      = ggwork        ; each data sector's track, sector (places),
os      = ggwork+$100
inv     = ggwork+$400   ; its place in the payload; the rest is the fast writer's
secbuf  = ggwork+$500   ; (256, and what makes a disk's block of it round it)
pay     = $3300         ; the payload, up to 51,456 bytes
buftop  = $ff00         ; streams end here
maxdata = 200           ; data sectors a chunk
q_first = 40            ; nothing more comes when the tape has been silent for so
                        ; many times 128 frames: before a first block, after one
q_next  = 12
; the disk's block
dh_mag  = dhdr          ; "dt", the format's number. 2: a chunk's blocks are numbered
                        ; from the disk's own + 1 + 16 * the chunk, on whatever
                        ; tape it is; the side's end has the number of the chunk that
                        ; comes next. 1 (up to 1.0): straight on, the side's end too
dh_flg  = dhdr+3        ; bit 0: blocks in the maps were unused: need not be written
dh_kind = dhdr+4
dh_trk  = dhdr+5        ; tracks
dh_secs = dhdr+6        ; (2) sectors (0: 65,536)
dh_chk  = dhdr+8        ; (2) chunks (0: not known when it was written)
dh_name = dhdr+10       ; (16) the disk's name, screen codes
dh_id   = dhdr+26       ; (2) its id, petscii
dh_pnam = dhdr+28       ; (16) its name, petscii, $a0 after it
dh_file = dhdr+44       ; (16) a name for an image file, petscii, 0 after it
; a chunk's descriptor
ds_num  = desc          ; (2) its number, from 0
ds_lba  = desc+2        ; (2) its first sector
ds_cnt  = desc+4        ; (2) sectors covered
ds_dat  = desc+6        ; data sectors
ds_flg  = desc+7        ; bit 7: stored
ds_len  = desc+8        ; (2) the stream's bytes
ds_at   = desc+10       ; (2) where it loads
ds_pay  = desc+12       ; (2) the payload's bytes
ds_crcp = desc+14       ; (2) the payload's crc
ds_crcs = desc+16       ; (2) the stream's
ds_blu  = desc+18       ; a blank sector: its first byte,
ds_blv  = desc+19       ;                 the others
ds_b1u  = desc+20       ; the same for one on track 1 (a 1541's format fills that
ds_b1v  = desc+21       ; track with $00,$01.., the others with $4b,$01..)
