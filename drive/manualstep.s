; One half-step of the head, left there. Parameter: 0 outward, 1 inward.
; The motor is switched on for the step and left on.
.include "../inc/drive.inc"
.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        lda $1c00
        pha
        and #3
        ldx DRV_PARAM
        bne @in
        clc
        adc #3
        bne @phase
@in:    clc
        adc #1
@phase:
        and #3
        sta DRV_PARAM+1
        pla
        and #$fc
        ora #4
        ora DRV_PARAM+1
        sta $1c00
        ldy #12
@outer: ldx #0
@inner: dex
        bne @inner
        dey
        bne @outer
        lda #$a5
        sta DRV_DONE
        plp
        rts
