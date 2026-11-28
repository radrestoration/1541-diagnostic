; viatest -- checks the drive's two 6522 VIAs without disturbing the DOS.
;   VIA1 = $1800 (IEC bus, ATN),  VIA2 = $1C00 (head, motor, LED).
; Only timers and the shift register are exercised; the I/O ports are left
; alone because they drive the bus and the mechanics.
;
;  bit0  T1 not counting          (two reads 64 cycles apart are identical)
;  bit1  T2 never timed out       (one-shot of 200 cycles)
;  bit2  T2 timing out of range   (measured against this CPU's own clock)
;  bit3  shift register read-back wrong
;  bit4  T1 counter stuck at one value across 8 samples (stuck/short on data bus)
; out: DRV_RESULT+0 = VIA1 bits, +1 = VIA2 bits (0 = all good),
;      +2 / +3 = measured T2 loop count of VIA1 / VIA2, DRV_DONE = $A5.
.include "../inc/drive.inc"

.macro VIATEST base, res, cnt
        .local l1, t2go, t2w, t2ok, t2lo, srok, sr1, nextb, bad1, srdone, chk4, c4l, c4ok
        ; ---- T1 counting ----
        lda base+$04            ; T1 counter low (also clears the T1 flag)
        ldx #12
:       dex
        bne :-                  ; ~64 cycles
        cmp base+$04
        bne l1
        lda res
        ora #$01
        sta res
l1:
        ; ---- eight samples must not all be the same ----
        ldy #0
        lda base+$04
        sta v_s
c4l:    ldx #7
:       dex
        bne :-
        lda base+$04
        cmp v_s
        bne c4ok
        iny
        cpy #8
        bne c4l
        lda res
        ora #$10
        sta res
c4ok:
        ; ---- T2 one-shot ----
        lda #200
        sta base+$08            ; T2 low latch
        lda #0
        sta base+$09            ; T2 high: starts the timer, clears its flag
        ldx #0
t2w:    lda base+$0D            ; IFR
        and #$20
        bne t2ok
        inx
        bne t2w
        lda res                 ; never timed out
        ora #$02
        sta res
        jmp srok
t2ok:   stx cnt
        cpx #10                 ; 14 cycles/iteration -> ~14 expected
        bcc t2lo
        cpx #20
        bcc srok
t2lo:   lda res
        ora #$04
        sta res
srok:
        ; ---- shift register (only if it is disabled in ACR bits 2-4) ----
        lda base+$0B
        and #$1C
        bne srdone
        lda #$5A
        sta base+$0A
        lda base+$0A
        cmp #$5A
        bne sr1
        lda #$A5
        sta base+$0A
        lda base+$0A
        cmp #$A5
        beq srdone
sr1:    lda res
        ora #$08
        sta res
srdone:
.endmacro

v_s = DRV_PARAM+2

.segment "CODE"
start:
        sei
        lda #0
        sta DRV_DONE
        sta DRV_RESULT+0
        sta DRV_RESULT+1
        sta DRV_RESULT+2
        sta DRV_RESULT+3
        VIATEST $1800, DRV_RESULT+0, DRV_RESULT+2
        VIATEST $1C00, DRV_RESULT+1, DRV_RESULT+3
        lda #$A5
        sta DRV_DONE
        cli
        rts
