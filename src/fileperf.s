; fileperf.s -- file-level performance test (overlay).
; Writes a 1,024-byte file over IEC, reads it back and verifies it, scratches
; it, then times DOS reads on the outer tracks. Never replaces an existing file.
.macpack longbranch
.import draw_screen, sel_present, select_drive_key, cache_status, comm_fail, ui_tick
.import print_missing_drive, print_buffers_busy, print_stat, tod_reset
.import vid_pstr, vid_putc, vid_hex, vid_dec8, vid_nl
.import key_wait, key_get
.import sector_check_buffers, sector_init, sector_init_unchecked, sector_job, sector_count, drv_status, drv_command, drv_open15, drv_wait_status
.import iec_listen, iec_second, iec_out, iec_out_eoi, iec_unlisten
.import iec_talk, iec_tksa, iec_in, iec_untalk, iec_abort, iec_delay_ms
.importzp drv_dev, drv_src, drv_len, sector_state, iec_eoi, iec_err, vid_color, track, sector, job_res, testkey
.import drv_stat
.export file_performance, fileperf_confirm, fileperf_format_confirm, fileperf_wait, fp_outer
.exportzp fp_failed, fp_owned, fp_channel, fp_page, fp_index

.macro PRINT s
        jsr vid_pstr
        .asciiz s
.endmacro

.segment "ZEROPAGE"
fp_index: .res 1
fp_page: .res 1
fp_channel: .res 1
fp_owned: .res 1
fp_failed: .res 1
fp_value: .res 1
fp_format: .res 1
fp_close_tries: .res 1

.segment "FILEOVERLAY"
file_performance:
        lda #0
        sta fp_format
        jsr draw_screen
        lda #1
        sta vid_color
        PRINT "File Performance Test"
        jsr vid_nl
        lda #15
        sta vid_color
        PRINT " Writes, reads and deletes 1024 bytes."
        jsr vid_nl
        PRINT " Uses file DIAG-PERF; no overwrite."
        jsr vid_nl
        PRINT " Deletes files with that exact name."
        jsr vid_nl
        PRINT " Also times track 1 and 35 DOS reads."
        jsr vid_nl
        PRINT " Do not remove disk while running."
        jsr vid_nl
        PRINT " Y starts; F formats first; N exits."
        jsr vid_nl
        jsr sel_present
        bne :+
        lda #2
        sta vid_color
        jsr print_missing_drive
        jsr vid_nl
:
fileperf_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs file_performance
        cmp #'N'
        jeq fp_exit
        cmp #$03
        jeq fp_exit
        cmp #'F'
        jeq fp_format_prompt
        cmp #'Y'
        bne fileperf_confirm
fileperf_confirm_start:
        jsr sel_present
        jeq file_performance
        lda #0
        sta fp_channel
        sta fp_owned
        sta fp_failed
        jsr sector_check_buffers
        bcc :+
        lda sector_state
        cmp #5
        jne fp_comm
        lda #2
        sta vid_color
        jsr print_buffers_busy
        jsr vid_nl
        jmp fileperf_wait
:
        lda fp_format
        beq @no_format
        lda #<fp_format_cmd
        sta drv_src
        lda #>fp_format_cmd
        sta drv_src+1
        lda #fp_format_cmd_end-fp_format_cmd
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        jcs fp_format_error
        PRINT " Formatting disk; please wait."
        jsr vid_nl
        lda #120
        jsr drv_wait_status
        jcs fp_format_error
        jsr cache_status
        jsr fp_status_ok
        bcc @no_format
        jsr fp_report_status
        jmp fileperf_wait
@no_format:
        jsr tod_reset
        lda #1
        sta fp_channel
        lda #$F1
        ldx #0
        jsr fp_open
        jcs fp_unknown
        jsr fp_status
        jcs fp_unknown
        jsr fp_status_ok
        bcc :+
        jsr fp_report_status
        jmp fp_close_unowned
:
        lda #1
        sta fp_owned
        lda drv_dev
        jsr iec_listen
        jcs fp_fail
        lda #$61
        jsr iec_second
        jcs fp_fail
        lda #0
        sta fp_page
        sta fp_index
@write:
        lda fp_index
        eor fp_page
        ldx fp_page
        cpx #3
        bne @normal
        ldx fp_index
        cpx #255
        beq @last
@normal:
        jsr iec_out
        jcs fp_fail
        inc fp_index
        bne @write
        inc fp_page
        jmp @write
