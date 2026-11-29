; iec.s -- bit-banged IEC (serial bus) controller, C64 side.
;
; Written from the published IEC protocol; never calls the KERNAL, so a
; damaged/replaced KERNAL or an emulated drive layer (KFF) cannot interfere.
; Timeouts use CIA1 timer B (1 us ticks, one-shot).
;
; All routines return C=0 on success, C=1 on failure with the reason in
; iec_err. After a failure the caller should call iec_abort.

.include "../inc/hw.inc"

.export iec_init, iec_abort, iec_lines
.export iec_listen, iec_second, iec_out, iec_out_eoi, iec_unlisten
.export iec_talk, iec_tksa, iec_in, iec_untalk
.export iec_delay_ms
.exportzp iec_err, iec_eoi, cnt, eoi2, byte, timer_bad

; error codes
E_NODEV  = 1    ; no device answered (DATA not held low)
E_RDY    = 2    ; listener never became ready for data
E_ACK    = 3    ; listener never acknowledged the byte
E_TALK   = 4    ; talker never became ready / never took over the bus
E_BIT    = 5    ; bus fault while sending (DATA pulled low mid-byte)
E_RBIT   = 6    ; bit-level timeout while receiving

.segment "ZEROPAGE"
sh:       .res 1        ; shadow of CIA2 port A output bits
byte:     .res 1
cnt:      .res 1
wl_mask:  .res 1
wl_val:   .res 1
tmo:      .res 2        ; timeout in microseconds
longcnt:  .res 1
iec_err:  .res 1
iec_eoi:  .res 1        ; bit7 set if last received byte carried EOI
eoi2:     .res 1
eoimode:  .res 1        ; bit7: send this byte with EOI
outer:    .res 1
spin:     .res 2        ; software bound for waits on timer B
timer_bad: .res 1       ; nonzero if timer B never signalled underflow

.segment "CODE"

.macro PULL m
        lda sh
        ora #m
        sta sh
        sta CIA2_PRA
.endmacro

.macro RELEASE m
        lda sh
        and #(m ^ $FF)
        sta sh
        sta CIA2_PRA
.endmacro

; ~N microseconds busy delay (N small, X trashed): 5*N+1 cycles
.macro DELAY n
        ldx #n
:       dex
        bne :-
.endmacro

; ---------------------------------------------------------------------------
iec_init:
        lda #0
        sta timer_bad
        lda CIA2_DDRA
        ora #$3F                ; bits 0-5 outputs, 6-7 inputs
        sta CIA2_DDRA
        lda #$07                ; VIC bank 0 (%11), RS232 TXD idle high, IEC
        sta sh                  ; lines released. (Do NOT read the latch here:
                                ; it can be 0 = VIC bank 3, the chars vanish.)
        sta CIA2_PRA
        rts

; release every IEC output line (end of any transaction / after errors)
iec_abort:
        lda sh
        and #$07
        sta sh
        sta CIA2_PRA
        rts

; debounced read of the bus; A = raw CIA2 port A (bit7 DATA, bit6 CLK; 1=high)
iec_lines:
rd:     lda CIA2_PRA
        cmp CIA2_PRA
        bne rd
        rts

; ---------------------------------------------------------------------------
; timer helpers
tmo_start:
        lda tmo
        sta CIA1_TBL
        lda tmo+1
        sta CIA1_TBH
        lda #%00011001          ; force load, one-shot, start
        sta CIA1_CRB
        lda CIA1_ICR            ; clear stale flags
        rts

; wait until (lines & wl_mask) == wl_val, or tmo microseconds pass.
; C=1 on timeout.
; The software bound keeps a dead timer from hanging the program: it is
; far longer than any legitimate timeout (50 ms is about 1100 polls).
wait_line:
        jsr tmo_start
        lda #0
        sta spin
        sta spin+1
@l:     jsr rd
        and wl_mask
        cmp wl_val
        beq @ok
        lda CIA1_ICR
        and #$02
        bne @t
        inc spin
        bne @l
        inc spin+1
        bne @l
        inc timer_bad
@t:     sec
        rts
@ok:    clc
        rts

; same, but wait up to X * ~50 ms
wait_long:
        stx longcnt
        lda #<50000
        sta tmo
        lda #>50000
        sta tmo+1
@r:     jsr wait_line
        bcc @ok
        dec longcnt
        bne @r
        sec
        rts
@ok:    rts

; delay X milliseconds (X>0)
iec_delay_ms:
        stx longcnt
@m:     lda #<1000
        sta tmo
        lda #>1000
        sta tmo+1
        jsr tmo_start
        lda #0
        sta spin
@w:     lda CIA1_ICR
        and #$02
        bne @fired
        dec spin                ; 256 polls is about 4 ms
        bne @w
        inc timer_bad
@fired: dec longcnt
        bne @m
        rts

; ---------------------------------------------------------------------------
; Send one byte as talker. A = byte.
iec_out:
        sta byte
        lda #0
        sta eoimode
        jmp out_go
; same, but flag it as the last byte of the message (EOI): the drive only
; executes a command once it has seen EOI on the final byte.
iec_out_eoi:
        sta byte
        lda #$80
        sta eoimode
out_go:
        RELEASE IEC_DAT
        jsr rd
        and #IEC_DAT_IN
        beq :+
        jmp @nodev              ; DATA high: nobody is listening
:
        RELEASE IEC_CLK         ; "ready to send"
        lda #IEC_DAT_IN
        sta wl_mask
        sta wl_val
        ldx #20                 ; up to ~1 s for a busy listener
        jsr wait_long
        bcc :+
        jmp @rdy
:       bit eoimode
        bpl @noeoi
        ldx #0                  ; hold CLK released: the listener answers
        lda #8                  ; with a short (~50 us) DATA-low pulse after
        sta outer               ; ~200 us, so poll tightly
@e1:    lda CIA2_PRA
        bpl @e2s                ; DATA low: acknowledged
        dex
        bne @e1
        dec outer
        bne @e1
        jmp @rdy
@e2s:   ldx #0
        lda #8
        sta outer
@e2:    lda CIA2_PRA
        bmi @noeoi              ; DATA high again: carry on
        dex
        bne @e2
        dec outer
        bne @e2
        jmp @rdy
@noeoi: PULL IEC_CLK
        lda #8
        sta cnt
@bit:   jsr rd
        and #IEC_DAT_IN
        bne :+
        jmp @bus                ; DATA pulled low mid-byte: bus fault
:
        lsr byte
        bcs @one
        PULL IEC_DAT
        jmp @set
@one:   RELEASE IEC_DAT
@set:   DELAY 6                 ; data setup
        RELEASE IEC_CLK         ; bit valid
        DELAY 10                ; data hold
        lda sh                  ; CLK low again, DATA released, one write
        ora #IEC_CLK
        and #(IEC_DAT ^ $FF)
        sta sh
        sta CIA2_PRA
        dec cnt
        bne @bit
        lda #IEC_DAT_IN         ; listener acknowledges by pulling DATA low
        sta wl_mask
        lda #0
        sta wl_val
        lda #<2000
        sta tmo
        lda #>2000
        sta tmo+1
        jsr wait_line
        bcs @ack
        clc
        rts
@nodev: lda #E_NODEV
        .byte $2C
@rdy:   lda #E_RDY
        .byte $2C
@ack:   lda #E_ACK
        .byte $2C
@bus:   lda #E_BIT
        sta iec_err
        sec
        rts

; Send a command byte under ATN. A = byte.
atn_cmd:
        pha
        RELEASE IEC_DAT
        pla
        pha
        cmp #$3F
        bne :+
        RELEASE IEC_CLK
:       PULL IEC_ATN
        PULL IEC_CLK
        RELEASE IEC_DAT
        ldx #1
        jsr iec_delay_ms        ; let devices react to ATN (~1 ms)
        pla
        jmp iec_out

; trailer after UNLISTEN / UNTALK
bus_free:
        RELEASE IEC_ATN
        DELAY 12
        RELEASE IEC_CLK
        RELEASE IEC_DAT
        rts

iec_listen:                     ; A = device number
        ora #$20
        jmp atn_cmd

iec_second:                     ; A = $60|secondary (after LISTEN)
        jsr atn_cmd
        bcs @e
        RELEASE IEC_ATN
        clc
@e:     rts

iec_unlisten:
        lda #$3F
        jsr atn_cmd
        bcs @e
        jsr bus_free
        clc
@e:     rts

iec_talk:                       ; A = device number
        ora #$40
        jmp atn_cmd

iec_tksa:                       ; A = $60|secondary (after TALK): turn around
        jsr atn_cmd
        bcs @e
        PULL IEC_DAT
        RELEASE IEC_ATN
        RELEASE IEC_CLK
        lda #IEC_CLK_IN         ; wait for the drive to take CLK low
        sta wl_mask
        lda #0
        sta wl_val
        ldx #200                ; up to ~10 s: a busy drive can hold us off
        jsr wait_long
        bcc @e
        lda #E_TALK
        sta iec_err
        sec
@e:     rts

iec_untalk:
        lda #$5F
        jsr atn_cmd
        bcs @e
        jsr bus_free
        clc
@e:     rts

; Receive one byte as listener. Returns A = byte, iec_eoi bit7 = EOI seen.
iec_in:
        lda #0
        sta eoi2
        sta iec_eoi
        RELEASE IEC_CLK
        lda #IEC_CLK_IN         ; talker ready to send when CLK released
        sta wl_mask
        sta wl_val
        ldx #200
        jsr wait_long
        bcc @ready
        jmp @talk
@ready: RELEASE IEC_DAT         ; "ready for data"
        lda #<300               ; no CLK within ~300us => EOI
        sta tmo
        lda #>300
        sta tmo+1
        jsr tmo_start
@w:     jsr rd
        and #IEC_CLK_IN
        beq @start
        lda CIA1_ICR
        and #$02
        beq @w
        lda eoi2                ; EOI: acknowledge once
        beq @eoi1
        jmp @bit
@eoi1:
        inc eoi2
        lda #$80
        sta iec_eoi
        PULL IEC_DAT
        DELAY 14                ; hold DATA low ~70 us
        jmp @ready
@start: lda #8
        sta cnt
@b:     ldx #0                  ; wait for CLK high; DATA is taken from the
        lda #8                  ; very same read (the bit is only briefly valid)
        sta outer
@wh:    lda CIA2_PRA
        cmp CIA2_PRA
        bne @wh
        asl                     ; C = DATA, N = CLK
        bmi @smp
        dex
        bne @wh
        dec outer
        bne @wh
        jmp @bit                ; timeout (~25 ms)
@smp:   ror byte
        ldx #0                  ; wait for CLK low again
        lda #8
        sta outer
@wl:    lda CIA2_PRA
        cmp CIA2_PRA
        bne @wl
        asl
        bpl @lo
        dex
        bne @wl
        dec outer
        bne @wl
        jmp @bit
@lo:    dec cnt
        beq @got
        jmp @b
@got:
        PULL IEC_DAT            ; acknowledge byte
        bit iec_eoi
        bpl @done
        DELAY 10
        RELEASE IEC_CLK
        RELEASE IEC_DAT
@done:  lda byte
        clc
        rts
@talk:  lda #E_TALK
        .byte $2C
@bit:   lda #E_RBIT
        sta iec_err
        sec
        rts
