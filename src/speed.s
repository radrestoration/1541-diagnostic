; speed.s -- spindle speed test: a running display of the latest revolution time as
; RPM, with the average, minimum and maximum of the last ten readings and a verdict.
; Lives in the speed overlay.
;
; The drive payload (drive/speed.s) measures revolutions of whatever track the head
; is over, with no help from DOS, in short bursts. It cannot talk to the C64 while a
; burst runs, so the display refreshes about once a second. The motor is simply left
; running (or started), so readings appear as soon as the spindle gives them; the
; test keeps trying until a key is pressed and says what it sees while it waits.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.import draw_screen, sel_present, select_drive_key, comm_fail, print_stat, sector_error
.import select_return_wait
.import sector_init, sector_fetch, sector_check_buffers
.importzp sector_state, track, sector
.import vid_pstr, vid_putc, vid_nl, vid_dec8
.importzp vid_color
.import key_wait, key_any
.importzp testkey
.import drv_write, drv_read, drv_run, drv_run_exec, drv_buf
.importzp drv_src, drv_addr, drv_len, run_src, run_len, run_addr, run_wait, run_nres, run_key
.import rpm_calculate
.importzp rpm_period, rpm_low, rpm_high, rpm_value
.export speed_test, speed_keys
.export ev_count, ev_rpm_lo, ev_rpm_hi, burst_no
.export tot_valid, tot_sync, tot_byte, tot_bad, n_rel, n_out, avg
.export vmin, vmax, print_tenths
.exportzp pv


C_RED    = 2
C_GREEN  = 5
C_YELL   = 7
C_WHITE  = 1
C_GREY   = 15

DEF_LOW  = 2950             ; limits, RPM tenths: 295.0 .. 305.0
DEF_HIGH = 3050
MIN_RELIABLE = 2000         ; below 200 RPM a missed header could pass as a revolution
MAX_EVENTS   = 32           ; the newest readings; older ones are dropped
WINDOW       = 10           ; readings behind the average, minimum and maximum
BURST_TICKS  = 8            ; payload burst length in 65.5 ms ticks (~0.5 s)
BURST_WAIT   = 3            ; 250 ms steps the host waits for a burst
SCALE_BASE   = 2700         ; bar scale: 270.0 .. 330.0 RPM in 20 columns of 3 RPM
SCALE_STEP   = 30

.segment "ZEROPAGE"
sp_i:      .res 1
sp_t:      .res 2
pv:        .res 2           ; value printed by print_tenths
pd:        .res 4
sp_class:  .res 1
sp_off:    .res 1
sp_left:   .res 1
sp_c:      .res 3
sp_mk:     .res 1
sp_lo:     .res 1
sp_hi:     .res 1
sp_col:    .res 1
num:       .res 3           ; 24-bit division
den:       .res 2
rem:       .res 3

.segment "SPEEDDATA"
ev_count:    .res 1
ev_rpm_lo:   .res MAX_EVENTS
ev_rpm_hi:   .res MAX_EVENTS
burst_no:    .res 1
turns:       .res 2
tot_valid:   .res 2
tot_sync:    .res 2
tot_byte:    .res 2
tot_bad:     .res 2
dos_pre:     .res 1         ; DOS could not read the disk before the test
dos_note:    .res 1         ; DOS did not re-initialize after the test
running:     .res 1
n_rel:       .res 1
n_out:       .res 1
sum:         .res 3
vmin:        .res 2
vmax:        .res 2
avg:         .res 2

.segment "SPEEDOVERLAY"
speed_test:
        lda #<DEF_LOW
        sta rpm_low
        lda #>DEF_LOW
        sta rpm_low+1
        lda #<DEF_HIGH
        sta rpm_high
        lda #>DEF_HIGH
        sta rpm_high+1
speed_restart:
        lda #0
        ldx #(dos_note-ev_count)
:       sta ev_count,x          ; events, burst count, totals and flags
        dex
        bpl :-
        jsr sel_present
        bne :+
        jsr draw_screen
        jmp speed_wait
:       lda #1
        sta running
        jsr speed_report
        jsr speed_prepare
        bcs speed_wait          ; the reason is on screen
        jsr speed_run
        bcs speed_wait
        lda #0
        sta running
        jsr speed_report
