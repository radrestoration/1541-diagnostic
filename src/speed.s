; speed.s -- spindle speed test: motor started from rest, one line per measured
; revolution, adjustable limits, and a verdict. Lives in the speed overlay.
;
; The drive payload (drive/speed.s) measures revolutions of whatever track the
; head is over, with no help from DOS, in bursts
; and cannot talk to the C64 while it runs, so the trace arrives burst by
; burst. The first burst starts from a stopped spindle, so its timestamps are
; measured from motor-on. Later bursts continue with the motor running; the
; gap between bursts is not timed, so their times are relative to the burst.
.macpack longbranch
.include "../inc/drive.inc"
.import draw_screen, sel_present, select_drive_key, comm_fail, print_buffers_busy
.import print_missing_drive, print_stat
.import sector_init, sector_fetch, sector_check_buffers
.importzp sector_state, track, sector
.import vid_pstr, vid_putc, vid_nl, vid_dec8
.importzp vid_color
.import key_wait, key_any, ui_tick
.importzp testkey
.import drv_write, drv_read, drv_run, drv_run_exec, drv_buf
.importzp drv_src, drv_addr, drv_len, run_src, run_len, run_addr, run_wait, run_nres, run_key
.import rpm_calculate
.importzp rpm_period, rpm_low, rpm_high, rpm_value
.export speed_test, speed_keys, speed_prepare, speed_run, speed_report, speed_stats
.export ev_count, ev_rpm_lo, ev_rpm_hi, ev_time, ev_burst, burst_no, first_hdr
.export sp_track, dos_note, tot_valid, tot_sync, tot_byte, tot_bad, n_rel, n_unrel, ok_idx, n_out, avg, wobble
.export vmin, vmax, print_event, print_tenths
.exportzp pv

.macro PRINT s
        jsr vid_pstr
        .asciiz s
.endmacro
.macro COLOR c
        lda #c
        sta vid_color
.endmacro

C_RED    = 2
C_GREEN  = 5
C_YELL   = 7
C_WHITE  = 1
C_GREY   = 15
C_DARK   = 11

DEF_LOW  = 2950             ; default limits, RPM tenths: 295.0 .. 305.0
DEF_HIGH = 3050
LIM_STEP = 10               ; 1.0 RPM per key press
MIN_RELIABLE = 2000         ; below 200 RPM a missed header could pass as a revolution
MAX_EVENTS   = 200
REST_TICKS   = 92           ; 65.5 ms ticks the spindle rests before the first burst (~6 s)
BURST_TICKS  = 56           ; payload burst length (~3.7 s)
FIRST_WAIT   = 40           ; 250 ms steps: rest + burst, then the payload is finished
NEXT_WAIT    = 16
PATIENCE     = 6            ; bursts to wait for the first readable revolution (~25 s)
SCALE_BASE   = 2700         ; bar scale: 270.0 .. 330.0 RPM in 20 columns of 3 RPM
SCALE_STEP   = 30

.segment "ZEROPAGE"
sp_i:      .res 1
sp_t:      .res 2
pv:        .res 2           ; value printed by print_tenths
pd:        .res 4
sp_n:      .res 1
sp_class:  .res 1
sp_off:    .res 1
sp_left:   .res 1
sp_c:      .res 3           ; cycle count to convert
sp_ct:     .res 3
sp_mk:     .res 1
sp_lo:     .res 1
sp_hi:     .res 1
sp_col:    .res 1
num:       .res 3           ; 24-bit division
den:       .res 2
quo:       .res 3
rem:       .res 3
dcount:    .res 1

.segment "SPEEDDATA"
ev_count:    .res 1
ev_rpm_lo:   .res MAX_EVENTS
ev_rpm_hi:   .res MAX_EVENTS
ev_time:     .res MAX_EVENTS
ev_burst:    .res MAX_EVENTS
burst_no:    .res 1
tot_valid:   .res 2
tot_sync:    .res 2
tot_byte:    .res 2
tot_bad:     .res 2
first_hdr:   .res 2         ; first valid header, tenths since motor-on; $FFFF none
sp_track:    .res 1         ; track the headers came from, 0 if none
dos_note:    .res 1         ; DOS did not re-initialize after the test
sp_ctl:      .res 3         ; mode, rest ticks, burst ticks
n_rel:       .res 1
n_unrel:     .res 1
ok_idx:      .res 1
n_out:       .res 1
sum:         .res 3
vmin:        .res 2
vmax:        .res 2
avg:         .res 2
wobble:      .res 2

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
        jsr draw_screen
        lda #C_WHITE
        sta vid_color
        PRINT "Speed Test"
        jsr vid_nl
        lda #0
        sta ev_count
        sta burst_no
        jsr sel_present
        bne :+
        lda #C_RED
        sta vid_color
        jsr print_missing_drive
        jsr vid_nl
        jmp speed_keys
