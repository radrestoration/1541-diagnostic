; Standalone host test harness for read-only GCR byte capture and matching.
.include "../inc/drive.inc"
.include "rpm_header.inc"

.segment "CODE"
        lda #0
        sta DRV_DONE
        jsr rpm_capture_header
        bne @capture_error
        jsr rpm_match_header
        sta rpm_header_status
        lda #0
@capture_error:
        sta DRV_RESULT+15
        lda #$A5
        sta DRV_DONE
        rts

.include "rpm_capture_impl.inc"
.include "rpm_header_impl.inc"