@last:  jsr iec_out_eoi
        jcs fp_fail
        jsr iec_unlisten
        jcs fp_fail
        jsr fp_status
        jcs fp_uncertain
        jsr fp_status_ok
        jcs fp_write_status
        jsr fp_close
        jcs fp_uncertain
        jsr fp_status
        jcs fp_uncertain
        jsr fp_status_ok
        jcs fp_write_status
        PRINT " Write elapsed mm:ss.t: "
        jsr fp_time
        jsr tod_reset
        lda #2
        sta fp_channel
        lda #$F2
        ldx #1
        jsr fp_open
        jcs fp_fail
        jsr fp_status
        jcs fp_fail
        jsr fp_status_ok
        jcs fp_read_status
        lda drv_dev
        jsr iec_talk
        jcs fp_fail
        lda #$62
        jsr iec_tksa
        jcs fp_fail
        lda #0
        sta fp_page
        sta fp_index
@read:  jsr iec_in
        jcs fp_fail
        sta fp_value
        lda fp_index
        eor fp_page
        cmp fp_value
        jne fp_mismatch
        lda fp_page
        cmp #3
        bne @not_last
        lda fp_index
        cmp #255
        beq @last_read
@not_last:
        bit iec_eoi
        jmi fp_mismatch
        inc fp_index
        bne @read
        inc fp_page
        jmp @read
@last_read:
        bit iec_eoi
        jpl fp_mismatch
        jsr iec_untalk
        jcs fp_fail
        jsr fp_close
        jcs fp_uncertain
        jsr fp_status
        jcs fp_uncertain
        jsr fp_status_ok
        jcs fp_read_status
        PRINT " Read elapsed mm:ss.t:  "
        jsr fp_time
        PRINT " Data verified."
        jsr vid_nl
        jmp fp_cleanup

fp_write_status:
fp_read_status:
        jsr fp_report_status
        jmp fp_fail_cleanup
fp_mismatch:
        lda #2
        sta vid_color
        PRINT " Data mismatch or incorrect file length."
        jsr vid_nl
        jmp fp_fail_cleanup
fp_fail:
        jsr iec_abort
        jsr comm_fail
fp_fail_cleanup:
        lda #1
        sta fp_failed
        jsr fp_close
        jcs fp_uncertain
        jmp fp_cleanup
fp_close_unowned:
        jsr fp_close
        jcs fp_uncertain
        jmp fileperf_wait
fp_unknown:
        jsr comm_fail
        jsr fp_close
        lda #2
        sta vid_color
        PRINT " File creation uncertain; inspect disk."
        jsr vid_nl
        jmp fileperf_wait
fp_uncertain:
        jsr iec_abort
        jsr comm_fail
        lda #2
        sta vid_color
        PRINT " Cleanup uncertain; inspect DIAG-PERF."
        jsr vid_nl
        jmp fileperf_wait
fp_comm:
        jsr comm_fail
        jmp fileperf_wait
fp_format_error:
        jsr comm_fail
        PRINT " Format outcome unknown; inspect disk."
        jsr vid_nl
        jmp fileperf_wait

fp_cleanup:
        lda fp_owned
        jeq fileperf_wait
        lda #<fp_scratch
        sta drv_src
        lda #>fp_scratch
        sta drv_src+1
        lda #fp_scratch_end-fp_scratch
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        jcs fp_uncertain
        jsr fp_status
        jcs fp_uncertain
        lda drv_stat
        cmp #'0'
        jne fp_scratch_error
        lda drv_stat+1
        cmp #'1'
        jne fp_scratch_error
        ; Status text varies; require one scratched file in the track field.
        ldx #0
@find: lda drv_stat,x
        jeq fp_scratch_error
        cmp #','
        beq @found
        inx
        cpx #46
        bne @find
        jeq fp_scratch_error
@found:
        inx
@next: lda drv_stat,x
        jeq fp_scratch_error
        cmp #','
        beq @track
        inx
        cpx #46
        bne @next
        jeq fp_scratch_error
@track:
        inx
@spaces:
        cpx #44
        bcs fp_scratch_error
        lda drv_stat,x
        cmp #' '
        bne :+
        inx
        bne @spaces
:
        cmp #'0'
        jne fp_scratch_error
        lda drv_stat+1,x
        cmp #'1'
        jne fp_scratch_error
        lda drv_stat+2,x
        cmp #','
        jne fp_scratch_error
        lda #15
        sta vid_color
        PRINT " Test file deleted."
        jsr vid_nl
        lda fp_failed
        jne fileperf_wait
        jmp fp_outer
fp_scratch_error:
        jsr fp_report_status
        lda #2
        sta vid_color
        PRINT " Cleanup failed; inspect DIAG-PERF."
        jsr vid_nl
        jmp fileperf_wait

fp_outer:
        lda #15
        sta vid_color
        PRINT " Outer reads; Q/STOP cancels."
        jsr vid_nl
        ; The guard passed before this test and both test channels are closed.
        ; DOS leaves buffer 3 flagged in $024F after a file write, so the
        ; guard would now report a false positive.
        jsr sector_init_unchecked
        bcc :+
        lda sector_state
        cmp #4
        bne @init_other
        jsr fp_report_status
        jmp fileperf_wait
@init_other:
        cmp #5
        bne @init_comm
        lda #2
        sta vid_color
        jsr print_buffers_busy
        jsr vid_nl
        jmp fileperf_wait
@init_comm:
        jsr comm_fail
        jmp fileperf_wait
:
        lda #1
        sta track
@track:
        lda #0
        sta sector
        jsr tod_reset
@job:  jsr sector_job
        bcc @success
        lda sector_state
        cmp #3
        beq @init_comm
        lda #2
        sta vid_color
        PRINT " Read failed T"
        lda track
        jsr vid_dec8
        PRINT " S"
        lda sector
        jsr vid_dec8
        PRINT " job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        jmp fileperf_wait
@success:
        inc sector
        lda testkey
        beq :+
        ldx #0
        stx testkey
        jmp @key
:       jsr key_get
@key:   jsr select_drive_key
        jcs file_performance
        cmp #'Q'
        beq @cancel
        cmp #$03
        beq @cancel
        jsr sector_count
        cmp sector
        bne @job
        PRINT " Track "
        lda track
        jsr vid_dec8
        PRINT " elapsed mm:ss.t: "
        jsr fp_time
        lda track
        cmp #35
        beq fileperf_wait
        lda #35
        sta track
        jmp @track
@cancel:
        PRINT " Outer reads cancelled."
        jsr vid_nl
fileperf_wait:
        lda #15
        sta vid_color
        PRINT " R restart; Q exits."
@wait:  jsr key_wait
        jsr select_drive_key
        jcs file_performance
        cmp #'R'
        jeq file_performance
        cmp #'Q'
        jeq fp_exit
        cmp #$03
        bne @wait
fp_exit:
        rts

fp_format_prompt:
        jsr draw_screen
        lda #2
        sta vid_color
        PRINT " Format Before Performance Test"
        jsr vid_nl
        PRINT " All data on this disk will be lost."
        jsr vid_nl
        PRINT " Y formats and tests; N/STOP cancels."
        jsr vid_nl
fileperf_format_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs file_performance
        cmp #'N'
        jeq file_performance
        cmp #$03
        jeq fp_exit
        cmp #'Y'
        bne fileperf_format_confirm
        lda #1
        sta fp_format
        jmp fileperf_confirm_start

; A = OPEN secondary; X = 0 write, 1 read.
fp_open:
        sta fp_value
        lda fp_names_lo,x
        sta drv_src
        lda fp_names_hi,x
        sta drv_src+1
        lda drv_dev
        jsr iec_listen
        bcs @error
        lda fp_value
        jsr iec_second
        bcs @error
        ldy #0
@send: lda (drv_src),y
        iny
        cmp #0
        beq @error
        ldx #0
        stx fp_value
        pha
        lda (drv_src),y
        bne :+
        inc fp_value
:
        pla
        ldx fp_value
        bne @last
        jsr iec_out
        bcc @send
        bcs @error
@last: jsr iec_out_eoi
        bcs @error
        jsr iec_unlisten
        rts
@error:
        jsr iec_abort
        sec
        rts

fp_close:
        lda fp_channel
        beq @done
        ora #$E0
        sta fp_value
        lda drv_dev
        jsr iec_listen
        bcs @error
        lda fp_value
        jsr iec_second
        bcs @error
        lda #8
        sta fp_close_tries
@unlisten:
        jsr iec_unlisten
        bcc @closed
        lda iec_err
        cmp #2
        bne @error
        jsr iec_abort
        dec fp_close_tries
        beq @error
        ldx #250
        jsr iec_delay_ms
        jsr ui_tick
        jmp @unlisten
@closed:
        lda #0
        sta fp_channel
@done: clc
        rts
@error: jsr iec_abort
        sec
        rts

fp_status:
        lda #8
        jsr drv_wait_status
        bcs @error
        jsr cache_status
        clc
@error: rts
fp_status_ok:
        lda drv_stat
        cmp #'0'
        bne @bad
        lda drv_stat+1
        cmp #'0'
        bne @bad
        clc
        rts
@bad:  sec
        rts
fp_report_status:
        lda #2
        sta vid_color
        PRINT " DOS status: "
        jsr print_stat
        jsr vid_nl
        rts
fp_time:
        lda $DC0B
        lda $DC0A
        jsr vid_hex
        lda #':'
        jsr vid_putc
        lda $DC09
        jsr vid_hex
        lda #'.'
        jsr vid_putc
        lda $DC08
        and #$0F
        clc
        adc #'0'
        jsr vid_putc
        jmp vid_nl

fp_names_lo: .byte <fp_write_name, <fp_read_name
fp_names_hi: .byte >fp_write_name, >fp_read_name
fp_write_name: .asciiz "DIAG-PERF,P,W"
fp_read_name: .asciiz "DIAG-PERF,P,R"
fp_scratch: .byte "S0:DIAG-PERF"
fp_scratch_end:
fp_format_cmd: .byte "N:DIAG-PERF,DP"
fp_format_cmd_end:
