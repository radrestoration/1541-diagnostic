; Active CIA timer test. Caller must power-cycle the drive after collection:
; timer latches and interrupt masks cannot be recovered by reading the CIA.
.include "../inc/drive.inc"

.macro TEST_TIMER lo, hi, control, flag, count_bit, timeout_bit, irq_bit, stop_bit, clear_bit
        .local counting, pending, done, irq_ok, clear_ok, stop_ok
        lda #0
        sta control
        lda #$ff
        sta lo
        sta hi
        lda #$11
        sta control
        lda lo
        sta DRV_PARAM
        ldx #32
:       dex
        bne :-
        lda lo
        cmp DRV_PARAM
        bne counting
        lda DRV_RESULT
        ora #count_bit
        sta DRV_RESULT
counting:
        lda #0
        sta control
        lda $400d
        lda #($80 | flag)
        sta $400d
        lda #64
        sta lo
        lda #0
        sta hi
        lda #$19
        sta control
        ldx #32
:       dex
        bne :-
        ldx #0
pending:
        lda $400d
        sta DRV_PARAM+1
        and #flag
        bne done
        inx
        bne pending
        lda DRV_RESULT
        ora #timeout_bit
        sta DRV_RESULT
        jmp stop_ok
done:
        lda DRV_PARAM+1
        bmi irq_ok
        lda DRV_RESULT+1
        ora #irq_bit
        sta DRV_RESULT+1
irq_ok:
        lda $400d
        and #flag
        beq clear_ok
        lda DRV_RESULT+1
        ora #clear_bit
        sta DRV_RESULT+1
clear_ok:
        lda control
        and #1
        beq stop_ok
        lda DRV_RESULT+1
        ora #stop_bit
        sta DRV_RESULT+1
stop_ok:
        lda #0
        sta control
        lda #flag
        sta $400d
.endmacro

.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        sta DRV_RESULT
        sta DRV_RESULT+1
        sta $400e
        sta $400f
        lda #$7f
        sta $400d
        lda $400d
        TEST_TIMER $4004, $4005, $400e, 1, 1, 2, 1, 4, 16
        TEST_TIMER $4006, $4007, $400f, 2, 4, 8, 2, 8, 32
        lda #$7f
        sta $400d
        lda $400d
        lda #0
        sta $4006
        sta $4007
        lda #$59
        sta $400f
        lda #64
        sta $4004
        lda #0
        sta $4005
        lda #$19
        sta $400e
        ldx #32
:       dex
        bne :-
        ldx #0
@cascade:
        lda $400d
        sta DRV_PARAM+1
        and #2
        bne @cascade_done
        inx
        bne @cascade
        lda DRV_RESULT+1
        ora #$40
        sta DRV_RESULT+1
        jmp @cascade_end
@cascade_done:
        lda DRV_PARAM+1
        bpl @cascade_end
        lda DRV_RESULT+1
        ora #$80
        sta DRV_RESULT+1
@cascade_end:
        lda #0
        sta $400e
        sta $400f
        lda #$7f
        sta $400d
        lda $400d
        lda #$a5
        sta DRV_DONE
        plp
        rts
