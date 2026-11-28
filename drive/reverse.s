; Starting at track 35, step inward toward the mechanical stop. DOS must
; recalibrate afterward because the final physical position is unknown.
.include "../inc/drive.inc"

saved_port = DRV_PARAM
step_port = DRV_PARAM+1
steps_left = DRV_PARAM+2

.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        lda $1c00
        sta saved_port
        ora #4
        sta step_port
        sta $1c00
        lda #20
        sta steps_left
@step:  lda step_port
        and #3
        clc
        adc #1
        and #3
        sta step_port
        lda saved_port
        and #$fc
        ora #4
        ora step_port
        sta step_port
        sta $1c00
        jsr delay
        dec steps_left
        bne @step
        lda saved_port
        and #$fc
        sta saved_port
        lda step_port
        and #3
        ora saved_port
        sta $1c00
        lda #$a5
        sta DRV_DONE
        plp
        rts

delay:  ldy #12
@outer: ldx #0
@inner: dex
        bne @inner
        dey
        bne @outer
        rts
