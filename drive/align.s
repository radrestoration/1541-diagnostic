; Position the head, then compare header readability at the track and half a track
; inward. Linked at $0400 so it survives DOS jobs and can be uploaded once.
; Parameters at DRV_PARAM: sector count, track, ID2, ID1. DRV_RESULT+15 is the number
; of half-steps to move first, bit 7 = outward: DOS loses its place after a failed
; read, so the head is moved here. It sets the speed zone for the track and leaves the
; motor running. The caller starts on track 18, where DOS left the head, and moves it
; back there before DOS is used again.
; Results: +16/+18 valid captures (centre/between), +19/+21 timeout codes (0, 1 sync,
; 2 bytes), +22/+24 attempts, +25 the last track seen at the centre, of any disk ID
; (zero means none), +26/+28 candidate headers (data blocks excluded). +17, +20, +23
; and +27 are unused.
.include "../inc/drive.inc"
.include "rpm_header.inc"

saved_port = DRV_PARAM+10
phase_index = DRV_PARAM+11
attempts = DRV_PARAM+12
valid = DRV_PARAM+13
capture_error = DRV_PARAM+14
rpm_sync_outer = 16
rpm_capture_via_so = 1
rpm_any_id = 1             ; show the track of any header; count only our ID
rpm_no_match = 1
move = DRV_RESULT+15
candidate = DRV_RESULT+29
saved_pcr = DRV_RESULT+30

.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        sta phase_index
        sta DRV_RESULT+25
        lda $1c0c
        sta saved_pcr
        and #$f1
        ora #$0e
        sta $1c0c
        ldx #$60                ; speed zone: tracks 1-17 fastest
        lda rpm_target_track
        cmp #18
        bcc @zone
        ldx #$40
        cmp #25
        bcc @zone
        ldx #$20
        cmp #31
        bcc @zone
        ldx #0
@zone:  stx valid
        lda $1c00
        and #4
        sta phase_index         ; was the motor already on?
        lda $1c00
        and #$9f
        ora valid
        ora #4
        sta $1c00
        lda phase_index
        bne @step
        lda #20                 ; ~0.5 s to spin up
        sta phase_index
@spin:  jsr settle
        dec phase_index
        bne @spin
@step:  lda move
        and #$7f
        beq @placed
        dec move
        ldx #1                  ; one half-step inward ...
        lda move
        bpl @dir
        ldx #3                  ; ... or outward
@dir:   stx valid
        lda $1c00
        clc
        adc valid
        and #3
        sta valid
        lda $1c00
        and #$fc
        ora valid
        sta $1c00
        jsr settle
        jmp @step
@placed:
        lda #0
        sta phase_index
        lda $1c00
        sta saved_port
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
@between:
        lda rpm_decoded+4       ; a header left from another format has a track
        cmp rpm_target_id2      ; number worth showing, but is not a good one
        bne :+
        lda rpm_decoded+5
        cmp rpm_target_id1
        bne :+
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
        lda phase_index
        bne restore
        lda #2                  ; again, half a track inward
        sta phase_index
        lda saved_port
        clc
        adc #1
        and #3
        sta valid
        lda saved_port
        and #$fc
        ora valid
        sta $1c00
        jsr settle
        jmp next_phase
restore:
        lda saved_port
        sta $1c00
        jsr settle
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
