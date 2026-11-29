; A = 0 match, 1 illegal GCR, 2 wrong block/identity, 3 bad checksum.
; Uses only the declared RAM and registers. Ignores the last four bits and
; gap/padding, which need not be stable after a sector has been written.
.ifndef rpm_no_match
rpm_match_header:
        jsr rpm_decode_header
        bne @return
        lda rpm_decoded+2
        cmp rpm_target_sector
        bne @wrong
        lda #0
@return:
        rts
@wrong: lda #2
        rts
.endif

; Validate a header's block type, checksum, track and ID without requiring a
; particular sector. On success rpm_decoded+2 holds the sector number.
.ifdef rpm_any_id
; Any header with a legal block type, GCR and checksum; the caller checks
; track and sector.
rpm_decode_header = rpm_decode_identity
.else
rpm_decode_header:
        jsr rpm_decode_identity
        bne @return
        lda rpm_decoded+3
        cmp rpm_target_track
        bne @wrong
        lda #0
@return:
        rts
@wrong: lda #2
        rts
.endif

; Validate a header and disk ID without requiring a particular track.
rpm_decode_identity:
        lda #0
        sta rpm_gcr_bits
        sta rpm_gcr_index
        sta rpm_gcr_out
@byte:
        jsr rpm_gcr_nibble
        bcs @illegal
        asl
        asl
        asl
        asl
        sta rpm_gcr_high
        jsr rpm_gcr_nibble
        bcs @illegal
        ora rpm_gcr_high
        ldx rpm_gcr_out
        sta rpm_decoded,x
        inc rpm_gcr_out
        lda rpm_gcr_out
        cmp #6
        bne @byte
        lda rpm_decoded
        cmp #$08
        bne @wrong
        lda rpm_decoded+1
        eor rpm_decoded+2
        eor rpm_decoded+3
        eor rpm_decoded+4
        eor rpm_decoded+5
        bne @checksum
.ifndef rpm_any_id
        lda rpm_decoded+4
        cmp rpm_target_id2
        bne @wrong
        lda rpm_decoded+5
        cmp rpm_target_id1
        bne @wrong
.endif
        lda #0
        rts
@illegal:
        lda #1
        rts
@wrong: lda #2
        rts
@checksum:
        lda #3
        rts

rpm_gcr_nibble:
        lda #0
        sta rpm_gcr_group
        ldy #5
@bit:   lda rpm_gcr_bits
        bne @shift
        ldx rpm_gcr_index
        lda rpm_raw_header,x
        sta rpm_gcr_shift
        inc rpm_gcr_index
        lda #8
        sta rpm_gcr_bits
@shift: asl rpm_gcr_shift
        rol rpm_gcr_group
        dec rpm_gcr_bits
        dey
        bne @bit
        ldx rpm_gcr_group
        lda rpm_gcr_table,x
        cmp #$FF
        beq @bad
        clc
        rts
@bad:   sec
        rts

rpm_gcr_table:
        .byte $FF,$FF,$FF,$FF,$FF,$FF,$FF,$FF
        .byte $FF,  8,  0,  1,$FF, 12,  4,  5
        .byte $FF,$FF,  2,  3,$FF, 15,  6,  7
        .byte $FF,  9, 10, 11,$FF, 13, 14,$FF
