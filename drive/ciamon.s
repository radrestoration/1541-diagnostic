; Passive 1570/1571 CIA timer observation. Do not write registers or read ICR.
.include "../inc/drive.inc"
.segment "CODE"
        php
        sei
        lda #0
        sta DRV_DONE
        lda $400E
        sta DRV_RESULT
        lda $400F
        sta DRV_RESULT+1
        lda $4004
        sta DRV_RESULT+2
        lda $4005
        sta DRV_RESULT+3
        lda $4006
        sta DRV_RESULT+4
        lda $4007
        sta DRV_RESULT+5
        ldy #24
@delay: ldx #0
@inner: dex
        bne @inner
        dey
        bne @delay
        lda $4004
        sta DRV_RESULT+6
        lda $4005
        sta DRV_RESULT+7
        lda $4006
        sta DRV_RESULT+8
        lda $4007
        sta DRV_RESULT+9
        lda $400E
        sta DRV_RESULT+10
        lda $400F
        sta DRV_RESULT+11
        lda #$A5
        sta DRV_DONE
        plp
        rts
