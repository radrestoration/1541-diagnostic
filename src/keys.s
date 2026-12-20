; keys.s -- keyboard matrix scan (no KERNAL). Returns one code per key press.
.include "../inc/hw.inc"
.import vid_undot
.export key_get, key_wait, key_any, testkey, f3_key

; key codes returned (PETSCII-like): letters/digits = ASCII upper case,
; RETURN $0D, SPACE $20, DEL $14, RUN/STOP $03, HOME $13,
; F1 $85 F3 $86 F5 $87 F7 $88; the shifted keys F2 $89 F4 $8A F6 $8B F8 $8C
; (the C64 has F2/F4/F6/F8 only as Shift+F1/F3/F5/F7),
; CRSR down $11 up $91 right $1D left $9D.

.segment "ZEROPAGE"
lastkey: .res 1
shift:   .res 1
kidx:    .res 1
rows:    .res 1
savx:    .res 1
testkey: .res 1

.segment "RODATA"
; index = column*8 + row   ($01 = shift key, $02 = C=, $04 = CTRL, 0 = none)
keytab:
        .byte $14,$0D,$1D,$88,$85,$86,$87,$11
        .byte '3','W','A','4','Z','S','E',$01
        .byte '5','R','D','6','C','F','T','X'
        .byte '7','Y','G','8','B','H','U','V'
        .byte '9','I','J','0','M','K','O','N'
        .byte '+','P','L','-','.',':','@',','
        .byte $5C,'*',';',$13,$01,'=','^','/'
        .byte '1','_',$04,'2',$20,$02,'Q',$03

.segment "CODE"

; testkey: a test hook. A headless harness stores a key code here; key_get and
; key_wait return it as if pressed. The real scan is covered by test_keys.py.
;
; non-blocking: A = key code of a newly pressed key, or 0.
; The Z flag is set to match A (callers use BEQ): the scan itself leaves stale flags.
key_get:
        ldx testkey
        beq @scan
        lda #0
        sta testkey
        txa
        rts
@scan:  jsr key_scan
        ora #0
        rts

key_scan:
        lda #$FF
        sta CIA1_DDRA
        lda #$00
        sta CIA1_DDRB
        lda #0
        sta shift
        lda #$FD                ; column 1 -> LSHIFT is row 7
        sta CIA1_PRA
        lda CIA1_PRB
        bmi :+
        inc shift
:       lda #$BF                ; column 6 -> RSHIFT is row 4
        sta CIA1_PRA
        lda CIA1_PRB
        and #$10
        bne :+
        inc shift
:       lda #0
        sta kidx
        ldx #0
@col:   lda colmask,x
        sta CIA1_PRA
        lda CIA1_PRB
        eor #$FF
        sta rows
        ldy #8
@row:   lsr rows
        bcc @nr
        stx savx
        ldx kidx
        lda keytab,x
        ldx savx
        cmp #$08
        bcs @got                ; not a modifier
@nr:    inc kidx
        dey
        bne @row
        inx
        cpx #8
        bne @col
        lda #$FF
        sta CIA1_PRA
        lda #0
        sta lastkey
        rts
@got:   cmp lastkey
        beq @held
        sta lastkey
        ldy shift
        beq @ret
        cmp #$85                ; F1/F3/F5/F7 -> F2/F4/F6/F8
        bcc :+
        cmp #$89
        bcs :+
        adc #4
        rts
:       cmp #$11
        bne :+
        lda #$91                ; shift+CRSR down = up
        rts
:       cmp #$1D
        bne @punctuation
        lda #$9D                ; shift+CRSR right = left
        rts
@punctuation:
        cmp #'1'
        bcc @symbols
        cmp #'9'+1
        bcs @symbols
        sec
        sbc #'1'-'!'
        rts
@symbols:
        cmp #','
        bne :+
        lda #'<'
        rts
:       cmp #'.'
        bne :+
        lda #'>'
        rts
:       cmp #'/'
        bne @ret
        lda #'?'
@ret:   rts
@held:  lda #0
        rts

colmask:
        .byte $FE,$FD,$FB,$F7,$EF,$DF,$BF,$7F

; A nonzero (Z clear) if any key is down right now. Does not consume the key
; or disturb edge detection; the test hook counts as pressed.
key_any:
        lda testkey
        bne @done
        lda #$FF
        sta CIA1_DDRA
        lda #0
        sta CIA1_DDRB
        sta CIA1_PRA
        lda CIA1_PRB
        ldx #$FF
        stx CIA1_PRA
        eor #$FF
@done:  rts

; blocking: wait for a new key press
key_wait:
        jsr vid_undot           ; nothing is in progress while waiting for a key
:       jsr key_get
        beq :-
        rts

; After F3: the next key, if it is one of the drive-selection digits 8/9/0/1 or
; STOP ($03), so it can be typed; otherwise A = 0.
f3_key:
        jsr key_wait
        ldx #4
:       cmp f3_keys,x
        beq @r
        dex
        bpl :-
        lda #0
@r:     rts
f3_keys: .byte "8901", $03
