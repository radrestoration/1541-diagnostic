; rpm_math.s -- used by the speed test (linked into its overlay).
; Convert a measured revolution in 1 MHz drive CPU cycles to RPM tenths.
; rpm_period is a 24-bit, nonzero cycle count. rpm_low/high are inclusive
; 16-bit limits in RPM tenths. C=1 means zero period or invalid limits.
; C=0 returns the rounded 32-bit result in rpm_value and rpm_class:
; 0 below limits, 1 within limits, 2 above limits.
.export rpm_calculate
.exportzp rpm_period, rpm_low, rpm_high, rpm_value, rpm_class

.segment "ZEROPAGE"
rpm_period: .res 3
rpm_low:    .res 2
rpm_high:   .res 2
rpm_value:  .res 4
rpm_class:  .res 1
remainder:  .res 4
count:      .res 1

; The cartridge links this into the speed-test overlay; host tests use CODE.
.ifdef RPM_OVERLAY
.segment "SPEEDOVERLAY"
.else
.segment "CODE"
.endif
rpm_calculate:
        cld
        lda rpm_period
        ora rpm_period+1
        ora rpm_period+2
        bne :+
        sec
        rts
:
        lda rpm_low+1
        cmp rpm_high+1
        bcc limits_ok
        bne invalid_limits
        lda rpm_low
        cmp rpm_high
        bcc limits_ok
        beq limits_ok
invalid_limits:
        sec
        rts
limits_ok:
        ; 60 seconds * 1,000,000 cycles/second * 10 tenths/RPM.
        lda #<$23C34600
        sta rpm_value
        lda #>$23C34600
        sta rpm_value+1
        lda #$C3
        sta rpm_value+2
        lda #$23
        sta rpm_value+3
        lda #0
        sta remainder
        sta remainder+1
        sta remainder+2
        sta remainder+3
        lda #32
        sta count
divide:
        asl rpm_value
        rol rpm_value+1
        rol rpm_value+2
        rol rpm_value+3
        rol remainder
        rol remainder+1
        rol remainder+2
        rol remainder+3
        jsr compare_remainder
        bcc next
        jsr subtract_period
        inc rpm_value
next:   dec count
        bne divide

        ; Round to nearest tenth; ties round upward.
        asl remainder
        rol remainder+1
        rol remainder+2
        rol remainder+3
        jsr compare_remainder
        bcc classify
        inc rpm_value
        bne classify
        inc rpm_value+1
        bne classify
        inc rpm_value+2
        bne classify
        inc rpm_value+3
classify:
        lda rpm_value+3
        ora rpm_value+2
        bne above
        lda rpm_value+1
        cmp rpm_low+1
        bcc below
        bne check_high
        lda rpm_value
        cmp rpm_low
        bcc below
check_high:
        lda rpm_value+1
        cmp rpm_high+1
        bcc within
        bne above
        lda rpm_value
        cmp rpm_high
        bcc within
        beq within
above:  lda #2
        bne result
below:  lda #0
        beq result
within: lda #1
result: sta rpm_class
        clc
        rts
; C=1 when remainder >= the 24-bit divisor.
compare_remainder:
        lda remainder+3
        bne @greater
        lda remainder+2
        cmp rpm_period+2
        bne @done
        lda remainder+1
        cmp rpm_period+1
        bne @done
        lda remainder
        cmp rpm_period
@done:  rts
@greater:
        sec
        rts

subtract_period:
        sec
        lda remainder
        sbc rpm_period
        sta remainder
        lda remainder+1
        sbc rpm_period+1
        sta remainder+1
        lda remainder+2
        sbc rpm_period+2
        sta remainder+2
        lda remainder+3
        sbc #0
        sta remainder+3
        rts
