; Compare header readability at the DOS track and each adjacent half-step.
; Linked at $0400 so it survives DOS jobs and can be uploaded once.
; Parameters at DRV_PARAM: sector count (bit 7 set: leave out the outward half-track
; sample, whose results are then not updated), track, ID2, ID1. Results +16..18 are valid
; captures, +19..21 timeout codes (0, 1 or 2), +22..24 sync attempts,
; +25 is the most recently observed center track (zero means none), and
; +26..28 count candidate headers (data blocks excluded).
; The caller has already positioned the head with a successful DOS read.
.include "../inc/drive.inc"
.include "rpm_header.inc"

saved_port = DRV_PARAM+10
phase_index = DRV_PARAM+11
attempts = DRV_PARAM+12
valid = DRV_PARAM+13
capture_error = DRV_PARAM+14
rpm_sync_outer = 16
rpm_capture_via_so = 1
skip_out = DRV_RESULT+31
candidate = DRV_RESULT+29
saved_pcr = DRV_RESULT+30

.segment "CODE"
        php
        sei
        cld
        lda rpm_target_sector   ; split the flag from the sector count
        and #$80
        sta skip_out
        lda rpm_target_sector
        and #$7f
        sta rpm_target_sector
        lda #0
        sta DRV_DONE
        sta phase_index
        sta DRV_RESULT+25
        lda $1c0c
        sta saved_pcr
        and #$f1
        ora #$0e
        sta $1c0c
        lda $1c00
        sta saved_port
        ora #4
        sta $1c00
        jsr settle
next_phase:
        lda #0
        sta attempts
        sta valid
        sta capture_error
        sta candidate
sample:
        inc attempts
        jsr rpm_capture_header
        beq :+
        sta capture_error
        jmp sample_done
:
        lda #0
        sta rpm_decoded
        jsr rpm_decode_identity
        pha
        lda rpm_decoded
        cmp #7
        beq @data
        inc candidate
@data:  pla
        bne :+
        lda rpm_decoded+3
        beq :+
        cmp #36
        bcs :+
        lda rpm_decoded+2
        cmp #21
        bcs :+
        lda phase_index
        bne @between
        lda rpm_decoded+3
        sta DRV_RESULT+25
        cmp rpm_target_track
        bne :+
        lda rpm_decoded+2
        cmp rpm_target_sector
        bcs :+
        inc valid
        jmp :+
@between:
        inc valid
:
        lda attempts
        cmp #16
        bne sample
sample_done:
        ldx phase_index
        lda valid
        sta DRV_RESULT+16,x
        lda capture_error
        sta DRV_RESULT+19,x
        lda attempts
        sta DRV_RESULT+22,x
        lda candidate
        sta DRV_RESULT+26,x
        inc phase_index
        lda phase_index
        cmp #1
        bne :+
        lda skip_out
        beq :+
        inc phase_index
:
        lda phase_index
        cmp #3
        beq restore
        lda phase_index
        cmp #2
        bne :+
        lda saved_port
        ora #4
        sta $1c00
        jsr settle
:
        lda saved_port
        and #3
        ldx phase_index
        cpx #1
        bne @in
        clc
        adc #3
        bne @phase
@in:    clc
        adc #1
@phase:
        and #3
        sta valid
        lda saved_port
        and #$fc
        ora #4
        ora valid
        sta $1c00
        jsr settle
        jmp next_phase
restore:
        lda saved_port
        ora #4
        sta $1c00
        jsr settle
        lda saved_port
        sta $1c00
        lda saved_pcr
        sta $1c0c
        lda #$a5
        sta DRV_DONE
        plp
        rts

settle:
        ldy #20
@outer: ldx #0
@inner: dex
        bne @inner
        dey
        bne @outer
        rts

.include "rpm_capture_impl.inc"
.include "rpm_header_impl.inc"
