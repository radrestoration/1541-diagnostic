; boot16.s -- reset stub of the 16 KB ROM build. The image is two 8 KB windows,
; $A000-$BFFF (BASIC's place) and $E000-$FFFF (KERNAL's). The program is stored
; packed; this unpacks the resident part to $8000 and, later, the other chunks on
; request. tools/mkrom16.py appends the packed chunks and fills in chunk_table.

CHUNKS = 5

.segment "STUB"                 ; $E000
        jmp reset
        jmp load                ; ROM_LOAD: A = chunk, both ROMs visible

.include "unpack.inc"

reset:  sei
        cld
        ldx #$FF
        txs
        lda #$37                ; port latch first, then make the lines outputs
        sta $01
        lda #$2F
        sta $00
        lda #$36                ; BASIC out, so $A000 reads back what is unpacked there
        sta $01
        lda #0
        jsr load
        jmp ($8000)

load:   tax
        lda dest_hi,x
        sta up_dst+1
        lda #0
        sta up_dst
        txa
        asl
        tax
        lda chunk_table,x
        sta up_src
        lda chunk_table+1,x
        sta up_src+1
        jmp unpack

nmi:    rti

; resident, main overlay, file overlay, speed overlay, drive RAM tests
dest_hi: .byte $80, $10, $10, $10, $09

.segment "VECTORS"              ; $FFF0
chunk_table: .res CHUNKS*2, 0
        .word nmi, reset, nmi
