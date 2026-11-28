; Timed mechanical exercises. The host first seeks to track 18 for stepping.
; Parameter 0: 0 = half-step out and back, 1 = in and back, 2 = motor pulse.
.include "../inc/drive.inc"

saved_port = DRV_PARAM+1
phase_port = DRV_PARAM+2

.segment "CODE"
        php
        sei
        lda #0
        sta DRV_DONE
        lda $1C00
        sta saved_port
        ora #$04
        sta $1C00
        jsr delay
        lda DRV_PARAM
        cmp #2
        beq restore
        lda saved_port
        and #3
        ldx DRV_PARAM
        bne @in
        clc
        adc #3
        bne @phase
@in:    clc
        adc #1
@phase: and #3
        sta phase_port
        lda saved_port
        and #$FC
        ora #$04
        ora phase_port
        sta $1C00
        jsr delay
        lda saved_port
        ora #$04
        sta $1C00
        jsr delay
restore:
        lda saved_port
        sta $1C00
        lda #$A5
        sta DRV_DONE
        plp
        rts

delay:  ldy #200
@outer: ldx #0
@inner: dex
        bne @inner
        dey
        bne @outer
        rts
