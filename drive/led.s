; Switch the activity LED on and off for about two seconds each (on, off, on), then restore port B.
; The DOS is paused while this runs; no stepper, motor or direction bits change.
.segment "CODE"
        php
        sei
        lda $1C00
        pha
        ora #$08
        sta $1C00
        jsr long_delay
        pla
        pha
        and #$F7
        sta $1C00
        jsr long_delay
        pla
        pha
        ora #$08
        sta $1C00
        jsr long_delay
        pla
        sta $1C00
        plp
        rts

long_delay:
        lda #6
@repeat:
        jsr delay
        sec
        sbc #1
        bne @repeat
        rts

delay:  ldy #0
@outer: ldx #0
@inner: dex
        bne @inner
        dey
        bne @outer
        rts
