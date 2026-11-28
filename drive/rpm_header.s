; Test harness for the reusable, read-only GCR header matcher. Eight GCR
; bytes and the expected header identity must already be in drive RAM.
.include "../inc/drive.inc"
.include "rpm_header.inc"

.segment "CODE"
        lda #0
        sta DRV_DONE
        jsr rpm_match_header
        sta rpm_header_status
        lda #$A5
        sta DRV_DONE
        rts

.include "rpm_header_impl.inc"