:       jsr speed_prepare
        bcs speed_keys
        jsr speed_run
        bcs speed_keys          ; a failure is on screen; keep it there
        jsr speed_report
speed_keys:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp speed_restart
:       cmp #'R'
        jeq speed_restart
        ldx ev_count
        beq speed_exit
        cmp #$85                ; F1/F3 lower limit down/up, F5/F7 upper limit
        bne :+
        sec
        lda rpm_low
        sbc #LIM_STEP
        sta rpm_low
        lda rpm_low+1
        sbc #0
        sta rpm_low+1
        jmp speed_redraw
:       cmp #$86
        bne :+
        clc
        lda rpm_low
        adc #LIM_STEP
        sta rpm_low
        bcc @low_ok
        inc rpm_low+1
@low_ok:
        jsr clamp_low
        jmp speed_redraw
:       cmp #$87
        bne :+
        sec
        lda rpm_high
        sbc #LIM_STEP
        sta rpm_high
        lda rpm_high+1
        sbc #0
        sta rpm_high+1
        jsr clamp_high
        jmp speed_redraw
:       cmp #$88
        bne speed_exit
        clc
        lda rpm_high
        adc #LIM_STEP
        sta rpm_high
        bcc speed_redraw
        inc rpm_high+1
speed_redraw:
        jsr speed_report
        jmp speed_keys
speed_exit: rts

; Keep low <= high and both inside the 16-bit range the arithmetic accepts.
clamp_low:
        lda rpm_low+1
        cmp rpm_high+1
        bcc @ok
        bne @fix
        lda rpm_low
        cmp rpm_high
        bcc @ok
        beq @ok
@fix:   lda rpm_high
        sta rpm_low
        lda rpm_high+1
        sta rpm_low+1
@ok:    rts
clamp_high:
        lda rpm_high+1
        cmp rpm_low+1
        bcc @fix
        bne @ok
        lda rpm_high
        cmp rpm_low
        bcs @ok
@fix:   lda rpm_low
        sta rpm_high
        lda rpm_low+1
        sta rpm_high+1
@ok:    rts

; ---------------------------------------------------------------------------
; The payload overwrites drive RAM $0300-$07FF, so no DOS file may be open.
; DOS is used only to park the head on track 18 with the matching density
; setting; if it cannot read the disk the test goes ahead regardless, because
; a drive too slow or too fast for DOS is what this test is for.
; C=1 after printing why the test cannot start.
speed_prepare:
        jsr sector_check_buffers
        bcc @buffers_free
        lda #C_RED
        sta vid_color
        lda sector_state
        cmp #5
        bne :+
        jsr print_buffers_busy
        jsr vid_nl
        sec
        rts
:       jsr comm_fail
        sec
        rts
@buffers_free:
        lda #C_GREY
        sta vid_color
        PRINT " Positioning head..."
        jsr vid_nl
        jsr sector_init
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
        lda #C_RED
        sta vid_color
        jsr comm_fail
        sec
        rts
:       lda #C_YELL
        sta vid_color
        PRINT " DOS cannot read the disk."
        jsr vid_nl
        PRINT " Measuring anyway."
        jsr vid_nl
@ok:    clc
        rts

; ---------------------------------------------------------------------------
; Run bursts until a key is pressed, the event table is full, or (when no
; revolution has been read) the patience runs out. Always re-initializes the
; disk afterwards: the payload keeps its events in the drive's BAM buffer.
speed_run:
        lda #0
        sta tot_valid
        sta tot_valid+1
        sta tot_sync
        sta tot_sync+1
        sta tot_byte
        sta tot_byte+1
        sta tot_bad
        sta tot_bad+1
        lda #$FF
        sta first_hdr
        sta first_hdr+1
        lda #0
        sta sp_track
        sta dos_note
        lda #C_GREY
        sta vid_color
        PRINT " Spindle stops for 6 s, restarts."
        jsr vid_nl
        PRINT " Any key stops the trace."
        jsr vid_nl
        lda #1
        sta sp_ctl
        lda #REST_TICKS
        sta sp_ctl+1
