; Format and verify one track, from our own knowledge of the 1541 hardware.
; Linked at $0300; the GCR sector headers are built at $0690.
; Parameters at DRV_PARAM: track, ID1, ID2, then the head move (half-steps first,
; bit 7 = outward; $FF = knock against the stop, ending on track 1).
; Results: +0 status (FMT_*), +1 sectors verified (the failing sector on error).
; The track is erased, written (empty sectors) and read back once: no retries.
; The motor is left running. Not safe to use DOS until the head is back where
; DOS left it.
.macpack longbranch
.include "../inc/drive.inc"
.include "format.inc"

track  = DRV_PARAM
id1    = DRV_PARAM+1
id2    = DRV_PARAM+2
move   = DRV_PARAM+3
status = DRV_RESULT
sector = DRV_RESULT+1
count  = DRV_RESULT+2          ; sectors on this track
gap    = DRV_RESULT+3          ; bytes after each data block
raw    = DRV_RESULT+4          ; 8 header bytes before GCR coding
tmp    = DRV_RESULT+12
left   = DRV_RESULT+13
tries  = DRV_RESULT+14
bits   = DRV_RESULT+15
nbits  = DRV_RESULT+16
saved_pcr = DRV_RESULT+17
special = DRV_RESULT+18        ; this sector's data block carries the start of a BAM
next    = DRV_RESULT+19        ; where the next sector's header starts
headers = $0700                ; 21 x 5 bytes, then the tail; drvformat.cfg stops the code here
tail    = headers+105

port  = $1c00
data  = $1c01
ddr   = $1c03
pcr   = $1c0c

.macro BYTE_WAIT
:       bvc :-
        clv
.endmacro

.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        sta status
        sta sector
        lda pcr
        sta saved_pcr
        ora #$ee                ; read mode, byte ready drives SO
        sta pcr
        lda #0
        sta ddr
        jsr motor_zone
        jsr position
        jsr build_headers
        lda port
        and #$10                ; write-protect sense: 0 = protected
        bne :+
        lda #FMT_PROTECTED
        jmp finish
:       jsr set_special
        jsr write_track
        jsr set_special
        jsr verify_track
finish: sta status
        lda saved_pcr
        sta pcr
        lda #$a5
        sta DRV_DONE
        plp
        rts

; Speed zone and sector count for the track; spin up if the motor was off.
motor_zone:
        ldx #0
        lda track
        cmp #31
        bcs @set
        inx
        cmp #25
        bcs @set
        inx
        cmp #18
        bcs @set
        inx
@set:   lda zone_sectors,x
        sta count
        lda zone_gap,x
        sta gap
        lda port
        pha
        and #$9f
        ora zone_bits,x
        ora #4
        sta port
        pla
        and #4
        bne @done
        lda #20                 ; ~0.5 s
        sta left
@spin:  jsr settle
        dec left
        bne @spin
@done:  rts

position:
        lda move
        beq @done
        cmp #$ff
        bne @n
        lda port                ; knock: 88 + phase steps out ends on phase 0
        and #3
        clc
        adc #88
        ora #$80
        sta move
@n:     and #$7f
        sta left
        beq @done
@step:  ldx #1
        bit move
        bpl :+
        ldx #3
:       stx tmp
        lda port
        clc
        adc tmp
        and #3
        sta tmp
        lda port
        and #$fc
        ora tmp
        sta port
        jsr settle
        dec left
        bne @step
        lda #4                  ; let the head stop ringing before writing
        sta left
@rest:  jsr settle
        dec left
        bne @rest
@done:  rts

settle:
        ldy #20
@outer: ldx #0
@inner: dex
        bne @inner
        dey
        bne @outer
        rts

; A header is $08, checksum, sector, track, ID2, ID1, $0F, $0F: ten GCR bytes. The
; last four raw bytes are the same in every sector, so each sector keeps five coded
; bytes in `headers`, and the shared tail (five bytes) follows them at `tail`.
build_headers:
        lda #0
        sta sector
        tax                     ; index into headers
@sec:   lda #$08
        sta raw
        lda sector
        sta raw+2
        lda track
        sta raw+3
        eor sector
        eor id2
        eor id1
        sta raw+1
        jsr encode4
        inc sector
        lda sector
        cmp count
        bne @sec
        lda id2
        sta raw
        lda id1
        sta raw+1
        lda #$0f
        sta raw+2
        sta raw+3
        ldx #tail-headers

; Raw bytes raw..raw+3 as five GCR bytes at headers,x (X moves on).
encode4:
        lda #8                  ; shift 5-bit codes into whole bytes
        sta nbits
        ldy #0
@raw:   lda raw,y
        lsr
        lsr
        lsr
        lsr
        jsr emit
        lda raw,y
        and #$0f
        jsr emit
        iny
        cpy #4
        bne @raw
        rts

; append the GCR code for nybble A to headers,x (keeps Y)
emit:
        sty tmp
        tay
        lda gcr,y
        ldy tmp
        asl
        asl
        asl
        sta tmp
        lda #5
        sta left
@bit:   asl tmp
        rol bits
        dec nbits
        bne :+
        lda bits
        sta headers,x
        inx
        lda #8
        sta nbits
:       dec left
        bne @bit
        rts

; Sector 18/0, the first sector written and checked on track 18, carries the start of
; a BAM, which DOS wants before it will make the directory.
set_special:
        lda #0
        ldx track
        cpx #18
        bne :+
        lda #1
:       sta special
        rts