speed_keys:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp speed_restart
:       cmp #'R'
        jeq speed_restart
        rts
speed_wait:
        jsr select_return_wait
        bcc :+
        jmp speed_restart
:       rts

; The payload overwrites drive RAM $0300-$07FF, so no DOS file may be open.
; DOS is only used to park the head on track 18 and start the motor; if it cannot
; read the disk the test goes ahead regardless (the drive may be what is wrong), and
; the page says what DOS reported. C=1 after printing why the test cannot start.
speed_prepare:
        jsr sector_check_buffers
        bcc @free
        jsr sector_error
        sec
        rts
@free:  jsr sector_init
        bcs @unread
        lda #18
        sta track
        lda #0
        sta sector
        jsr sector_fetch
        bcc @ok
@unread:
        lda sector_state
        cmp #3
        bne :+
        jsr comm_fail
        sec
        rts
:       lda #1
        sta dos_pre
@ok:    clc
        rts

; Bursts until a key is pressed. Always re-initializes the disk afterwards: the
; payload keeps its events in the drive's BAM buffer.
speed_run:
@burst: lda burst_no
        bne @nowrite
        lda #<burst_params      ; mode 0 (motor on, keep going), burst length
        sta drv_src
        lda #>burst_params
        sta drv_src+1
        lda #<$07C0
        sta drv_addr
        lda #>$07C0
        sta drv_addr+1
        lda #3
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_write
        bcs @comm
@nowrite:
        lda #0
        sta run_key
        sta testkey
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #31
        sta run_nres
        lda #BURST_WAIT
        sta run_wait
        lda burst_no
        bne @resume
        lda #<pl_speed
        sta run_src
        lda #>pl_speed
        sta run_src+1
        lda #<(pl_speed_end-pl_speed)
        sta run_len
        lda #>(pl_speed_end-pl_speed)
        sta run_len+1
        jsr drv_run
        jmp @ran
@resume:
        jsr drv_run_exec
@ran:   bcs @comm
        jsr speed_collect
        bcs @comm
        inc burst_no
        bne :+
        dec burst_no
:       jsr speed_report
        lda run_key
        bne @stop
        jsr key_any
        beq @burst
@stop:  jmp speed_resync
@comm:  jsr vid_nl
        jsr comm_fail
        PRINTLN " Power-cycle the drive"
        jsr speed_resync
        sec
        rts
burst_params: .byte 0, 0, BURST_TICKS

; Parse one burst: drv_buf+17.. holds the payload summary.
speed_collect:
        ldx #0
        ldy #19
:       lda drv_buf,y           ; valid headers, sync, byte-ready and bad counts
        clc
        adc tot_valid,x
        sta tot_valid,x
        bcc :+
        inc tot_valid+1,x
:       iny
        inx
        inx
        cpx #8
        bne :--
        lda drv_buf+17
        sta sp_left
        bne :+
        clc
        rts
:       lda #<$0700
        sta drv_addr
        lda #>$0700
        sta drv_addr+1
        lda sp_left             ; up to 18 events of six bytes
        asl
        sta sp_off
        asl
        clc
        adc sp_off
        jsr drv_read
        bcs @fail
        lda #0
        sta sp_off
@next:  ldx sp_off
        lda drv_buf,x
        sta rpm_period
        lda drv_buf+1,x
        sta rpm_period+1
        lda drv_buf+2,x
        sta rpm_period+2
        jsr rpm_calculate
        bcs @skip
        lda rpm_value+3
        ora rpm_value+2
        bne @clamp
        lda rpm_value+1
        cmp #>9999
        bcc @store
        bne @clamp
        lda rpm_value
        cmp #<9999
        bcc @store
@clamp: lda #<9999
        sta rpm_value
        lda #>9999
        sta rpm_value+1
@store: ldx ev_count
        cpx #MAX_EVENTS
        bcc @add
        ldx #0                  ; full: drop the oldest reading
@shift: lda ev_rpm_lo+1,x
        sta ev_rpm_lo,x
        lda ev_rpm_hi+1,x
        sta ev_rpm_hi,x
        inx
        cpx #MAX_EVENTS-1
        bne @shift
        beq @write