@burst: lda #BURST_TICKS
        sta sp_ctl+2
        lda #<sp_ctl
        sta drv_src
        lda #>sp_ctl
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
        lda #0
        sta run_key
        sta testkey
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #31
        sta run_nres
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
        lda #FIRST_WAIT
        sta run_wait
        jsr drv_run
        jmp @ran
@resume:
        lda #NEXT_WAIT
        sta run_wait
        jsr drv_run_exec
@ran:   bcs @comm
        jsr speed_collect
        bcs @comm
        lda #0
        sta sp_ctl              ; later bursts keep the motor running
        inc burst_no
        lda run_key
        bne @stop
        jsr key_any
        bne @stop
        lda ev_count
        cmp #MAX_EVENTS-18
        bcs @stop
        cmp #1
        bcs @burst
        lda burst_no
        cmp #PATIENCE
        jcc @burst
@stop:  jmp speed_resync
@comm:  jsr vid_nl
        jsr comm_fail
        PRINT " Power-cycle the drive."
        jsr vid_nl
        jsr speed_resync
        sec
        rts

; Parse one burst: drv_buf+17.. holds the payload summary.
speed_collect:
        lda drv_buf+19          ; valid headers
        clc
        adc tot_valid
        sta tot_valid
        bcc :+
        inc tot_valid+1
:       lda drv_buf+20
        clc
        adc tot_sync
        sta tot_sync
        bcc :+
        inc tot_sync+1
:       lda drv_buf+21
        clc
        adc tot_byte
        sta tot_byte
        bcc :+
        inc tot_byte+1
:       lda drv_buf+22
        clc
        adc tot_bad
        sta tot_bad
        bcc :+
        inc tot_bad+1
:       lda sp_track            ; the track the payload found, from any burst
        bne :+
        lda drv_buf+31
        sta sp_track
:       lda burst_no            ; spin-up timing exists for the first burst only
        bne @events
        lda drv_buf+27
        and drv_buf+26
        and drv_buf+25
        cmp #$FF
        beq @events
        lda drv_buf+25
        sta sp_c
        lda drv_buf+26
        sta sp_c+1
        lda drv_buf+27
        sta sp_c+2
        jsr cycles_to_tenths
        sta first_hdr
        lda #0
        sta first_hdr+1
@events:
        lda drv_buf+17
        sta sp_left
        bne :+
        jsr print_no_events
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
        lda drv_buf+3,x
        sta sp_c
        lda drv_buf+4,x
        sta sp_c+1
        lda drv_buf+5,x
        sta sp_c+2
        jsr cycles_to_tenths
        sta sp_t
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
        bcs @skip
        lda rpm_value
        sta ev_rpm_lo,x
        lda rpm_value+1
        sta ev_rpm_hi,x
        lda sp_t
        sta ev_time,x
        lda burst_no
        sta ev_burst,x
        inc ev_count
        jsr print_event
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

print_no_events:
        lda #C_DARK
        sta vid_color
        PRINT " No revolution: "
        lda tot_valid
        jsr vid_dec8
        PRINT " hdr "
        lda tot_sync
        jsr vid_dec8
        PRINT " nosync"
        jmp vid_nl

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
        lda #C_RED
        sta vid_color
        PRINT " Drive did not re-initialize."
        jsr vid_nl
        jsr comm_fail
        sec
        rts
@ok:    clc
        rts

; ---------------------------------------------------------------------------
; Cycles (sp_c, 24-bit) to tenths of a second, clamped to 255.
cycles_to_tenths:
        ldx #0
@sub:   sec
        lda sp_c
        sbc #<100000
        sta sp_ct
        lda sp_c+1
        sbc #>100000
        sta sp_ct+1
        lda sp_c+2
        sbc #^100000
        bcc @done
        sta sp_c+2
        lda sp_ct
        sta sp_c
        lda sp_ct+1
        sta sp_c+1
        inx
        bne @sub
        dex
@done:  txa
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

; Event X: time, RPM, a flag and a bar showing the reading against the limits.
print_event:
        stx sp_i
        ldy #C_GREY
        lda ev_rpm_hi,x
        cmp #>MIN_RELIABLE
        bcc @color
        bne @reliable
        lda ev_rpm_lo,x
        cmp #<MIN_RELIABLE
        bcc @color
