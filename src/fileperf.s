; fileperf.s -- the stress test (overlay).
; Formats the disk, writes a 32 KB file over IEC, reads it back and verifies it,
; scratches it, times DOS reads on tracks 1 and 35, then writes tracks 35, 18 and 1,
; reads them back and compares, several times. The first failure ends it.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.import end_passed, end_failed, end_stopped
.import sel_present, select_drive_key, cache_status, comm_fail, ui_tick
.import select_return_wait, print_buffers_busy, buffers_ready, print_stat, tod_reset
.import print_quit_prompt
.import vid_pstr, vid_putc, vid_hex, vid_dec8, vid_nl
.import key_wait, key_get
.import print_tod, res_ok, res_pos, res_fail_text
.import sector_init_unchecked, sector_job, sector_count, drv_wait_status
.import sector_fetch, sector_do_job, sector_data, drv_write, drv_write_set
.importzp format_job
.import iec_listen, iec_second, iec_out, iec_out_eoi, iec_unlisten
.import iec_talk, iec_tksa, iec_in, iec_untalk, iec_abort, iec_delay_ms
.importzp drv_dev, drv_src, sector_state, iec_eoi, iec_err, vid_color, vid_col, track, sector, job_res
.import drv_stat
.import drv_command
.import page_title
.export file_performance, fileperf_confirm, fileperf_wait, fp_outer, fp_stress, fp_exit
.exportzp fp_failed, fp_owned, fp_channel, fp_page, fp_index, fp_pass


.segment "ZEROPAGE"
fp_index: .res 1
fp_page: .res 1
fp_channel: .res 1
fp_owned: .res 1
fp_failed: .res 1
fp_value: .res 1
fp_close_tries: .res 1
fp_last: .res 1                 ; last 256-byte page of the file
fp_pass: .res 1
fp_trk: .res 1

STRESS_PASSES = 2

.segment "FILEOVERLAY"
file_performance:
        PAGE "Stress Test"
        PRINTLNC C_RED, " All data on this disk will be lost"
        PRINTLNC C_GREY, " Formats, writes and checks a 32 KB"
        PRINTLN " file, times reads on tracks 1, 35,"
        PRINTLN " then writes and checks tracks 35, 18, 1"
        PRINTLN " Takes several minutes"
        PRINTLNC C_WHITE, " Y to start"
        jsr print_quit_prompt
fileperf_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs file_performance
        cmp #'Q'
        jeq fp_exit
        cmp #'Y'
        bne fileperf_confirm
fileperf_confirm_start:
        jsr sel_present
        jeq file_performance
        PAGE "Stress Test"      ; one line per step, result at the right
        PRINTLNC C_GREY, {" Times in mm:ss.t. ", X_STOPS}
        lda #0
        sta fp_channel
        sta fp_owned
        sta fp_failed
        jsr buffers_ready
        jcs fp_failure
        PRINTC C_GREY, " Format disk"
        DRV_CMD fp_format_cmd, fp_format_cmd_end
        jcs fp_format_error
        lda #120
        jsr drv_wait_status
        jcs fp_format_error
        jsr cache_status
        jsr fp_status_ok
        bcc @formatted
        jsr fp_report_status
        jmp fp_failure
@formatted:
        jsr res_ok
        lda #127
        sta fp_last
        PRINTC C_GREY, " Write 32 KB"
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
        cpx fp_last
        bne @normal
        ldx fp_index
        cpx #255
        beq @last
@normal:
        jsr iec_out
        jcs fp_wfail
        inc fp_index
        bne @write
        inc fp_page
        jsr fp_dot
        jmp @write
@last:  jsr iec_out_eoi
        jcs fp_wfail
        jsr iec_unlisten
        jcs fp_wfail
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
        jsr fp_time
        PRINTC C_GREY, " Read and verify"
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
        jcs fp_rfail
        sta fp_value
        lda fp_index
        eor fp_page
        cmp fp_value
        jne fp_data_mismatch
        lda fp_page
        cmp fp_last
        bne @not_last
        lda fp_index
        cmp #255
        beq @last_read
@not_last:
        bit iec_eoi
        jmi fp_early_eoi
        inc fp_index
        bne @read
        inc fp_page
        jsr fp_dot
        jmp @read
@last_read:
        bit iec_eoi
        jpl fp_no_eoi
        jsr iec_untalk
        jcs fp_rfail
        jsr fp_close
        jcs fp_uncertain
        jsr fp_status
        jcs fp_uncertain
        jsr fp_status_ok
        jcs fp_read_status
        jsr fp_time
        jmp fp_cleanup

fp_write_status:
fp_read_status:
        jsr fp_report_status
        jmp fp_fail_cleanup
; The file read-back found something wrong at byte fp_page:fp_index.
fp_data_mismatch:
        jsr fp_mark
        PRINTC C_RED, " Data mismatch at $"
        jsr fp_pos_time
        PRINT " wrote $"
        lda fp_index
        eor fp_page
        jsr vid_hex
        PRINT " read $"
        lda fp_value
        jsr vid_hex
        jsr vid_nl
        jmp fp_fail_cleanup