@add:   inc ev_count
@write: lda rpm_value
        sta ev_rpm_lo,x
        lda rpm_value+1
        sta ev_rpm_hi,x
        inc turns
        bne @skip
        inc turns+1
@skip:  lda sp_off
        clc
        adc #6
        sta sp_off
        dec sp_left
        bne @next
        clc
        rts
@fail:  sec
        rts

; The payload left DOS unaware of the motor and overwrote its BAM buffer, so
; initialize again. A disk DOS cannot read is only a note on the report; a drive
; that stops answering is an error (C=1, printed).
speed_resync:
        jsr sector_init
        bcc @ok
        lda #1
        sta dos_note
        lda sector_state
        cmp #3
        bne @ok
        jsr comm_fail
        sec
        rts
@ok:    clc
        rts

; 0 below limits, 1 within, 2 above, for event X.
classify:
        lda ev_rpm_hi,x
        cmp rpm_low+1
        bcc @below
        bne @high
        lda ev_rpm_lo,x
        cmp rpm_low
        bcc @below
@high:  lda rpm_high+1
        cmp ev_rpm_hi,x
        bcc @above
        bne @in
        lda rpm_high
        cmp ev_rpm_lo,x
        bcc @above
@in:    lda #1
        rts
@below: lda #0
        rts
@above: lda #2
        rts

; pv (RPM tenths) to a column 0..19 of the bar scale.
col_of:
        sec
        lda pv
        sbc #<SCALE_BASE
        sta sp_t
        lda pv+1
        sbc #>SCALE_BASE
        sta sp_t+1
        bcs @pos
        lda #0
        rts
@pos:   ldx #0
@d:     lda sp_t+1
        bne @sub
        lda sp_t
        cmp #SCALE_STEP
        bcc @done
@sub:   sec
        lda sp_t
        sbc #SCALE_STEP
        sta sp_t
        lda sp_t+1
        sbc #0
        sta sp_t+1
        inx
        cpx #19
        bcc @d
@done:  txa
        rts

; Bar for event X: the reading (*) against the limits (!).
print_bar:
        stx sp_i
        ldx sp_i
        lda ev_rpm_lo,x
        sta pv
        lda ev_rpm_hi,x
        sta pv+1
        jsr col_of
        sta sp_mk
        lda rpm_low
        sta pv
        lda rpm_low+1
        sta pv+1
        jsr col_of
        sta sp_lo
        lda rpm_high
        sta pv
        lda rpm_high+1
        sta pv+1
        jsr col_of
        sta sp_hi
        lda #0
        sta sp_col
@col:   lda sp_col
        cmp sp_mk
        bne :+
        lda #'*'
        bne @ch
:       cmp sp_lo
        beq @bar
        cmp sp_hi
        bne :+
@bar:   lda #'!'
        bne @ch
:       lda #'.'
@ch:    jsr vid_putc
        inc sp_col
        lda sp_col
        cmp #20
        bcc @col
        jmp vid_nl

; pv in tenths (0..9999) as ddd.d, five columns; leading zeros are blanks.
print_tenths:
        ldx #0                  ; thousands
@k:     lda pv
        sec
        sbc #<1000
        tay
        lda pv+1
        sbc #>1000
        bcc @kd
        sta pv+1
        sty pv
        inx
        bne @k
@kd:    stx pd
        ldx #0                  ; hundreds (pv < 1000 now)
@h:     lda pv
        sec
        sbc #100
        tay
        lda pv+1
        sbc #0
        bcc @hd
        sta pv+1
        sty pv
        inx
        bne @h
@hd:    stx pd+1
        ldx #0                  ; tens (pv < 100 now)
@t:     lda pv
        cmp #10
        bcc @td
        sbc #10
        sta pv
        inx
        bne @t
@td:    stx pd+2
        lda pv
        sta pd+3
        ldy #0                  ; Y=1 once a digit has been printed
        lda pd
        beq @blank0
        jsr put_digit
        ldy #1
        bne @hund
@blank0:
        lda #' '
        jsr vid_putc
@hund:  lda pd+1
        bne @show
        cpy #0
        bne @show
        lda #' '
        jsr vid_putc
        jmp @tens
@show:  jsr put_digit
@tens:  lda pd+2
        jsr put_digit
        lda #'.'
        jsr vid_putc
        lda pd+3
put_digit:
        clc
        adc #'0'
        jmp vid_putc

; ---------------------------------------------------------------------------
; Statistics over the newest WINDOW readings. Readings below MIN_RELIABLE are
; not averaged.
speed_stats:
        lda #0
        sta n_rel
        sta n_out
        sta sum
        sta sum+1
        sta sum+2
        sta vmax
        sta vmax+1
        sta avg
        sta avg+1
        lda #$FF
        sta vmin
        sta vmin+1
        ldx #0
        lda ev_count
        cmp #WINDOW+1
        bcc @loop
        sbc #WINDOW
        tax
@loop:  cpx ev_count
        bcs @done
        jsr is_reliable
        bcc @next
        inc n_rel
        clc
        lda sum
        adc ev_rpm_lo,x
        sta sum
        lda sum+1
        adc ev_rpm_hi,x
        sta sum+1
        bcc :+
        inc sum+2
:       lda ev_rpm_hi,x
        cmp vmin+1
        bcc @newmin
        bne @max
        lda ev_rpm_lo,x
        cmp vmin
        bcs @max
@newmin:
        lda ev_rpm_lo,x
        sta vmin
        lda ev_rpm_hi,x
        sta vmin+1
@max:   lda ev_rpm_hi,x
        cmp vmax+1
        bcc @cls
        bne @newmax
        lda ev_rpm_lo,x
        cmp vmax
        bcc @cls
@newmax:
        lda ev_rpm_lo,x
        sta vmax
        lda ev_rpm_hi,x
        sta vmax+1
@cls:   jsr classify
        cmp #1
        beq @next
        inc n_out
@next:  inx
        jmp @loop
@done:  lda n_rel
        beq @end
        lda sum
        sta num
        lda sum+1
        sta num+1
        lda sum+2
        sta num+2
        lda n_rel
        sta den
        lda #0
        sta den+1
        jsr div24
        lda num
        sta avg
        lda num+1
        sta avg+1
@end:   rts

; C=1 if event X is a reliable reading (at least MIN_RELIABLE).
is_reliable:
        lda ev_rpm_hi,x
        cmp #>MIN_RELIABLE
        bcc @no
        bne @yes
        lda ev_rpm_lo,x
        cmp #<MIN_RELIABLE
        bcc @no
@yes:   sec
        rts
@no:    clc
        rts

div24:                          ; num = num / den (den 16-bit, non-zero)
        lda #0
        sta rem
        sta rem+1
        sta rem+2
        ldx #24
@l:     asl num
        rol num+1
        rol num+2
        rol rem
        rol rem+1
        rol rem+2
        lda rem+2
        bne @sub
        lda rem+1
        cmp den+1
        bcc @no
        bne @sub
        lda rem
        cmp den
        bcc @no
@sub:   sec
        lda rem
        sbc den
        sta rem
        lda rem+1
        sbc den+1
        sta rem+1
        lda rem+2
        sbc #0
        sta rem+2
        inc num
@no:    dex
        bne @l
        rts

; ---------------------------------------------------------------------------
; Redraw the page: limits, what DOS said, the latest reading with a bar, the
; figures for the last readings, and a verdict or what is seen while waiting.
speed_report:
        jsr draw_screen
        PRINTLNC C_WHITE, "Speed Test"
        PRINTC C_GREY, " Limits "
        lda rpm_low
        sta pv
        lda rpm_low+1
        sta pv+1
        jsr print_tenths
        PRINT " to "
        lda rpm_high
        sta pv
        lda rpm_high+1
        sta pv+1
        jsr print_tenths
        PRINTLN " RPM"
        lda dos_pre
        beq :+
        COLOR C_YELL            ; so a read problem is not mistaken for a speed problem
        PRINT " DOS: "
        jsr print_stat
        jsr vid_nl
