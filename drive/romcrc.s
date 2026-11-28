; romcrc -- runs inside the drive (6502 @ $0300), started with M-E.
; CRC-16/CCITT-FALSE (poly $1021, init $FFFF, MSB first) over N blocks of
; 2K of drive ROM, table driven (~0.5 s per 16K).
;
; in : DRV_PARAM+0 = first page (high byte) of the first block ($C0 or $80)
;      DRV_PARAM+1 = number of 2K blocks (1..8)
; out: DRV_RESULT   = one CRC word (lo,hi) per block
;      DRV_DONE     = $A5 when finished
; The two 256-byte lookup tables are built at $0500/$0600 (drive buffers 2
; and 3, unused while no files are open). Absolute addressing only (no drive
; zero page); ends with RTS so the DOS regains control.
.include "../inc/drive.inc"

THI    = $0500
TLO    = $0600
crchi  = DRV_PARAM+2
crclo  = DRV_PARAM+3
pages  = DRV_PARAM+4
blk    = DRV_PARAM+5
outidx = DRV_PARAM+6

.segment "CODE"
start:
        sei                     ; the DOS must not interrupt (or reset our stack on ATN)
        lda #0
        sta DRV_DONE
        sta blk
        sta outidx
        ; --- build tables: for i=0..255: c = i<<8; 8x { c = c<<1 ^ ($1021 if msb) }
        tax                     ; X = 0
mktab:  lda #0
        sta crclo
        stx crchi
        ldy #8
mkbit:  asl crclo
        rol crchi
        bcc mknx
        lda crchi
        eor #$10
        sta crchi
        lda crclo
        eor #$21
        sta crclo
mknx:   dey
        bne mkbit
        lda crchi
        sta THI,x
        lda crclo
        sta TLO,x
        inx
        bne mktab
        ; --- checksum
        lda DRV_PARAM+0
        sta rd+2                ; patch operand high byte
nextblk:
        lda #$FF
        sta crchi
        sta crclo
        lda #8
        sta pages
pgloop: ldy #0
byloop:
rd:     lda $C000,y             ; operand high byte patched above
        eor crchi
        tax
        lda crclo
        eor THI,x
        sta crchi
        lda TLO,x
        sta crclo
        iny
        bne byloop
        inc rd+2
        dec pages
        bne pgloop
        ldx outidx
        lda crclo
        sta DRV_RESULT,x
        lda crchi
        sta DRV_RESULT+1,x
        inx
        inx
        stx outidx
        inc blk
        lda blk
        cmp DRV_PARAM+1
        bne nextblk
        lda #$A5
        sta DRV_DONE
        cli
        rts
