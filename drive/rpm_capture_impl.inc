; Capture eight bytes after the next complete sync. Preconditions: head is
; positioned, motor is on, VIA2 is in read mode, and interrupts are disabled.
; A = 0 captured, 1 sync timeout, 2 byte-ready timeout. VIA2 port A reads
; clear byte-ready; no hardware register is written. SO mode requires CA2 high.
.ifndef rpm_sync_outer
rpm_sync_outer = 0
.endif
.ifdef rpm_capture_via_so
.macro RPM_READ_SO offset
        .local ready, wait
        clv
        ldy #0
wait:   bvs ready
        dey
        bne wait
        lda #2
        rts
ready:  lda $1c01
        sta rpm_raw_header+offset
.endmacro
.endif
rpm_capture_header:
        ldx #rpm_sync_outer
        ldy #0
@clear_sync:
        bit $1C00
        bmi @sync_setup
        dey
        bne @clear_sync
        dex
        bne @clear_sync
        lda #1
        rts
@sync_setup:
        ldx #rpm_sync_outer
        ldy #0
@sync:
        bit $1C00
        bpl @inside
        dey
        bne @sync
        dex
        bne @sync
        lda #1
        rts
@inside:
        lda $1C01
        ldx #rpm_sync_outer
        ldy #0
@end_sync:
        bit $1C00
        bmi @read_setup
        dey
        bne @end_sync
        dex
        bne @end_sync
        lda #1
        rts
@read_setup:
.ifdef rpm_capture_via_so
        RPM_READ_SO 0
        RPM_READ_SO 1
        RPM_READ_SO 2
        RPM_READ_SO 3
        RPM_READ_SO 4
        RPM_READ_SO 5
        RPM_READ_SO 6
        RPM_READ_SO 7
.else
        ldx #0
@next_byte:
        ldy #0
@ready:
        lda $1C0D
        and #2
        bne @read
        dey
        bne @ready
        lda #2
        rts
@read:  lda $1C01
        sta rpm_raw_header,x
        inx
        cpx #8
        bne @next_byte
.endif
        lda #0
        rts
