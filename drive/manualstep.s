; Parameter: 0/1 step out/in, 2/3 motor on/off.
.include "../inc/drive.inc"
.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        lda $1c00
        pha
        lda DRV_PARAM
        cmp #2
        bcc @step
        pla
        ldx DRV_PARAM
        cpx #2
        bne @motor_off
        ora #4
        bne @write
@motor_off:
        and #$fb
        jmp @write
@step:  pla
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
@write:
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