; Write Y groups of five bytes from gtab at X. Each group is a straight run, so the
; changeover between calls is short enough for the byte rate.
put_groups:
@g:     BYTE_WAIT
        lda gtab,x
        sta data
        BYTE_WAIT
        lda gtab+1,x
        sta data
        BYTE_WAIT
        lda gtab+2,x
        sta data
        BYTE_WAIT
        lda gtab+3,x
        sta data
        BYTE_WAIT
        lda gtab+4,x
        sta data
        dey
        bne @g
        rts

; The same, comparing what is read: C=1 on a difference.
check_groups:
@g:     BYTE_WAIT
        lda data
        cmp gtab,x
        bne @bad
        BYTE_WAIT
        lda data
        cmp gtab+1,x
        bne @bad
        BYTE_WAIT
        lda data
        cmp gtab+2,x
        bne @bad
        BYTE_WAIT
        lda data
        cmp gtab+3,x
        bne @bad
        BYTE_WAIT
        lda data
        cmp gtab+4,x
        bne @bad
        dey
        bne @g
        clc
        rts
@bad:   sec
        rts

; Write Y bytes of A (Y = 0: 256). 
put_run:
        BYTE_WAIT
        sta data
        dey
        bne put_run
        rts

; Erase the whole track, then lay down every sector.
write_track:
        lda pcr
        and #$1f
        ora #$c0                ; write mode
        sta pcr
        lda #$ff
        sta ddr
        clv
        ldx #33                 ; 8448 bytes: more than one turn in any zone
        ldy #0
        lda #$55
@erase: jsr put_run
        dex
        bne @erase
        stx sector              ; 0
        stx tmp                 ; header offset
@sec:   lda #$ff
        ldy #5
        jsr put_run
        ldx tmp
        ldy #5
@head:  BYTE_WAIT
        lda headers,x
        sta data
        inx
        dey
        bne @head
        stx tmp
        ldx #tail-headers
        ldy #5
@tail1: BYTE_WAIT
        lda headers,x
        sta data
        inx
        dey
        bne @tail1
        lda #$55
        ldy #9
        jsr put_run
        lda #$ff
        ldy #5
        jsr put_run
        lda special
        bne @bam
        ldx #0                  ; first group, then 64 repeated ones
        ldy #1
        jsr put_groups
        ldx #10
        ldy #64
        jsr put_groups
        jmp @tail
@bam:   ldx #5                  ; groups 0, 1-63, 64 (tools/mkgcr.py)
        ldy #1
        jsr put_groups
        ldx #10
        ldy #63
        jsr put_groups
        ldx #15
        ldy #1
        jsr put_groups
@tail:  lda #0                  ; only the first sector is special
        sta special
        lda #$55
        ldy gap
        jsr put_run
        inc sector
        lda sector
        cmp count
        jne @sec
        BYTE_WAIT               ; let the last byte leave
        lda pcr
        ora #$e0
        sta pcr
        lda #0
        sta ddr
        rts

; C=0 once a sync has passed and the first byte is next; C=1 if none turns up.
find_sync:
        ldx #0
        ldy #0
        lda #3
        sta left
@gap:   bit port                ; leave any sync we are already in
        bmi @wait
        dex
        bne @gap
        dey
        bne @gap
        dec left
        bne @gap
        sec
        rts
@wait:  bit port
        bpl @found
        dex
        bne @wait
        dey
        bne @wait
        dec left
        bne @wait
        sec
        rts
@found: bit port                ; to the end of the sync mark
        bpl @found
        lda data
        clv
        clc
        rts

; Compare the ten bytes at headers + tmp. Z=1 if they match.
match_header:
        ldx tmp
        ldy #5
@h1:    BYTE_WAIT
        lda data
        cmp headers,x
        bne @done
        inx
        dey
        bne @h1
        stx next
        ldx #tail-headers
        ldy #5
@h2:    BYTE_WAIT
        lda data
        cmp headers,x
        bne @done
        inx
        dey
        bne @h2
@done:  rts

verify_track:
        clv
        lda #0
        sta sector
        sta tmp
        lda #90                 ; sync marks to search for sector 0: two turns
        sta tries
@first: jsr find_sync
        bcs @nosync
        jsr match_header
        beq @data
        dec tries
        bne @first
        lda #FMT_NO_HEADER
        rts
@nosync:
        lda #FMT_NO_SYNC
        rts
@next:  jsr find_sync
        bcs @nosync
        jsr match_header
        beq @data
        lda #FMT_BAD_HEADER
        rts
@data:  lda next
        sta tmp
        jsr find_sync
        bcs @nosync
        lda special
        bne @bam
        ldx #0
        ldy #1
        jsr check_groups
        bcs @bad
        ldx #10
        ldy #64
        jsr check_groups
        bcs @bad
        jmp @done
@bam:   ldx #5
        ldy #1
        jsr check_groups
        bcs @bad
        ldx #10
        ldy #63
        jsr check_groups
        bcs @bad
        ldx #15
        ldy #1
        jsr check_groups
        bcs @bad
@done:
        lda #0
        sta special
        inc sector
        lda sector
        cmp count
        bne @next
        lda #FMT_OK
        rts
@bad:   lda #FMT_BAD_DATA
        rts

zone_bits:    .byte $00, $20, $40, $60
zone_sectors: .byte 17, 18, 19, 21
zone_gap:     .byte 6, 9, 14, 6      ; leaves about 2% for a fast motor
gcr:    .byte $0a,$0b,$12,$13,$0e,$0f,$16,$17,$09,$19,$1a,$1b,$0d,$1d,$1e,$15

.include "format_tables.inc"