fp_early_eoi:
        jsr fp_mark
        PRINTC C_RED, " File ended early at $"
        jsr fp_pos_time
        jmp fp_fail_cleanup
fp_no_eoi:
        jsr fp_mark
        PRINTC C_RED, " No end of file at $"
        jsr fp_pos_time
        jmp fp_fail_cleanup
fp_wfail:
        jsr iec_abort
        jsr fp_mark
        jsr comm_fail
        PRINT " Writing byte $"
        jsr fp_pos_time
        jmp fp_fail_cleanup
fp_rfail:
        jsr iec_abort
        jsr fp_mark
        jsr comm_fail
        PRINT " Reading byte $"
        jsr fp_pos_time
        jmp fp_fail_cleanup
; The byte offset in hex, and the time this step ran for.
fp_pos_time:
        lda fp_page
        jsr vid_hex
        lda fp_index
        jsr vid_hex
        PRINT " after "
        jmp print_tod
fp_fail:
        jsr iec_abort
        jsr fp_mark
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
        jmp fp_failure
fp_unknown:
        jsr fp_mark
        jsr comm_fail
        jsr fp_close
        PRINTLNC C_RED, " File creation uncertain; inspect disk"
        jmp fp_failure
fp_uncertain:
        jsr iec_abort
        jsr fp_mark
        jsr comm_fail
        PRINTLNC C_RED, " Cleanup uncertain; inspect DIAG-PERF"
        jmp fp_failure
fp_format_error:
        jsr fp_mark
        jsr comm_fail
        PRINTLN " Format outcome unknown; inspect disk"
        jmp fp_failure

fp_cleanup:
        lda fp_owned
        jeq fp_failure
        PRINTC C_GREY, " Delete test file"
        DRV_CMD fp_scratch, fp_scratch_end
        jcs fp_uncertain
        lda #40                 ; scratching the 32 KB file takes seconds
        jsr fp_status_wait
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
        jsr res_ok
        lda fp_failed
        jne fp_failure
        jmp fp_outer
fp_scratch_error:
        jsr fp_report_status
        PRINTLNC C_RED, " Cleanup failed; inspect DIAG-PERF"
        jmp fp_failure

fp_outer:
        ; The guard passed before this test and both test channels are closed.
        ; DOS leaves buffer 3 flagged in $024F after a file write, so the
        ; guard would now report a false positive.
        jsr sector_init_unchecked
        bcc :+
        lda sector_state
        cmp #4
        bne @init_other
        jsr fp_report_status
        jmp fp_failure
@init_other:
        cmp #5
        bne @init_comm
        COLOR C_RED
        jsr print_buffers_busy
        jmp fp_failure
@init_comm:
        jsr fp_mark
        jsr comm_fail
        jmp fp_failure
:
        lda #1
        sta track
@track:
        PRINTC C_GREY, " Read track "
        lda track
        jsr vid_dec8
        lda #0
        sta sector
        jsr tod_reset
@job:  jsr sector_job
        bcc @success
        lda sector_state
        cmp #3
        beq @init_comm
        jsr fp_mark
        PRINTC C_RED, " Read failed: sector "
        lda sector
        jsr vid_dec8
        PRINT " job $"
        lda job_res
        jsr vid_hex
        jsr fp_job_name
        jsr vid_nl
        jsr print_tod_line
        jmp fp_failure
@success:
        inc sector
        jsr key_get
        jsr select_drive_key
        jcs file_performance
        cmp #0
        bne @cancel
        jsr sector_count
        cmp sector
        bne @job
        jsr fp_time
        lda track
        cmp #35
        jeq fp_stress
        lda #35
        sta track
        jmp @track
@cancel:
        jsr end_stopped
        jmp fileperf_wait
fp_passed:
        jsr end_passed
        jmp fileperf_wait
fp_failure:
        jsr end_failed
fp_ended:
fileperf_wait:
        jsr select_return_wait
        jcs file_performance
fp_exit:
        rts

; A dot every 4 KB, so a long transfer shows it is moving.
fp_dot: lda fp_page
        and #15
        bne :+
        jmp ui_tick
:       rts

fp_stress:
        lda #1
        sta fp_pass
@pass:  jsr fp_pass_label
        PRINT " write"
        lda #$90
        jsr fp_tracks
        jcs fp_ended
        jsr fp_pass_label
        PRINT " verify"
        lda #$80
        jsr fp_tracks
        jcs fp_ended
        inc fp_pass
        lda fp_pass
        cmp #STRESS_PASSES+1
        bne @pass
        jmp fp_passed

fp_pass_label:
        lda #0                  ; over any dot left by the disk initialize
        sta vid_col
        PRINTC C_GREY, " Pass "
        lda fp_pass
        jsr vid_dec8
        PRINT " of "
        lda #STRESS_PASSES
        jsr vid_dec8
        rts

; Write (A=$90) or read and compare (A=$80) every sector of the stress tracks.
; Prints the time, or why it stopped (C=1).
fp_tracks:
        sta fp_value
        lda #0
        sta fp_trk
        jsr tod_reset
@track: ldx fp_trk
        lda stress_tracks,x
        sta track
        lda stress_first,x
        sta sector
@sector:
        lda fp_value
        cmp #$90
        bne @read
        ldx #0                  ; the pattern differs per track and sector
:       txa
        eor sector
        eor track
        sta sector_data,x
        inx
        bne :-
        DRV_WRITE sector_data, $0300, 256
        bcs @comm
        lda #$90
        sta format_job
        jsr sector_do_job
        bcs @failed
        bcc @next
@read:  jsr sector_fetch
        bcs @failed
        ldx #0
:       txa
        eor sector
        eor track
        cmp sector_data,x
        bne @differs
        inx
        bne :-
@next:  jsr ui_tick              ; the spinner turns once a sector
        jsr key_get
        bne @cancel
        inc sector
        jsr sector_count
        cmp sector
        bne @sector
        inc fp_trk
        lda fp_trk
        cmp #stress_first-stress_tracks
        bne @track
        jsr fp_time
        clc
        rts
@cancel:
        jsr end_stopped
        sec
        rts
@comm:  jsr fp_mark
        jsr comm_fail
        jsr end_failed
        sec
        rts
@failed:
        lda sector_state
        cmp #3
        beq @comm
        jsr fp_where
        PRINT " job $"
        lda job_res
        jsr vid_hex
        jsr fp_job_name
        jsr vid_nl
        jsr print_tod_line
        jsr end_failed
        sec
        rts
@differs:
        stx fp_index            ; first differing byte, what was written and what came back
        sta fp_page
        lda sector_data,x
        sta fp_last
        lda #0
        sta fp_close_tries      ; how many bytes of this sector differ
        tax
:       txa
        eor sector
        eor track
        cmp sector_data,x
        beq :+
        inc fp_close_tries
:       inx
        bne :--
        jsr fp_where
        PRINTLN " data differs"
        PRINT " Byte $"
        lda fp_index
        jsr vid_hex
        PRINT " wrote $"
        lda fp_page
        jsr vid_hex
        PRINT " read $"
        lda fp_last
        jsr vid_hex
        jsr vid_nl
        PRINT " Bytes differing: "
        lda fp_close_tries
        bne :+
        PRINT "256"             ; all of them
        jmp :++
:       jsr vid_dec8
:       jsr vid_nl
        jsr print_tod_line
        jsr end_failed
        sec
        rts
; " Failed after mm:ss.t" for this stage.
print_tod_line:
        PRINT " After "
        jmp print_tod
; The DOS error behind job_res, in words.
fp_job_name:
        lda job_res
        sta fp_value
        ldx #0
@find:  lda job_codes,x
        beq @none
        cmp fp_value
        beq @found
        inx
        bne @find
@found: lda job_text_lo,x
        sta drv_src
        lda job_text_hi,x
        sta drv_src+1
        lda #' '
        jsr vid_putc
        ldy #0
:       lda (drv_src),y
        beq @none
        jsr vid_putc
        iny
        bne :-
@none:  rts
job_codes: .byte 2, 3, 4, 5, 7, 8, 9, 11, 15, 0
job_text_lo: .byte <jt_2, <jt_3, <jt_4, <jt_5, <jt_7, <jt_8, <jt_9, <jt_11, <jt_15
job_text_hi: .byte >jt_2, >jt_3, >jt_4, >jt_5, >jt_7, >jt_8, >jt_9, >jt_11, >jt_15
jt_2:  .asciiz "header not found"
jt_3:  .asciiz "no sync"
jt_4:  .asciiz "data block not found"
jt_5:  .asciiz "data checksum"
jt_7:  .asciiz "verify error"
jt_8:  .asciiz "write protect"
jt_9:  .asciiz "header checksum"
jt_11: .asciiz "disk ID mismatch"
jt_15: .asciiz "drive not ready"
fp_where:
        jsr fp_mark
        PRINTC C_RED, " Track "
        lda track
        jsr vid_dec8
        PRINT " sector "
        lda sector
        jsr vid_dec8
        rts

; Track 18 starts at sector 2, so the BAM and directory survive.
stress_tracks: .byte 35, 18, 1
stress_first:  .byte 0, 2, 0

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
fp_status_wait:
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
        jsr fp_mark
        PRINTC C_RED, " DOS status: "
        jmp print_stat

; Step time in the result column.
fp_time:
        jsr res_pos
        COLOR C_WHITE
        jmp print_tod
; Before an error message: "Fail" for the step on this line, if one is open.
fp_mark:
        lda vid_col
        beq :+
        jmp res_fail_text
:       rts

fp_names_lo: .byte <fp_write_name, <fp_read_name
fp_names_hi: .byte >fp_write_name, >fp_read_name
fp_write_name: .asciiz "DIAG-PERF,P,W"
fp_read_name: .asciiz "DIAG-PERF,P,R"
fp_scratch: .byte "S0:DIAG-PERF"
fp_scratch_end:
fp_format_cmd: .byte "N:DIAG-PERF,DP"
fp_format_cmd_end:
