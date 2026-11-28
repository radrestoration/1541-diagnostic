; Host-tested acquisition prototype, not a cartridge payload. Collect up to
; 32 valid sector headers for one track and disk ID, in arrival order.
; Parameter +0 is the track's sector count (1..21); +1..+3 are track/ID.
; Results +0 count, +1 outcome (0 complete, 1 sync timeout, 2 byte timeout,
; 3 attempt limit, 4 invalid count), +2 invalid headers, +3 invalid sectors,
; +16..+47 accepted sector numbers. Each capture attempt consumes one of 96
; attempts, including invalid GCR/data blocks, so damaged media is bounded.
; No timing is recorded and this does not measure RPM.
.include "../inc/drive.inc"
.include "rpm_header.inc"

seq_limit = DRV_PARAM
seq_attempts = DRV_PARAM+10
seq_count = DRV_PARAM+11
seq_invalid = DRV_PARAM+12
seq_bad_sector = DRV_PARAM+13

.segment "CODE"
        php
        sei
        lda #0
        sta DRV_DONE
        sta seq_attempts
        sta seq_count
        sta seq_invalid
        sta seq_bad_sector
        lda seq_limit
        beq invalid
        cmp #22
        bcs invalid
next:
        inc seq_attempts
        jsr rpm_capture_header
        bne finish
        jsr rpm_decode_header
        beq sector_check
        inc seq_invalid
        jmp retry
sector_check:
        lda rpm_decoded+2
        cmp seq_limit
        bcc accepted
        inc seq_bad_sector
        jmp retry
accepted:
        ldx seq_count
        sta DRV_RESULT+16,x
        inc seq_count
        lda seq_count
        cmp #32
        beq complete
retry:
        lda seq_attempts
        cmp #96
        bcc next
        lda #3
        bne finish
invalid:
        lda #4
        bne finish
complete:
        lda #0
finish:
        sta DRV_RESULT+1
        lda seq_count
        sta DRV_RESULT
        lda seq_invalid
        sta DRV_RESULT+2
        lda seq_bad_sector
        sta DRV_RESULT+3
        lda #$A5
        sta DRV_DONE
        plp
        rts

.include "rpm_capture_impl.inc"
.include "rpm_header_impl.inc"
