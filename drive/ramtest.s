; ramtest -- drive RAM test, runs inside the drive via M-E. Non-destructive:
; every byte is saved, tested and restored, so the drive DOS keeps running.
;
;  Phase 1: every byte takes $00,$FF,$55,$AA (stuck bits, data lines).
;  Phase 2: address lines: for each address bit, pairs of addresses differing
;           only in that bit get $55/$AA then $AA/$55 written; they must not
;           disturb each other (catches shorted/stuck address lines).
; Not tested here: the two pages holding this code (it is linked twice, at
; $0300 and $0500, so the other copy covers them), the live part of the stack
; page, and the parameter/result block $0770-$07BF (the C64 checks that part
; over the bus).
;
; out: DRV_RESULT+0 failure count (saturates at 255)
;      +1,+2 address (lo,hi) of the first failure   +3 got   +4 expected
;      +5 phase of first failure (1 pattern, 2 address)
;      DRV_DONE = $A5 when finished
; Interrupts are off while it runs, so the DOS job loop cannot interfere.
.include "../inc/drive.inc"
.import __DRV_START__

SELF    = >__DRV_START__
VARS    = $07A0                 ; private variables ($0770-$07BF is never tested)

v_page  = VARS+0
v_save  = VARS+1
v_sav2  = VARS+2
v_sp    = VARS+3
v_alo   = VARS+4
v_ahi   = VARS+5
v_mlo   = VARS+6
v_mhi   = VARS+7
v_bx    = VARS+8
v_bp    = VARS+9
v_got   = VARS+10
v_exp   = VARS+11
v_phase = VARS+12
v_chkp  = VARS+13
v_t1    = VARS+14
v_lim   = VARS+15
v_pa    = VARS+16

R_CNT   = DRV_RESULT+0
R_ADLO  = DRV_RESULT+1
R_ADHI  = DRV_RESULT+2
R_GOT   = DRV_RESULT+3
R_EXP   = DRV_RESULT+4
R_PHASE = DRV_RESULT+5

.segment "CODE"
start:
        sei
        tsx
        stx v_sp
        lda #0
        sta DRV_DONE
        sta R_CNT
        sta R_PHASE             ; (other result bytes are valid only if PHASE<>0)
        ; ---------------- phase 1: patterns ----------------
        lda #1
        sta v_phase
        lda #0
        sta v_page
pg:     lda v_page
        sta v_chkp
        sta gA+2
        sta pA+2
        sta cA+2
        ldx #0
by:     jsr chk
        bcs skip
        jsr gA
        sta v_save
        ldy #3
pt:     lda pats,y
        sta v_exp
        jsr pA
        jsr cA
        beq pn
        jsr gA
        sta v_got
        jsr rec
pn:     dey
        bpl pt
        lda v_save
        jsr pA
skip:   inx
        bne by
        inc v_page
        lda v_page
        cmp #8
        bne pg
        ; ---------------- phase 2: address lines ----------------
        lda #2
        sta v_phase
        lda #1
        sta v_mlo
        lda #0
        sta v_mhi
mk:     lda #0
        sta v_alo
        sta v_ahi
al:     lda v_alo               ; sample: A on 32-byte boundaries only
        and #$1F
        beq :+
        jmp anext
:       lda v_alo
        and v_mlo
        sta v_t1
        lda v_ahi
        and v_mhi
        ora v_t1
        beq :+
        jmp anext               ; A has the mask bit set: it is the "B" half
:
        lda v_alo
        ora v_mlo
        sta v_bx
        lda v_ahi
        ora v_mhi
        sta v_bp
        ldx v_alo
        lda v_ahi
        sta v_chkp
        jsr chk
        bcs anext
        ldx v_bx
        lda v_bp
        sta v_chkp
        jsr chk
        bcs anext
        lda v_ahi
        jsr patchA
        lda v_bp
        sta gB+2
        sta pB+2
        sta cB+2
        ldx v_alo
        ldy v_bx
        jsr gA
        sta v_save
        jsr gB
        sta v_sav2
        lda #$55
        sta v_pa
        lda #2
        sta v_t1
pass:   lda v_pa
        jsr pA
        eor #$FF
        jsr pB
        lda v_pa
        jsr cA
        bne badA
        lda v_pa
        eor #$FF
        jsr cB
        bne badB
        lda v_pa
        eor #$FF
        sta v_pa
        dec v_t1
        bne pass
restore:
        lda v_save
        jsr pA
        lda v_sav2
        jsr pB
anext:  lda v_alo
        clc
        adc #$20
        sta v_alo
        bcs :+
        jmp al
:       inc v_ahi
        lda v_ahi
        cmp #8
        beq :+
        jmp al
:       asl v_mlo
        rol v_mhi
        lda v_mhi
        cmp #8
        beq fin
        jmp mk
fin:
        lda #$A5
        sta DRV_DONE
        cli
        rts

badB:   sta v_exp
        jsr gB
        sta v_got
        jmp common
badA:   sta v_exp
        jsr gA
        sta v_got
common: lda v_ahi               ; failures are reported at the A address
        sta v_chkp
        ldx v_alo
        jsr rec
        jmp restore

; ---- record a failure (X = low address, v_chkp = page) ----
rec:    inc R_CNT               ; (wraps at 256; PHASE<>0 is the real flag)
        lda R_PHASE
        bne @r
        lda v_phase
        sta R_PHASE
        stx R_ADLO
        lda v_chkp
        sta R_ADHI
        lda v_got
        sta R_GOT
        lda v_exp
        sta R_EXP
@r:     rts

; ---- is address (v_chkp:X) off limits?  C=1: skip it ----
chk:    lda v_chkp
        cmp #SELF
        beq ex
        cmp #SELF+1
        beq ex
        cmp #1
        bne c7
        txa                     ; stack page: only below the live stack
        clc
        adc #8
        bcs ex
        cmp v_sp
        bcs ex
        bcc ok
c7:     cmp #7
        bne ok
        txa                     ; page 7: $70-$BF holds our variables/results
        cmp #$70
        bcc ok
        cmp #$C0
        bcc ex
ok:     clc
        rts
ex:     sec
        rts

patchA: sta gA+2
        sta pA+2
        sta cA+2
        rts

; ---- accessors; operand high bytes are patched with the page under test ----
gA:     lda a:$0000,x
        rts
pA:     sta a:$0000,x
        rts
cA:     cmp a:$0000,x
        rts
gB:     lda $0000,y
        rts
pB:     sta $0000,y
        rts
cB:     cmp $0000,y
        rts

pats:   .byte $00,$FF,$55,$AA