:       jsr vid_nl
        jsr speed_stats
        lda ev_count
        jeq @waiting
        lda n_rel
        jeq @slow
        PRINTC C_WHITE, " Now      "
        ldx ev_count
        dex
        stx sp_i
        ldy #C_GREY
        jsr is_reliable
        bcc @color
        jsr classify
        ldy #C_GREEN
        cmp #1
        beq @color
        ldy #C_RED
@color: sty vid_color
        ldx sp_i
        lda ev_rpm_lo,x
        sta pv
        lda ev_rpm_hi,x
        sta pv+1
        jsr print_tenths
        PRINTLNC C_GREY, " RPM"
        PRINT " "
        ldx sp_i
        jsr print_bar
        PRINT " Average  "
        lda avg
        sta pv
        lda avg+1
        sta pv+1
        jsr print_tenths
        jsr vid_nl
        PRINT " Min      "
        lda vmin
        sta pv
        lda vmin+1
        sta pv+1
        jsr print_tenths
        jsr vid_nl
        PRINT " Max      "
        lda vmax
        sta pv
        lda vmax+1
        sta pv+1
        jsr print_tenths
        jsr vid_nl
        PRINT " (last 10 readings)  Turns "
        lda turns+1
        bne :+
        lda turns
        jsr vid_dec8
        jmp @turned
:       PRINT "99+"
@turned:
        jsr vid_nl
        jsr vid_nl
        lda n_rel
        cmp #3
        bcs @verdict
        lda running
        jne @footer
        PRINTLNC C_YELL, " Too few revolutions to judge"
        jmp @footer
@verdict:
        jsr speed_verdict
        jmp @footer
@slow:  PRINTLNC C_YELL, " Only slow readings (under 200 RPM)"
        jmp @footer
@waiting:
        lda running
        beq :+
        PRINTC C_YELL, " Waiting for a revolution"
        jmp @why
:       PRINTC C_RED, " No revolutions measured"
@why:   jsr vid_nl
        jsr speed_why
@footer:
        COLOR C_GREY
        lda running
        beq :+
        PRINT " Any key stops"
        jmp vid_nl
:       lda dos_note
        beq :+
        PRINTC C_YELL, " DOS after test: "
        jsr print_stat
        jsr vid_nl
        COLOR C_GREY
:       PRINT " R again; other key exits"
        jmp vid_nl

; The last ten readings against the limits.
speed_verdict:
        lda n_out
        bne @bad
        PRINTC C_GREEN, " Speed OK"
        jmp vid_nl
@bad:   COLOR C_RED
        lda avg+1
        cmp rpm_low+1
        bcc @slow
        bne :+
        lda avg
        cmp rpm_low
        bcc @slow
:       lda rpm_high+1
        cmp avg+1
        bcc @fast
        bne @unstable
        lda rpm_high
        cmp avg
        bcc @fast
@unstable:
        PRINT " Unstable: outside the limits"
        jmp vid_nl
@slow:  PRINT " Too slow"
        jmp vid_nl
@fast:  PRINT " Too fast"
        jmp vid_nl

; What the drive's reads say while no revolution has been measured: header, no-sync
; and bad-block counts, and what they suggest.
speed_why:
        lda tot_valid
        ora tot_valid+1
        ora tot_sync
        ora tot_sync+1
        ora tot_byte
        ora tot_byte+1
        ora tot_bad
        ora tot_bad+1
        jeq @none               ; no burst has finished yet
        PRINTC C_GREY, " Headers "
        lda tot_valid
        jsr vid_dec8
        PRINT "  No sync "
        lda tot_sync
        jsr vid_dec8
        PRINT "  Bad "
        lda tot_bad
        jsr vid_dec8
        jsr vid_nl
        lda tot_valid
        ora tot_valid+1
        jne @partial
        lda tot_bad
        cmp tot_sync
        bcc @nosync
        PRINTLN " Sync but no valid header: speed"
        PRINT " far off, wrong disk or bad track 18"
        jmp vid_nl
@nosync:
        PRINTLN " No sync: no disk, motor not turning"
        PRINT " or a read-electronics fault"
        jmp vid_nl
@partial:
        PRINT " Headers read, but never a full turn"
        jmp vid_nl
@none:  rts

pl_speed:
        .incbin "../build/speed.bin"
pl_speed_end:
