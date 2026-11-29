; Spindle speed trace. One burst of up to P_LIMIT*65536 drive cycles.
; A 1541 has no index sensor, so a revolution is the interval between two
; sightings of the same sector header on track 18 with every other sector of
; the track seen exactly once in between. A duplicate or an incomplete set
; restarts the attempt, so a missed header is never reported as a revolution.
;
; Parameters ($07C0): +0 mode (0 continue, 1 stop the motor, wait, restart it),
;   +1 rest time in 65.5 ms ticks (mode 1), +2 burst length in ticks.
; No DOS state is needed: the first header with a good checksum fixes the track,
; whatever the head is over, and later headers must agree with it.
; Results: DRV_RESULT+16.. (see S_EVENTS below); events at $0700, six bytes each:
;   24-bit period in cycles, 24-bit end time in cycles since the burst started.
; The motor is left on; the caller runs a DOS job afterwards so DOS owns it again.
.macpack longbranch
.include "../inc/drive.inc"
.include "rpm_header.inc"

P_MODE     = $07C0
P_REST     = $07C1
P_LIMIT    = $07C2
; The events sit in the DOS BAM buffer ($0700-$076F). The host must re-initialize
; the disk afterwards so DOS reloads the BAM it overwrote here.
EVENTS     = $0700
MAX_EVENTS = 18

; Summary the host reads back (DRV_RESULT+16..): live counters live here directly.
S_EVENTS = $0790
S_FLAGS  = $0791            ; bit0: the motor was already on at entry
c_valid  = $0792            ; valid headers (saturating)
c_sync   = $0793            ; sync timeouts
c_byte   = $0794            ; byte-ready timeouts
c_bad    = $0795            ; invalid or foreign blocks (saturating)
c_dup    = $0796            ; duplicates (saturating)
c_inc    = $0797            ; incomplete sets (saturating)
v_first0 = $0798            ; first valid header time, FFFFFF if none
v_first1 = $0799
v_first2 = $079A
S_END    = $079B            ; burst length in cycles, 3 bytes
S_TRACK  = $079E            ; track the headers came from (0 none)
v_ts0      = $07A0          ; 32-bit time since the timer was started
v_ts1      = $07A1
v_ts2      = $07A2
v_ts3      = $07A3
v_prev0    = $07A4
v_prev1    = $07A5
v_cur0     = $07A6
v_cur1     = $07A7
v_pcr      = $07A8
v_acr      = $07A9
v_latch0   = $07AA
v_latch1   = $07AB
v_first_ok = $07AC
v_evptr    = $07AD
v_anchor   = $07AE          ; nonzero when an anchor header is held
v_asector  = $07AF
v_at0      = $07B0          ; anchor time
v_at1      = $07B1
v_at2      = $07B2
v_seen     = $07B3          ; 3 bytes
v_count    = $07B6
v_sector   = $07B7
v_mask     = $07B8
v_nsect    = $07B9          ; sectors on that track
VARS_FIRST = $0790
VARS_LAST  = $07B9

rpm_any_id = 1
rpm_no_match = 1
rpm_sync_outer = 6          ; ~15 ms per stage so the timer is sampled well within 65 ms
rpm_capture_via_so = 1

.macro SATINC var
        .local skip
        inc var
        bne skip
        dec var
skip:
.endmacro

.segment "CODE"
        php
        sei
        cld
        lda #0
        sta DRV_DONE
        ldx #(VARS_LAST-VARS_FIRST)
:       sta VARS_FIRST,x
        dex
        bpl :-
        lda $1c0c               ; byte-ready (SO) enable, as the alignment payload
        sta v_pcr
        and #$f1
        ora #$0e
        sta $1c0c
        lda $180b               ; VIA1 T1 becomes the free-running timebase
        sta v_acr
        lda $1806
        sta v_latch0
        lda $1807
        sta v_latch1
        lda $180b
        and #$3f
        ora #$40
        sta $180b
        lda P_MODE
        beq @motor_on
        lda $1c00               ; stop the motor and wait for the spindle to rest
        and #$fb
        sta $1c00
        jsr init_timer
@rest:  jsr stamp
        lda v_ts2
        cmp P_REST
        bcc @rest
        jmp @start
@motor_on:
        lda $1c00
        and #$04
        sta S_FLAGS             ; was the motor already running?
@start: lda $1c00
        ora #$04
        sta $1c00
        jsr init_timer
        lda #$ff
        sta v_first0
        sta v_first1
        sta v_first2

loop:   jsr stamp
        lda v_ts3
        jne finish
        lda v_ts2
        cmp P_LIMIT
        jcs finish
        jsr rpm_capture_header
        beq captured
        cmp #1
        bne byte_to
        inc c_sync
        jmp loop
byte_to: inc c_byte
        jmp loop
captured:
        jsr stamp               ; offset from the sync is constant, so it cancels
        lda #0
        sta rpm_decoded
        jsr rpm_decode_header
        bne not_valid
        lda rpm_decoded+3
        beq bad_block
        cmp #36
        bcs bad_block
        ldx S_TRACK
        beq learn_track
        cmp S_TRACK
        bne bad_block
check_sector:
        lda rpm_decoded+2
        cmp v_nsect
        bcs bad_block
        SATINC c_valid
        jsr track_header
        lda S_EVENTS
        cmp #MAX_EVENTS
        bcs finish
        jmp loop
learn_track:                    ; first good header: its track sets the sector count
        sta S_TRACK
        ldx #21
        cmp #18
        bcc @set
        ldx #19
        cmp #25
        bcc @set
        ldx #18
        cmp #31
        bcc @set
        ldx #17
@set:   stx v_nsect
        jmp check_sector
not_valid:
        lda rpm_decoded
        cmp #7                  ; a data block is normal and is ignored
        jeq loop
bad_block:
        SATINC c_bad
        jmp loop

finish: jsr stamp
        ldx #2
:       lda v_ts0,x
        sta S_END,x
        dex
        bpl :-
        lda v_acr
        sta $180b
        lda v_latch0
        sta $1806
        lda v_latch1
        sta $1807
        lda #$40                ; clear the T1 flag we may have raised
        sta $180d
        lda v_pcr
        sta $1c0c
        lda #$a5
        sta DRV_DONE
        plp
        rts

; Load the timer with $FFFF so it counts up as seen through ~counter.
init_timer:
        lda #$ff
        sta $1806
        sta $1807
        sta $1805
        lda #0
        sta v_ts0
        sta v_ts1
        sta v_ts2
        sta v_ts3
        sta v_prev0
        sta v_prev1
        rts

; v_ts = cycles since init_timer. Must run at least once per 65 ms: a drop in
; the up-counting value means the 16-bit timer wrapped.
stamp:
@again: ldx $1805
        lda $1804
        cpx $1805
        bne @again
        eor #$ff
        sta v_cur0
        txa
        eor #$ff
        sta v_cur1
        cmp v_prev1
        bcc @wrap
        bne @same
        lda v_cur0
        cmp v_prev0
        bcs @same
@wrap:  inc v_ts2
        bne @same
        inc v_ts3
@same:  lda v_cur0
        sta v_prev0
        sta v_ts0
        lda v_cur1
        sta v_prev1
        sta v_ts1
        rts

; A = sector of a valid header observed at v_ts.
track_header:
        sta v_sector
        lda v_first_ok
        bne :+
        inc v_first_ok
        lda v_ts0
        sta v_first0
        lda v_ts1
        sta v_first1
        lda v_ts2
        sta v_first2
:       lda v_anchor
        beq anchor_here
        lda v_sector
        cmp v_asector
        bne other_sector
        lda v_count
        cmp v_nsect
        bne incomplete
        jsr record_event
        jmp anchor_here
incomplete:
        inc c_inc
        jmp anchor_here
other_sector:
        jsr sector_bit
        lda v_seen,x
        and v_mask
        bne duplicate
        lda v_seen,x
        ora v_mask
        sta v_seen,x
        inc v_count
        rts
duplicate:
        inc c_dup
anchor_here:
        lda #1
        sta v_anchor
        lda v_sector
        sta v_asector
        lda v_ts0
        sta v_at0
        lda v_ts1
        sta v_at1
        lda v_ts2
        sta v_at2
        lda #0
        sta v_seen
        sta v_seen+1
        sta v_seen+2
        jsr sector_bit
        lda v_mask
        sta v_seen,x
        lda #1
        sta v_count
        rts

record_event:
        ldx v_evptr
        sec
        lda v_ts0
        sbc v_at0
        sta EVENTS,x
        lda v_ts1
        sbc v_at1
        sta EVENTS+1,x
        lda v_ts2
        sbc v_at2
        sta EVENTS+2,x
        lda v_ts0
        sta EVENTS+3,x
        lda v_ts1
        sta EVENTS+4,x
        lda v_ts2
        sta EVENTS+5,x
        txa
        clc
        adc #6
        sta v_evptr
        inc S_EVENTS
        rts

; v_sector -> X = byte index, v_mask = bit
sector_bit:
        lda v_sector
        and #7
        tax
        lda bit_table,x
        sta v_mask
        lda v_sector
        lsr
        lsr
        lsr
        tax
        rts
bit_table: .byte 1,2,4,8,16,32,64,128

.include "rpm_capture_impl.inc"
.include "rpm_header_impl.inc"
.assert * <= EVENTS, error, "speed payload overlaps the event buffer"