@reliable:
        jsr classify
        sta sp_class
        ldy #C_GREEN
        cmp #1
        beq @color
        ldy #C_RED
@color: sty vid_color
        lda #' '
        jsr vid_putc
        ldx sp_i
        lda ev_burst,x
        beq :+
        lda #'+'
        bne :++
:       lda #' '
:       jsr vid_putc
        ldx sp_i
        lda ev_time,x
        sta pv
        lda #0
        sta pv+1
        jsr print_tenths
        lda #' '
        jsr vid_putc
        ldx sp_i
        lda ev_rpm_lo,x
        sta pv
        lda ev_rpm_hi,x
        sta pv+1
        jsr print_tenths
        lda #' '
        jsr vid_putc
        ; flag: ? slow reading, < below, > above
        ldx sp_i
        lda ev_rpm_hi,x
        cmp #>MIN_RELIABLE
        bcc @unrel
        bne @flag
        lda ev_rpm_lo,x
        cmp #<MIN_RELIABLE
        bcs @flag
@unrel: lda #'?'
        bne @put
@flag:  lda sp_class
        bne :+
        lda #'<'
        bne @put
:       cmp #2
        bne :+
        lda #'>'
        bne @put
:       lda #' '
@put:   jsr vid_putc
        lda #' '
        jsr vid_putc
        ; bar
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
; Statistics over the stored events. Readings below MIN_RELIABLE are counted
; but not averaged. Once a reading is within the limits (the spindle has
; locked on), only that reading and later ones are judged.
speed_stats:
        lda #0
        sta n_rel
        sta n_unrel
        sta n_out
        sta sum
        sta sum+1
        sta sum+2
        sta vmax
        sta vmax+1
        sta avg
        sta avg+1
        sta wobble
        sta wobble+1
        lda #$FF
        sta ok_idx
        sta vmin
        sta vmin+1
        ldx #0
@scan:  cpx ev_count
        bcs @window
        jsr is_reliable
        bcs @rel
        inc n_unrel
        jmp @nx
@rel:   lda ok_idx
        cmp #$FF
        bne @nx
        jsr classify
        cmp #1
        bne @nx
        stx ok_idx
@nx:    inx
        jmp @scan
@window:
        ldx #0
        lda ok_idx
        cmp #$FF
        beq @loop
        tax
@loop:  cpx ev_count
        bcs @done
        jsr is_reliable
        bcc @skip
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
        beq @skip
        inc n_out
@skip:  inx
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
        sec                     ; wobble = (max - min) * 1000 / average, in tenths of a percent
        lda vmax
        sbc vmin
        sta num
        lda vmax+1
        sbc vmin+1
        sta num+1
        lda #0
        sta num+2
        jsr mul10
        jsr mul10
        jsr mul10
        lda avg
        sta den
        lda avg+1
        sta den+1
        ora den
        beq @end
        jsr div24
        lda num
        sta wobble
        lda num+1
        sta wobble+1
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

mul10:                          ; num *= 10 (24-bit)
        lda num
        sta sp_ct
        lda num+1
        sta sp_ct+1
        lda num+2
        sta sp_ct+2
        asl num
        rol num+1
        rol num+2
        ldy #3
:       asl sp_ct
        rol sp_ct+1
        rol sp_ct+2
        dey
        bne :-
        clc
        lda num
        adc sp_ct
        sta num
        lda num+1
        adc sp_ct+1
        sta num+1
        lda num+2
        adc sp_ct+2
        sta num+2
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
; Redraw the page from the stored events: trace tail, figures and verdict.
speed_report:
        jsr draw_screen
        lda #C_WHITE
        sta vid_color
        PRINT "Speed Test"
        jsr vid_nl
        lda #C_GREY
        sta vid_color
        PRINT " Limits "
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
        PRINT " RPM"
        lda sp_track
        beq :+
        PRINT "  Track "
        lda sp_track
        jsr vid_dec8
:       jsr vid_nl
        jsr speed_stats
        lda ev_count
        beq @figures
        sec
        sbc #TAIL
        bcs :+
        lda #0
:       sta sp_n
@tail:  ldx sp_n
        jsr print_event
        inc sp_n
        lda sp_n
        cmp ev_count
        bcc @tail
@figures:
        jsr vid_nl
        lda #C_GREY
        sta vid_color
        lda ev_count
        jeq @verdict
        lda n_rel
        beq @verdict
        PRINT " Revs "
        lda n_rel
        jsr vid_dec8
        PRINT "  Avg "
        lda avg
        sta pv
        lda avg+1
        sta pv+1
        jsr print_tenths
        jsr vid_nl
        PRINT " Min "
        lda vmin
        sta pv
        lda vmin+1
        sta pv+1
        jsr print_tenths
        PRINT "  Max "
        lda vmax
        sta pv
        lda vmax+1
        sta pv+1
        jsr print_tenths
        PRINT "  Wobble "
        lda wobble
        sta pv
        lda wobble+1
        sta pv+1
        jsr print_tenths
        PRINT "%"
        jsr vid_nl
@verdict:
        jsr speed_verdict
        lda #C_GREY
        sta vid_color
        lda ev_count
        beq @keys_short
        PRINT " F1/F3 low  F5/F7 high  R again"
        jsr vid_nl
@keys_short:
        lda dos_note
        beq :+
        lda #C_YELL
        sta vid_color
        PRINT " DOS after test: "
        jsr print_stat
        jsr vid_nl
        lda #C_GREY
        sta vid_color
:       PRINT " Other key exits."
        jmp vid_nl

TAIL = 11
SPINUP_WARN = 30            ; display threshold: warn if locking takes over 3.0 s

speed_verdict:
        lda ev_count
        jeq @none
        lda n_rel
        jeq @slow_only
        cmp #3
        jcc @few
        ; spin-up timing from the first burst
        lda #C_GREY
        sta vid_color
        lda first_hdr+1
        bmi :+                  ; $FFFF: no header timed
        PRINT " First header "
        lda first_hdr
        sta pv
        lda #0
        sta pv+1
        jsr print_tenths
        PRINT " s"
        jsr vid_nl
:       lda ok_idx
        cmp #$FF
        jeq @never
        tax
        lda ev_burst,x
        bne @later
        lda ev_time,x
        pha
        lda #C_GREY
        sta vid_color
        PRINT " In limits at "
        pla
        pha
        sta pv
        lda #0
        sta pv+1
        jsr print_tenths
        PRINT " s"
        jsr vid_nl
        pla
        cmp #SPINUP_WARN+1
        jcc @judge
        lda #C_YELL
        sta vid_color
        PRINT " Slow spin-up."
        jsr vid_nl
        jmp @judge
@later: lda #C_YELL
        sta vid_color
        PRINT " Not in limits in the first burst."
        jsr vid_nl
        jmp @judge
@never: lda avg+1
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
        lda #C_RED
        sta vid_color
        PRINT " Unstable: never within limits."
        jmp vid_nl
@slow:  lda #C_RED
        sta vid_color
        PRINT " Too slow: below the lower limit."
        jmp vid_nl
@fast:  lda #C_RED
        sta vid_color
        PRINT " Too fast: above the upper limit."
        jmp vid_nl
@judge: lda n_out
        bne :+
        lda #C_GREEN
        sta vid_color
        PRINT " Speed OK: all revolutions in limits."
        jmp vid_nl
:       lda #C_RED
        sta vid_color
        PRINT " Drifts out of limits: "
        lda n_out
        jsr vid_dec8
        PRINT " of "
        lda n_rel
        jsr vid_dec8
        jmp vid_nl
@few:   lda #C_YELL
        sta vid_color
        PRINT " Too few revolutions to judge."
        jmp vid_nl
@slow_only:
        lda #C_YELL
        sta vid_color
        PRINT " Only slow readings (<200 RPM)."
        jsr vid_nl
        PRINT " Not reliable as revolutions."
        jmp vid_nl
@none:  lda #C_RED
        sta vid_color
        PRINT " No revolutions measured."
        jsr vid_nl
        lda #C_GREY
        sta vid_color
        PRINT " Headers "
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
        PRINT " Sync but no valid header: speed"
        jsr vid_nl
        PRINT " far off, wrong disk or bad track 18."
        jmp vid_nl
@nosync:
        PRINT " No sync: no disk, motor not turning"
        jsr vid_nl
        PRINT " or a read-electronics fault."
        jmp vid_nl
@partial:
        PRINT " Headers read, but never a full turn."
        jmp vid_nl

pl_speed:
        .incbin "../build/speed.bin"
pl_speed_end:
