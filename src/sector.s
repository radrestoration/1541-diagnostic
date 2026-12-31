; sector.s -- disk tools that talk to DOS through jobs on a 1541-format disk.
;
; Resident part: sector viewer, error scan (1541 and 1571 geometry), directory,
; slow format, validate, timed track-18 read, and the shared helpers
; sector_check_buffers / sector_init / sector_job / sector_fetch.
; OVERLAY part: BAM viewer, initialize, DOS format and the alignment check.
;
; Every tool first refuses to run while DOS buffers 0-3 are allocated (open
; files), reports DOS and job errors with their codes, and honours the drive
; selection keys at interactive points.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.include "../drive/format.inc"
.import end_passed, end_done, end_failed, end_stopped
.import draw_screen, sel_present, cache_status, comm_fail, print_stat, print_job_media_hint, dos_result, select_drive_key
.import select_return_wait, print_buffers_busy, buffers_ready, head_unknown_comm, print_quit_prompt, res_ok, res_fail_text
.import tod_reset
.import vid_pstr, vid_putc, vid_hex, vid_dec8, vid_nl, vid_bol, vid_goto, vid_clrline
.importzp vid_color, vid_col
.import drv_open15, drv_close_all, drv_poke, drv_init_disk, drv_write, drv_job, drv_read, drv_command, drv_wait_status, drv_run, drv_run_exec
.import iec_listen, iec_second, iec_out_eoi, iec_unlisten, iec_talk, iec_tksa, iec_in, iec_untalk, iec_abort
.importzp iec_eoi
.importzp drv_addr, job_res, drv_dev, run_key, run_wait
.import drv_buf, drv_stat
.import key_wait, key_get, key_any
.importzp testkey
.import drv_run_set
.import drv_write_set
.import page_title
.export sector_viewer, sector_loop, sector_data, disk_scan, scan_sector, scan_wait
.export disk_directory, directory_loop, dir_wait
.exportzp dir_bad, dir_opened, dir_eof, dir_count, badlo, badhi
.ifndef ROM16
.export disk_scan_1571
.endif
.ifdef ROM16
disk_format = slow_format       ; the 16 KB ROM has no room for our own format
.export disk_format
.else
.export disk_format, fmt_confirm, fmt_wait
.exportzp fmt_bad, fmt_first, fmt_stat
.endif
.export slow_format, format_confirm, format_sector, format_cancel_after, format_wait
.export disk_validate, validate_confirm, validate_wait
.export disk_performance, performance_wait
.export sector_error, sector_check_buffers, sector_init, sector_init_unchecked, sector_job, sector_count, sector_fetch, fetch_track, sector_do_job, format_job
.exportzp joberr
.exportzp sector_state, track, sector
.export disk_bam, bam_loop, bam_wait
.export fast_format, fast_confirm, fast_wait, format_command, format_command_end
.export alignment_check, alignment_wait
.export alignment_table_next
.export align_read_track, align_center
.exportzp align_done
.ifndef ROM16
.export pl_ciatest, pl_ciatest_end
.endif


; Content rows 2-21 hold entries (row 0 is the banner, row 1 the title); row 22 holds the page prompt.
DIR_LINES = 19

.segment "ZEROPAGE"
track:  .res 1
track_limit: .res 1
sector: .res 1
page:   .res 1
state:  .res 1                 ; 0 empty, 1 valid, 2 job, 3 IEC, 4 DOS, 5 buffers busy
sector_state = state
joberr: .res 1
offset: .res 1
rows:   .res 1
cols:   .res 1
badlo:  .res 1
badhi:  .res 1
dir_count: .res 1
dir_opened: .res 1
dir_eof: .res 1
dir_byte: .res 1
dir_device: .res 1
dir_next_device: .res 1
dir_chars: .res 1
dir_raw_count: .res 1
dir_bad: .res 1
dir_value: .res 2
dir_digit: .res 1
dir_started: .res 1
perf_minutes: .res 1
perf_seconds: .res 1
perf_tenths: .res 1
perf_end: .res 1
bam_page: .res 1
bam_bits: .res 1
bam_bit: .res 1
bam_free: .res 1
bam_side: .res 1
bam_double: .res 1
align_done: .res 1
align_row: .res 1
align_percent_lo: .res 1
align_percent_hi: .res 1
align_percent_divisor: .res 1
align_percent_value: .res 1
align_percent_flag: .res 1
align_percent_kind: .res 1
align_scratch: .res 1
align_msgcol: .res 1             ; where the hint on row 20 ends: the spinner goes there
fmt_bad: .res 1                 ; tracks that failed
fmt_first: .res 1               ; the first of them, with its status and sector
fmt_stat: .res 1
fmt_sec: .res 1
fmt_loaded: .res 1
drv_src_text: .res 2
format_job: .res 1

.segment "BSS"
header: .res 2
scan_tbad: .res 1
scan_ft: .res 1
scan_fs: .res 1
scan_fj: .res 1
scan_row: .res 1
bam_counts: .res 35
align_params: .res 4
fmt_params: .res 5             ; track, ID1, ID2, half-steps first, spare
align_loaded: .res 1
align_at: .res 1               ; track the head is on
align_move: .res 1             ; half-steps to the next one, bit 7 = outward

.segment "DATA"
sector_data: .res 256
align_read_track: .res 35
align_center: .res 35
align_center_attempts: .res 35
align_between: .res 35
align_between_attempts: .res 35
align_why: .res 35              ; capture timeout at the centre: 1 sync, 2 bytes
align_bad: .res 1               ; tracks DOS failed on or that showed another number

.segment "CODE"
sector_title:
        PAGE "Sector Viewer"
        rts

sector_viewer:
        jsr sel_present
        bne @present
        jsr sector_title
        jsr select_return_wait
        jcs sector_viewer
        rts
@present:
        lda #18
        sta track
        lda #35
        sta track_limit
        lda #0
        sta sector
        sta page
        sta state

sector_draw:
        jsr sector_title
        PRINT " Layout: "
        lda track_limit
        cmp #70
        bne :+
        PRINT "1571 two-sided (1571 mode)"
        jmp :++
:       PRINT "1541 single-sided"
:
        jsr vid_nl
        PRINT " Track "
        lda track
        jsr vid_dec8
        PRINT "  Sector "
        lda sector
        jsr vid_dec8
        PRINT "  Page "
        lda page
        clc
        adc #1
        jsr vid_dec8
        PRINTLN "/4"
        PRINTLNC C_GREY, " T/U track  S/A sector  R read"
.ifdef ROM16
        PRINTLN " N/- page"
.else
        PRINTLN " N/- page  M layout"
.endif
        jsr print_quit_prompt
        lda state
        cmp #1
        jeq @data
        cmp #2
        beq @job
        cmp #3
        beq @comm
        cmp #4
        jeq @dos
        cmp #5
        jeq @busy
        jmp sector_loop
@job:
@comm:
@dos:
@busy:  jsr sector_error
        jmp sector_loop
@data: lda page
        asl
        asl
        asl
        asl
        asl
        asl
        sta offset
        lda #8
        sta rows
@row:  lda offset
        jsr vid_hex
        PRINT ": "
        lda #8
        sta cols
@byte: ldx offset
        lda sector_data,x
        jsr vid_hex
        lda #' '
        jsr vid_putc
        inc offset
        dec cols
        bne @byte
        jsr vid_nl
        dec rows
        bne @row

sector_loop:
        jsr key_wait
        jsr select_drive_key
        jcs sector_viewer
        cmp #'R'
        bne :+
        jsr sector_read
        jmp sector_draw
:       cmp #'T'
        bne :+
        inc track
        lda track
        cmp track_limit
        bcc @track_changed
        beq @track_changed
        lda #1
        sta track
@track_changed:
        lda #0
        sta sector
        sta page
        sta state
        jmp sector_draw
:       cmp #'U'
        bne :+
        dec track
        bne @track_changed
        lda track_limit
        sta track
        jmp @track_changed
:       cmp #'S'
        bne :+
        inc sector
        jsr sector_count
        cmp sector
        bne @sector_changed
        lda #0
        sta sector
@sector_changed:
        lda #0
        sta page
        sta state
        jmp sector_draw
:       cmp #'A'
        bne :+
        lda sector
        bne @dec_sector
        jsr sector_count
        sta sector
@dec_sector:
        dec sector
        jmp @sector_changed
:       cmp #'N'
        bne :+
        inc page
        lda page
        and #3
        sta page
        jmp sector_draw
:       cmp #'-'
        bne @mode
        dec page
        lda page
        and #3
        sta page
        jmp sector_draw
@mode:
.ifdef ROM16                    ; no 1571 layout in the 16 KB ROM
        rts
.else
        cmp #'M'
        beq :+
        rts
:
        lda track_limit
        cmp #35
        bne :+
        lda #70
        sta track_limit
        jmp @track_changed
:       lda #35
        sta track_limit
        lda track
        cmp #36
        jcc @track_changed
        lda #35
        sta track
        jmp @track_changed
.endif

; Standard 1541-format sectors per track.
sector_count:
        lda track
        cmp #36
        bcc :+
        sec
        sbc #35
:
        cmp #18
        bcs :+
        lda #21
        rts
:       cmp #25
        bcs :+
        lda #19
        rts
:       cmp #31
        bcs :+
        lda #18
        rts
:       lda #17
        rts

; DOS initialization populates the expected disk ID and BAM. Job 0 uses
; buffer $0300; buffer 4 ($0700) belongs to the BAM and is not touched.
sector_read:
        lda #0
        sta page
        jsr sector_init
        bcs @end
        jsr sector_fetch
@end:   rts

; Read sector 0 of track A (see sector_fetch).
fetch_track:
        sta track
        lda #0
        sta sector
; Read the selected sector into C64 RAM without repeating DOS initialization.
sector_fetch:
        jsr sector_job
        bcs @end
        lda #<DRV_CODE          ; buffer 0 in two reads of 128 bytes
@half:  sta drv_addr
        lda #>DRV_CODE
        sta drv_addr+1
        lda #128
        jsr drv_read
        jcs sector_comm
        ldx #0
        ldy drv_addr
:       lda drv_buf,x
        sta sector_data,y
        iny
        inx
        bpl :-
        lda drv_addr
        eor #$80
        bne @half
        lda #1
        sta state
@end:   rts

sector_init:
        lda #0
        sta state
        jsr sector_check_buffers
        bcc sector_init_unchecked
        rts
sector_init_unchecked:
        jsr drv_init_disk
        jcs sector_comm
        jsr cache_status
        lda drv_stat
        cmp #'0'
        jne sector_dos
        lda drv_stat+1
        cmp #'0'
        jne sector_dos
        clc
        rts

; Buffers 0-3 must be free: the payloads and raw jobs use drive RAM $0300-$07FF.
; This cartridge is the only controller on the bus, so a buffer that is taken is
; one of ours: a file a failed run could not close, or a buffer DOS 2.6 never gave
; back (it keeps one after writing a file, and after a command that ended in an
; error, with no channel left using it). Nobody can close anything from here but
; us, so close every channel, as CLOSE 15 does, check that none is left open, and
; hand back what no channel owns. Only if a channel stays open is it refused.
sector_check_buffers:
        jsr drv_open15
        jcs sector_comm
        jsr buffers_taken
        jcs sector_comm
        beq @free
        jsr drv_close_all
        jcs sector_comm
        jsr drv_open15
        jcs sector_comm
        SETPTR drv_addr, $022B  ; channel of each secondary address 0-14
        lda #15
        jsr drv_read
        jcs sector_comm
        ldx #14
:       lda drv_buf,x
        cmp #$FF                ; $FF: not open
        bne @open
        dex
        bpl :-
        jsr buffers_taken       ; what is still marked has no owner
        jcs sector_comm
        beq @free
        SETPTR drv_addr, $024F
        lda drv_buf
        and #$F0
        jsr drv_poke
        jcs sector_comm
        jsr buffers_taken
        jcs sector_comm
        bne @open
@free:  clc
        rts
@open:  lda #5
        sta state
        sec
        rts

; A = DOS buffers 0-3 marked in use in the allocation map ($024F), Z set if none.
; C=1 if the drive did not answer.
buffers_taken:
        SETPTR drv_addr, $024F
        lda #1
        jsr drv_read
        bcs :+
        lda drv_buf
        and #$0F
:       rts

sector_job:
        lda #$80
        sta format_job
        ; fall through
sector_do_job:
        lda track
        sta header
        lda sector
        sta header+1
        DRV_WRITE header, $0006, 2      ; job 0's track and sector
        bcs sector_comm
        lda format_job
        ldx #0
        jsr drv_job
        bcs sector_comm
        lda job_res
        cmp #1
        bne @job
        clc
        rts
@job:  sta joberr
        lda #2
        sta state
        sec
        rts
sector_comm:
        lda #3
        sta state
        sec
        rts
sector_dos:
        lda #4
        sta state
        sec
        rts

; Read the DOS-generated BASIC directory through channel 0, without issuing
; an explicit initialize command or drive-memory jobs.
sector_error:
        COLOR C_RED
        lda state
        cmp #4
        bne :+
        PRINTLN " Disk initialization failed"
        PRINT " DOS status: "
        jmp print_stat
:       cmp #5
        bne :+
        jmp print_buffers_busy
:       cmp #2
        bne :+
        PRINT " Read failed: job $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        lda joberr
        jmp print_job_media_hint
:       jmp comm_fail

dir_title:
        PAGE "Directory"
        rts

disk_directory:
        jsr dir_title
        lda #0
        sta dir_opened
        sta dir_eof
        sta dir_bad
        jsr sel_present
        jeq dir_wait
        jsr buffers_ready
        jcs dir_wait
        lda drv_dev
        sta dir_device
        jsr iec_listen
        jcs dir_error
        lda #$F0
        jsr iec_second
        jcs dir_error
        lda #1
        sta dir_opened
        lda #'$'
        jsr iec_out_eoi
        jcs dir_error
        jsr iec_unlisten
        jcs dir_error
        lda #8
        jsr drv_wait_status
        jcs dir_error
        jsr cache_status
        lda drv_stat
        cmp #'0'
        jne dir_dos_error
        lda drv_stat+1
        cmp #'0'
        jne dir_dos_error
        jsr dir_talk
        jcs dir_error
        jsr dir_read
        jcs dir_error
        jsr dir_read
        jcs dir_error

dir_page:
        jsr dir_title
        lda #0
        sta dir_count
@line:
        jsr dir_read
        jcs dir_error
        sta dir_byte
        jsr dir_read
        jcs dir_error
        ora dir_byte
        jeq dir_end
        jsr dir_read
        jcs dir_error
        sta dir_value
        jsr dir_read
        jcs dir_error
        sta dir_value+1
        PRINT " "
        jsr dir_decimal
        PRINT " "
        lda #0
        sta dir_chars
        sta dir_raw_count
@text: jsr dir_read
        jcs dir_error
        inc dir_raw_count
        bne :+
        lda #1
        sta dir_bad
        jmp dir_error
:
        cmp #0
        beq @line_done
        cmp #$12
        beq @text
        cmp #$92
        beq @text
        cmp #$A0
        bne :+
        lda #' '
        bne @char
:       cmp #$20
        bcc @unknown
        cmp #$7F
        bcc @char
@unknown:
        lda #'?'
@char:  ldx dir_chars
        cpx #30
        bcs @text
        jsr vid_putc
        inc dir_chars
        jmp @text
@line_done:
        jsr vid_nl
        lda dir_eof
        bne dir_end
        inc dir_count
        lda dir_count
        cmp #DIR_LINES
        jcc @line
        jsr iec_untalk
        jcs dir_error
        PRINT " N next page"
        jsr print_quit_prompt
directory_loop:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        lda drv_dev
        sta dir_next_device
        lda dir_device
        sta drv_dev
        jsr dir_close
        php
        lda dir_next_device
        sta drv_dev
        plp
        jcs dir_error
        jmp disk_directory
:
        cmp #'Q'
        beq dir_exit
        cmp #'N'
        bne directory_loop
        jsr dir_talk
        jcs dir_error
        jmp dir_page

dir_end:
        jsr iec_untalk
        jcs dir_error
        jsr dir_close
        jcs dir_error
        jmp dir_wait
dir_exit:
        jsr dir_close
        jcs dir_error
        rts

dir_talk:
        lda drv_dev
        jsr iec_talk
        bcs :+
        lda #$60
        jsr iec_tksa
:
        rts

; EOI can accompany the final byte, but not any following byte.
dir_read:
        lda dir_eof
        bne @truncated
        jsr iec_in
        bcs @return
        pha
        lda iec_eoi
        sta dir_eof
        pla
        clc
@return:
        rts
@truncated:
        lda #1
        sta dir_bad
        sec
        rts

; dir_opened stays set until the close has been sent, so a failed close is tried
; again on the way out (and the buffer check closes it in the end if not).
dir_close:
        lda dir_opened
        beq @done
        lda dir_device          ; the drive it was opened on
        jsr iec_listen
        bcs @fail
        lda #$E0
        jsr iec_second
        bcs @fail
        jsr iec_unlisten
        bcs @fail
        lda #0
        sta dir_opened
@done:  clc
        rts
@fail:  jsr iec_abort
        sec
        rts

dir_dos_error:
        PRINTLNC C_RED, " Directory open failed"
        PRINT " DOS status: "
        jsr print_stat
        jsr end_failed
        jsr dir_close
        jcc dir_wait
dir_error:
        jsr iec_abort
        jsr vid_nl
        lda dir_bad
        beq :+
        PRINTLNC C_RED, " Invalid or truncated directory"
        jmp :++
:
        jsr comm_fail
:
        jsr dir_close
        bcc dir_wait
        jsr comm_fail

dir_wait:
        jsr select_return_wait
        jcs disk_directory
        rts

; BAM entries describe sectors 0 upwards, with set bits indicating free sectors.
.segment "OVERLAY"
disk_bam:
        PAGE "BAM (1541/1571 Format)"
        jsr sel_present
        jeq bam_wait
        jsr sector_init
        bcc :+
        jsr sector_error
        jmp bam_wait
:
        lda #18
        jsr fetch_track
        bcc :+
        jsr sector_error
        jmp bam_wait
:
        lda sector_data+2
        cmp #$41
        beq :+
        PRINTLNC C_RED, " Unsupported BAM format"
        jmp bam_wait
:
        lda #0
        sta bam_page
        sta bam_side
        lda sector_data+3
        and #$80
        sta bam_double
        ldx #34
@save_counts:
        lda sector_data+$DD,x
        sta bam_counts,x
        dex
        bpl @save_counts

bam_draw:
        PAGE "BAM  . free  # used  ! count mismatch"
        PRINTLN " Tr Free  Sectors from 0"
        lda bam_page
        asl
        asl
        asl
        asl
        clc
        adc #1
        ldx bam_side
        beq :+
        clc
        adc #35
:
        sta track
        lda #16
        sta rows
@track:
        PRINT " "
        lda track
        cmp #10
        bcs :+
        PRINT " "
:       lda track
        jsr vid_dec8
        PRINT "  "
        lda track
        sec
        sbc #1
        ldx bam_side
        bne @side2
        asl
        asl
        clc
        adc #4
        sta offset
        tax
        lda sector_data,x
        jmp @count
@side2:
        sec
        sbc #35
        tax
        lda bam_counts,x
@count:
        pha
        cmp #10
        bcs :+
        PRINT " "
:       pla
        jsr vid_dec8
        PRINT "  "
        lda bam_side
        beq :+
        lda track
        sec
        sbc #36
        sta offset
        asl
        clc
        adc offset
        sta offset
        jmp @bits_ready
:
        inc offset
@bits_ready:
        jsr sector_count
        sta cols
        lda #0
        sta bam_bit
        sta bam_free
@sector:
        lda bam_bit
        bne :+
        ldx offset
        lda sector_data,x
        sta bam_bits
        inc offset
        lda #8
        sta bam_bit
:
        lsr bam_bits
        bcc @used
        inc bam_free
        lda #'.'
        bne @print
@used:  lda #'#'
@print: jsr vid_putc
        dec bam_bit
        dec cols
        bne @sector
        lda bam_side
        bne @count2
        lda track
        sec
        sbc #1
        asl
        asl
        clc
        adc #4
        tax
        lda sector_data,x
        jmp @compare
@count2:
        lda track
        sec
        sbc #36
        tax
        lda bam_counts,x
@compare:
        cmp bam_free
        beq :+
        lda #'!'
        jsr vid_putc
:
        jsr vid_nl
        inc track
        lda bam_side
        beq :+
        lda track
        cmp #71
        bne :++
        beq @footer
:
        lda track
        cmp #36
        beq @footer
:
        dec rows
        beq @footer
        jmp @track
@footer:
        PRINTC C_GREY, " N/- page  A/B side"
        jsr print_quit_prompt
bam_loop:
        jsr key_wait
        jsr select_drive_key
        jcs disk_bam
        cmp #'A'
        beq @reload
        cmp #'B'
        beq @second
        cmp #'N'
        bne @previous
        lda bam_page
        cmp #2
        beq bam_loop
        inc bam_page
        jmp bam_draw
@previous:
        cmp #'Q'
        beq @exit
        cmp #'-'
        bne bam_loop
        lda bam_page
        beq bam_loop
        dec bam_page
        jmp bam_draw
@reload:
        jmp disk_bam
@second:
        lda bam_side
        bne bam_loop
        lda bam_double
        bne :+
        jsr vid_nl
        PRINTLNC C_RED, " Disk is not marked double-sided"
        jmp bam_loop
:
        PAGE "BAM Side 2"
        lda #53
        jsr fetch_track
        bcc :+
        jsr sector_error
        jmp bam_wait
:
        lda #1
        sta bam_side
        lda #0
        sta bam_page
        jmp bam_draw
@exit:  rts

bam_wait:
        jsr select_return_wait
        bcs @retry
        rts
@retry: jmp disk_bam

fast_format:
fast_start:
        PAGE "DOS Format"
        PRINTLNC C_RED, " Formats the disk; erases all data"
        jsr sel_present
        bne :+
        jsr select_return_wait
        jcs fast_start
        rts
:       PRINTLNC C_GREY, " Disk name DIAGNOSTIC"
        PRINTLNC C_WHITE, " Y to start"
        jsr print_quit_prompt
fast_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs fast_start
        cmp #'Q'
        jeq fast_exit
        cmp #'Y'
        bne fast_confirm
        jsr buffers_ready
        jcs fast_failed
fast_send:
        DRV_CMD format_command, format_command_end
        jcs @comm
        PRINTC C_GREY, " Formatting"     ; the wait adds dots to this line
        lda #120
        jsr drv_wait_status
        bcs @comm
        jsr cache_status
        lda drv_stat
        cmp #'0'
        bne @dos_error
        lda drv_stat+1
        cmp #'0'
        bne @dos_error
        jsr res_ok
        jsr end_done
        jmp fast_wait
@dos_error:
@show:  jsr res_fail_text
        PRINTC C_RED, " DOS status: "
        jsr print_stat
        jmp fast_failed
@comm:  jsr vid_bol
        jsr comm_fail
fast_failed:
        jsr end_failed
fast_wait:
        jsr select_return_wait
        jcs fast_start
fast_exit: rts

; The disk name and ID used by every format.
format_command: .byte "N:DIAGNOSTIC,DI"
format_command_end:

alignment_check:
        PAGE "Alignment Check"
        jsr sel_present
        jeq alignment_wait
        jsr alignment_grid
        jsr align_msgs
        PRINT " Reading disk"
        jsr sector_init
        bcc :+
        jsr alignment_title
        jsr sector_error
        jmp alignment_failed
:
        lda #18
        jsr fetch_track
        bcc :+
        jsr alignment_title
        jsr sector_error
        jmp alignment_failed
:
        lda sector_data+2
        cmp #$41
        beq :+
        jsr alignment_title
        PRINTLNC C_RED, " Unsupported disk format"
        jmp alignment_failed
:
        lda sector_data+$a3
        sta align_params+2
        lda sector_data+$a2
        sta align_params+3
        lda #0
        sta align_loaded
        sta align_done
        sta align_bad
        lda #18                 ; DOS has just read track 18: start from there
        sta align_at
        lda #0
        sta run_key
        sta testkey
@release:
        jsr key_any             ; ignore the key that started the test
        bne @release
        jsr align_msgs
        PRINT {" ", X_STOPS}
        lda vid_col
        sta align_msgcol
        lda #1
        sta track
alignment_table_next:
        lda track
        sta align_params+1
        jsr align_mark
        jsr align_dots
        jsr sector_count
        sta align_params
        jsr align_sample
        jcs alignment_failed
        ldx align_done
        lda drv_buf+26
        sta align_read_track,x
        lda drv_buf+17
        sta align_center,x
        lda drv_buf+20
        sta align_why,x
        lda drv_buf+27
        ldy drv_buf+20
        beq :+
        ora #$80
:
        sta align_center_attempts,x
        lda drv_buf+19
        sta align_between,x
        lda drv_buf+29
        ldy drv_buf+22
        beq :+
        ora #$80
:
        sta align_between_attempts,x
        lda align_center,x      ; no good header with this disk's ID
        beq @bad
        txa
        clc
        adc #1
        cmp align_read_track,x
        beq @good
@bad:   inc align_bad
@good:
        lda align_done
        sta align_row
        jsr alignment_cell
        inc align_done
        jsr key_any
        bne @stopped
        lda run_key
        bne @stopped
        lda align_done
        cmp #35
        beq @finished
        clc
        adc #1
        sta track
        jmp alignment_table_next
@stopped:
        lda #0
        sta testkey
@up:    jsr key_any
        bne @up
        jsr align_dots          ; the head's trip home ticks on the progress line
        jsr align_home
        jcs alignment_failed
        jsr align_msgs
        jsr align_count
        jsr end_stopped
        jmp alignment_table_done
@finished:
        jsr align_dots
        jsr align_home
        jcs alignment_failed
        jsr align_msgs
        jsr align_count
        bcs @failed
        jsr end_done
        jmp alignment_table_done
@failed:
        jsr end_failed
alignment_table_done:
        jmp alignment_wait

; The head is moved by the payload, never by DOS jobs, so that an unreadable
; track cannot lose the position. align_at is where it is now.
; Move to `track` and sample it. C=1 after printing why that failed.
align_sample:
        lda track
        sta align_params+1
        sec
        sbc align_at
        bcs @in
        eor #$FF                ; outward: twice the distance, bit 7 set
        adc #1
        asl
        ora #$80
        bne @store
@in:    asl
@store: sta align_move
        lda track
        sta align_at
        DRV_WRITE align_move, DRV_RESULT+15, 1
        bcs @comm
        DRV_WRITE align_params, DRV_PARAM, 4
        bcs @comm
        RUN_SET align_payload, align_payload_end, $0400, 4, 29
        lda align_loaded        ; nothing else uses $0400: upload only once
        bne @again
        jsr drv_run
        bcs @lost
        inc align_loaded
        rts
@again: jsr drv_run_exec
        bcs @lost
        rts
@comm:  jsr alignment_title
        jsr comm_fail
        sec
        rts
@lost:  jsr alignment_title
        jsr head_unknown_comm
        sec
        rts

; Put the head back on track 18 and let DOS reload what the payload overwrote.
align_home:
        lda #18
        sta track
        jsr sector_count
        sta align_params
        jsr align_sample
        bcs @r
        jsr sector_init         ; a read error here is the disk's, already shown
        clc
@r:     rts

; The bad-track count, if any (C=1).
align_count:
        lda align_bad
        beq @none
        COLOR C_RED
        lda #' '
        jsr vid_putc
        lda align_bad
        jsr vid_dec8
        PRINT " bad tracks"
        sec
        rts
@none:  clc
        rts

; Rows 20-22 are scratch: result, hint and a progress line.
align_msgs:
        COLOR C_GREY
        ldx #20
:       lda #0
        stx align_scratch
        jsr vid_goto
        jsr vid_clrline
        ldx align_scratch
        inx
        cpx #23
        bne :-
        lda #0
        ldx #20
        jmp vid_goto

align_dots:
        COLOR C_GREY
        lda #0
        ldx #20
        jsr vid_goto
        lda align_msgcol        ; the spinner follows the hint on its own line
        sta vid_col
        rts

; X = track index 0-34: left column holds tracks 1-18, right column 19-35.
align_goto:
        txa
        cmp #18
        bcs @right
        clc
        adc #2
        tax
        lda #0
        jmp vid_goto
@right: sec
        sbc #18
        clc
        adc #2
        tax
        lda #20
        jmp vid_goto

; A = 0-100, right-aligned in three columns.
print_pad3:
        pha
        cmp #100
        bcs :+
        lda #' '
        jsr vid_putc
:       pla
; A = 0-99, right-aligned in two columns.
print_pad2:
        pha
        cmp #10
        bcs :+
        lda #' '
        jsr vid_putc
:       pla
        jmp vid_dec8

; Header plus every track number, with dim placeholders for the results.
alignment_grid:
        COLOR C_GREY
        lda #0
        ldx #1
        jsr vid_goto
        PRINT "Tr Rd On%  Btw%     Tr Rd On%  Btw%"
        lda #0
        sta align_row
@cell:  ldx align_row
        jsr align_goto
        COLOR C_DARK
        lda align_row
        clc
        adc #1
        jsr print_pad2
        PRINT " --   -    -"
        inc align_row
        lda align_row
        cmp #35
        bne @cell
        rts

; Highlight the track now being read.
align_mark:
        lda track
        sec
        sbc #1
        tax
        jsr align_goto
        COLOR C_YELL
        lda track
        jmp print_pad2

; Fill in the results for track index align_row.
alignment_cell:
        ldx align_row
        jsr align_goto
        COLOR C_GREY
        lda align_row
        clc
        adc #1
        jsr print_pad2
        lda #' '
        jsr vid_putc
        ldx align_row
        lda align_read_track,x
        bne @found
        COLOR C_RED             ; no track number read: say why, over the columns
        lda align_center_attempts,x
        and #$7F
        bne @garbled
        lda align_why,x
        cmp #1
        beq @nosync
        PRINT "no header   "
        rts
@nosync:
        PRINT "no sync     "
        rts
@garbled:
        PRINT "bad header  "
        rts
@found: pha
        lda align_row
        clc
        adc #1
        cmp align_read_track,x
        bne @wrong
        lda #C_GREEN
        bne @color
@wrong: lda #C_RED
@color: sta vid_color
        pla
        jsr print_pad2
        COLOR C_GREY
        lda #' '
        jsr vid_putc
        lda #0
        sta align_percent_kind
        ldx align_row
        lda align_center,x
        pha
        lda align_center_attempts,x
        tax
        pla
        jsr alignment_table_percent
        lda #' '
        jsr vid_putc
        lda #1
        sta align_percent_kind
        ldx align_row
        lda align_center_attempts,x
        and #$7f
        bne :+
        inc align_percent_kind  ; nothing read at the centre: show a dash
:
        lda align_between,x
        pha
        lda align_between_attempts,x
        tax
        pla
        jmp alignment_table_percent

alignment_title:
        PAGE "Alignment Check"
        rts
alignment_failed:
        jsr end_failed
alignment_wait:
        jsr select_return_wait
        jcs alignment_check
align_exit:
        rts

; A = valid headers, X = candidate count with bit 7 marking timeout.
alignment_table_percent:
        sta align_percent_value
        stx align_percent_flag
        txa
        and #$7f
        sta align_percent_divisor
        lda align_percent_kind
        beq :+
        lda #0                  ; a timeout half a track out is expected
        sta align_percent_flag
:
        lda align_percent_divisor
        bne @calculate
        lda align_percent_kind
        cmp #1
        bne @dash
        lda #C_GREEN            ; nothing readable between tracks is 0%
        sta vid_color
        lda #0
        jsr print_pad3
        jmp @timeout
@dash:  PRINT "  -"
        jmp @timeout
@calculate:
        lda #0
        sta align_percent_lo
        sta align_percent_hi
        ldx align_percent_value
        beq @divide
@multiply:
        lda align_percent_lo
        clc
        adc #100
        sta align_percent_lo
        bcc :+
        inc align_percent_hi
:
        dex
        bne @multiply
@divide:
        ldx #0
@subtract:
        lda align_percent_hi
        bne @subtract_value
        lda align_percent_lo
        cmp align_percent_divisor
        bcc @print
@subtract_value:
        lda align_percent_lo
        sec
        sbc align_percent_divisor
        sta align_percent_lo
        bcs :+
        dec align_percent_hi
:
        inx
        bne @subtract
@print: txa
        pha
        lda align_percent_kind
        bne @between_color
        cpx #100
        bcs @green
        cpx #80
        bcs @yellow
        bcc @red
@between_color:
        cpx #1
        bcc @green
        cpx #81
        bcc @yellow
@red:   lda #C_RED
        bne @set_color
@yellow:
        lda #C_YELL
        bne @set_color
@green: lda #C_GREEN
@set_color:
        sta vid_color
        pla
        jsr print_pad3
@timeout:
        lda align_percent_flag
        bpl @blank
        COLOR C_RED
        lda #'*'
        bne @marker
@blank: lda #' '
@marker:
        jsr vid_putc
        COLOR C_GREY
        rts

align_payload:
        .incbin "../build/align.bin"
align_payload_end:
.ifndef ROM16
pl_ciatest:
        .incbin "../build/ciatest.bin"
pl_ciatest_end:
.endif
.segment "CODE"

; Unsigned 16-bit decimal, without leading zeroes.
dir_decimal:
        lda #0
        sta dir_started
        ldx #0
@place:
        lda #0
        sta dir_digit
@subtract:
        lda dir_value+1
        cmp dir_tens_hi,x
        bcc @print
        bne @take
        lda dir_value
        cmp dir_tens_lo,x
        bcc @print
@take:  lda dir_value
        sec
        sbc dir_tens_lo,x
        sta dir_value
        lda dir_value+1
        sbc dir_tens_hi,x
        sta dir_value+1
        inc dir_digit
        bne @subtract
@print: lda dir_digit
        bne @emit
        lda dir_started
        bne @emit
        cpx #4
        bne @next
@emit:  lda #1
        sta dir_started
        lda dir_digit
        clc
        adc #'0'
        jsr vid_putc
@next:  inx
        cpx #5
        bne @place
        rts

dir_tens_lo: .byte <10000, <1000, <100, <10, <1
dir_tens_hi: .byte >10000, >1000, >100, >10, >1

.ifndef ROM16
.segment "OVERLAY"
; Our own format: the drive code in drive/format.s writes and reads back one track
; per run, so the progress and the reason for a failure are shown track by track.
; Afterwards DOS makes the empty directory (N: without an ID, which keeps the ID the
; headers carry), so the disk is an ordinary 1541 disk.
disk_format:
        PAGE "Format"
        jsr sel_present
        jeq fmt_wait
        PRINTLNC C_RED, " Erases all data on the disk"
        PRINTLNC C_GREY, " Writes every track and reads it back"
        PRINTLNC C_WHITE, " Y to start"
        jsr print_quit_prompt
fmt_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs disk_format
        cmp #'Q'
        jeq fmt_exit
        cmp #'Y'
        bne fmt_confirm
        jsr buffers_ready
        jcs fmt_failed
        PAGE "Format"
        lda #35
        sta track_limit
        jsr scan_grid
        jsr align_msgs
        PRINT {" Writing and reading back. ", X_STOPS}
        lda #0
        sta fmt_bad
        sta fmt_first
        sta fmt_loaded
        sta run_key
        lda #'D'
        sta fmt_params+1
        lda #'I'
        sta fmt_params+2
        lda #$ff                ; first knock against the stop: that is track 1
        sta fmt_params+3
        lda #1
        sta track
fmt_track:
        jsr scan_mark
        jsr fmt_run
        jcs fmt_comm
        lda drv_buf+1
        cmp #FMT_OK
        bne @bad
        lda #0
        sta scan_tbad
        jsr scan_cell
        jmp @next
@bad:   ldx fmt_first
        bne :+
        sta fmt_stat
        lda drv_buf+2
        sta fmt_sec
        lda track
        sta fmt_first
        lda drv_buf+1
:       pha
        inc fmt_bad
        lda track
        jsr scan_place
        COLOR C_RED
        lda track
        jsr print_pad2
        PRINT " !!"
        pla
        cmp #FMT_PROTECTED      ; every track would fail the same way
        jeq fmt_report
        cmp #FMT_NO_SYNC        ; nothing written to track 1 can be read back:
        bne @next               ; no disk, or the drive cannot write
        lda track
        cmp #1
        jeq fmt_report
@next:  lda #2                  ; the next track is two half-steps in
        sta fmt_params+3
        lda run_key
        jne fmt_stopped
        jsr key_get
        jne fmt_stopped
        inc track
        lda track
        cmp #36
        bcc fmt_track
        lda fmt_bad
        jne fmt_report
        jsr align_msgs
        PRINT " Writing the directory"
        jsr align_dots
        lda #$c0                ; DOS loses track of the head: bump it back to track 1
        ldx #0
        jsr drv_job
        jcs fmt_comm
        DRV_CMD format_command, format_command_end-3
        jcs fmt_comm
        lda #120
        jsr drv_wait_status
        jcs fmt_comm
        jsr cache_status
        lda drv_stat
        cmp #'0'
        bne @dos
        lda drv_stat+1
        cmp #'0'
        bne @dos
        jsr align_msgs
        jsr end_done
        jmp fmt_wait
@dos:   jsr align_msgs
        PRINTC C_RED, " DOS status: "
        jsr print_stat
        jmp fmt_failed
fmt_stopped:
        jsr align_msgs
        jsr end_stopped
        jmp fmt_wait
fmt_report:
        jsr align_msgs
        COLOR C_RED
        lda fmt_stat
        cmp #FMT_PROTECTED
        beq @why
        lda #' '
        jsr vid_putc
        lda fmt_bad
        jsr vid_dec8
        PRINTLN " bad tracks"
        PRINT " T"
        lda fmt_first
        jsr vid_dec8
        PRINT " S"
        lda fmt_sec
        jsr vid_dec8
        lda #','
        jsr vid_putc
@why:   lda #' '
        jsr vid_putc
        lda fmt_stat
        ldx #0
:       cmp fmt_codes,x
        beq :+
        inx
        cpx #4                  ; anything else reads as bad data
        bcc :-
:       txa
        asl
        tax
        lda fmt_text,x
        sta drv_src_text
        lda fmt_text+1,x
        sta drv_src_text+1
        ldy #0
:       lda (drv_src_text),y
        beq @end
        jsr vid_putc
        iny
        bne :-
@end:   jsr vid_nl
        lda fmt_stat
        cmp #FMT_NO_SYNC
        bne :+
        lda fmt_first
        cmp #1
        bne :+
        lda fmt_bad
        cmp #1
        bne :+
        PRINTLN " No disk, or the drive cannot write"
:       jmp fmt_failed
fmt_comm:
        jsr align_msgs
        jsr comm_fail
fmt_failed:
        jsr end_failed
fmt_wait:
        jsr select_return_wait
        jcs disk_format
fmt_exit:
        rts

; One track: set it up, run the drive code, collect status/sector/sector count.
fmt_run:
        lda track
        sta fmt_params
        DRV_WRITE fmt_params, DRV_PARAM, 4
        bcs @r
        lda #4                  ; a track takes about 0.9 s, the first (knock) 3.5 s
        ldx fmt_loaded
        bne :+
        lda #14
:       sta @wait
        RUN_SET format_payload, format_payload_end, $0300, 0, 3
        lda @wait
        sta run_wait
        lda fmt_loaded
        bne @again
        jsr drv_run
        bcs @r
        inc fmt_loaded
        rts
@again: jsr drv_run_exec
@r:     rts
@wait:  .byte 0

fmt_codes: .byte FMT_PROTECTED, FMT_NO_SYNC, FMT_NO_HEADER, FMT_BAD_HEADER, FMT_BAD_DATA
fmt_text:  .word fmt_t_prot, fmt_t_sync, fmt_t_none, fmt_t_head, fmt_t_data
fmt_t_prot: .asciiz "Write protected"
fmt_t_sync: .asciiz "no sync"
fmt_t_none: .asciiz "sector 0 not found"
fmt_t_head: .asciiz "bad header"
fmt_t_data: .asciiz "bad data"
format_payload:
        .incbin "../build/format.bin"
format_payload_end:

.endif

.segment "OVERLAY"
; A full DOS format establishes sector headers and a valid empty filesystem.
; Then read every sector into buffer 0. Progress is
; the error scan's track grid; messages and dots use rows 20-22.
slow_format:
        PAGE "Slow Format"
        jsr sel_present
        jeq format_wait
        PRINTLNC C_RED, " Erases all data on the disk"
        PRINTLNC C_GREY, " DOS formats it, then every sector is"
        PRINTLN " read back, track by track"
        PRINTLNC C_WHITE, " Y to start, 35 tracks"
.ifndef ROM16
        PRINTLN " B to start, 70 tracks (1571)"
.endif
        jsr print_quit_prompt
format_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs slow_format
        ldx #35
        cmp #'Y'
        beq format_begin
.ifndef ROM16
        ldx #70
        cmp #'B'
        beq format_begin
.endif
        cmp #'Q'
        bne format_confirm
        rts

format_begin:
        stx track_limit
        jsr buffers_ready
        jcs format_failed
        PAGE "Slow Format"
        jsr scan_grid
        jsr align_msgs
        PRINT " DOS format of all tracks"
        jsr align_dots
        DRV_CMD format_command, format_command_end
        jcs format_comm
        lda #120
        jsr drv_wait_status
        jcs format_comm
        jsr cache_status
        lda drv_stat
        cmp #'0'
        jne format_dos_error
        lda drv_stat+1
        cmp #'0'
        jne format_dos_error
        jsr align_msgs
        PRINT {" Reading every sector. ", X_STOPS}
        lda #1
        sta track
        lda #0
        sta sector

format_track:
        jsr scan_mark
        lda #39                 ; waits add no dots in the last column
        ldx #22
        jsr vid_goto
format_sector:
        lda #$80
        sta format_job
        jsr sector_do_job
        jcs format_error
        jsr key_get
        bne format_cancel_after
        inc sector
        jsr sector_count
        cmp sector
        bne format_sector
        lda #0
        sta sector
        sta scan_tbad
        jsr scan_cell
        inc track
        lda track
        cmp track_limit
        bcc format_track
        beq format_track
        jsr align_msgs
        jsr end_done
        jmp format_wait
format_cancel_after:
        jsr align_msgs
        jsr end_stopped
        jmp format_wait
format_error:
        lda state
        cmp #3
        jeq format_comm
        lda track               ; the track where it stopped, in red
        jsr scan_place
        COLOR C_RED
        lda track
        jsr print_pad2
        PRINT " !!"
        jsr align_msgs
        PRINTC C_RED, " T"
        lda track
        jsr vid_dec8
        PRINT " S"
        lda sector
        jsr vid_dec8
        PRINT " read job error $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        jmp format_failed
format_dos_error:
        jsr align_msgs
        PRINTLNC C_RED, " Format failed"
        PRINT " DOS status: "
        jsr print_stat
        jmp format_failed
format_comm:
        jsr align_msgs
        jsr comm_fail
format_failed:
        jsr end_failed
format_wait:
        jsr select_return_wait
        jcs slow_format
        rts

.segment "CODE"

; DOS validate rebuilds allocation information and can remove unclosed files.
disk_validate:
        PAGE "Validate Disk"
        jsr sel_present
        bne @warning
        jmp validate_wait
@warning:
        PRINTLNC C_RED, " Changes the disk"
        PRINTLNC C_GREY, " Unclosed files may be removed"
        PRINTLN " Close all drive files first"
        PRINTLNC C_WHITE, " Y to start"
        jsr print_quit_prompt
validate_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs disk_validate
        cmp #'Y'
        beq @go
        cmp #'Q'
        bne validate_confirm
        rts
@go:
        jsr buffers_ready
        jcs validate_failed
        DRV_CMD validate_command, validate_command_end
        bcs @comm
        lda #120
        jsr dos_result
        jcc validate_wait
@comm:  jsr comm_fail
validate_failed:
        jsr end_failed
validate_wait:
        jsr select_return_wait
        jcs disk_validate
        rts

validate_command: .byte "V0"
validate_command_end:

; Timed DOS read jobs on track 18. This is not a motor RPM measurement or
; IEC data throughput: sector contents remain in the drive buffer.
disk_performance:
        jsr performance_title
        jsr sel_present
        bne @present
        jmp performance_wait
@present:
        PRINTLNC C_GREY, " Track 18 sectors 0-18, DOS reads only"
        PRINTLN {" (not RPM or IEC speed). ", X_STOPS}
        jsr sector_init
        bcc @ready
        jsr sector_error
        jmp performance_failed
@ready:
        lda #18
        sta track
        lda #0
        sta sector
        jsr tod_reset
performance_loop:
        jsr sector_job
        php
        lda $DC0B
        lda $DC0A
        sta perf_minutes
        lda $DC09
        sta perf_seconds
        lda $DC08
        sta perf_tenths
        plp
        bcc @success
        lda state
        cmp #3
        beq @communication
        PRINTC C_RED, " Read failed at sector "
        lda sector
        jsr vid_dec8
        PRINT ": job $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        lda #1
        bne @end
@communication:
        jsr comm_fail
        lda #1
        bne @end
@success:
        inc sector
        jsr key_get
        bne @cancel
        lda sector
        cmp #19
        bne performance_loop
        lda #0
        beq @end
@cancel:
        lda #2
@end:   sta perf_end
        PRINTC C_GREY, " Sectors read: "
        lda sector
        jsr vid_dec8
        jsr vid_nl
        PRINT " Elapsed (mm:ss.t): "
        lda perf_minutes
        jsr vid_hex
        lda #':'
        jsr vid_putc
        lda perf_seconds
        jsr vid_hex
        lda #'.'
        jsr vid_putc
        lda perf_tenths
        and #$0F
        clc
        adc #'0'
        jsr vid_putc
        jsr vid_nl
        lda perf_end
        bne :+
        jsr end_passed
        jmp performance_wait
:       cmp #2
        bne performance_failed
        jsr end_stopped
        jmp performance_wait
performance_failed:
        jsr end_failed
performance_wait:
        jsr select_return_wait
        jcs disk_performance
        rts
performance_title:
        PAGE "Timed Disk Read"
        rts

; Read every sector without writing to disk; any key stops. One cell per track,
; like the alignment table: the track number, then OK or the bad-sector count.
.segment "OVERLAY"
disk_scan:
        lda #35
        sta track_limit
        jmp scan_setup
.ifndef ROM16
disk_scan_1571:
        lda #70
        sta track_limit
.endif
scan_setup:
        jsr scan_title
        jsr sel_present
        jeq scan_wait
        jsr scan_grid
        jsr align_msgs
        PRINTC C_GREY, {" ", X_STOPS}
        jsr align_dots          ; progress dots go on row 22, not under the message
        jsr sector_init
        jcc scan_start
        jsr scan_title          ; start again on a clean page, then the reason
        jsr sector_error
        jmp scan_failed

scan_start:
        lda #0
        sta badlo
        sta badhi
        sta scan_fj
        sta sector
        lda #1
        sta track
scan_track:
        jsr scan_mark
        jsr align_dots          ; progress dots go on row 22, not into the table
        lda #0
        sta scan_tbad
scan_sector:
        jsr sector_job
        bcc @next
        lda state
        cmp #3
        bne @bad
        jsr scan_title
        jsr comm_fail
        jmp scan_failed
@bad:   inc badlo
        bne :+
        inc badhi
:       inc scan_tbad
        lda scan_fj
        bne @next
        lda track               ; remember the first bad sector
        sta scan_ft
        lda sector
        sta scan_fs
        lda joberr
        sta scan_fj
@next:  jsr key_get
        bne scan_cancel
        inc sector
        jsr sector_count
        cmp sector
        bne scan_sector
        lda #0
        sta sector
        jsr scan_cell
        jsr align_dots
        inc track
        lda track
        cmp track_limit
        bcc scan_track
        beq scan_track
        lda #0                  ; finished
        beq scan_report
scan_cancel:
        lda #1
scan_report:
        pha
        jsr align_msgs
        lda badlo
        ora badhi
        bne :+
        pla                     ; a stopped scan has not seen the whole disk
        pha
        bne @stop
        PRINTC C_GREEN, " No bad sectors"
        jmp @end
:       PRINTC C_RED, " Bad: "
        lda badlo
        sta dir_value
        lda badhi
        sta dir_value+1
        jsr dir_decimal
        PRINT " first T"
        lda scan_ft
        jsr vid_dec8
        PRINT " S"
        lda scan_fs
        jsr vid_dec8
        PRINT " job $"
        lda scan_fj
        jsr vid_hex
@end:                           ; the verdict goes on the same row: the page has no spare one
@stop:  pla
        beq :+
        jsr scan_verdict
        PRINTLNC C_YELL, " Stopped"
        jmp scan_wait
:       jsr scan_verdict
        lda badlo
        ora badhi
        bne @bad
        PRINTLNC C_GREEN, " Passed"
        jmp scan_wait
@bad:   PRINTLNC C_RED, " Failed"
        jmp scan_wait
scan_verdict:
        lda #31
        ldx #20
        jmp vid_goto

scan_failed:
        jsr end_failed
scan_wait:
        jsr select_return_wait
        jcs scan_setup
        rts

scan_title:
        jsr draw_screen
        PRINTC C_WHITE, "Disk Error Scan - "
        lda track_limit
        cmp #70
        bne :+
        PRINT "1571 two-sided"
        jmp :++
:       PRINT "1541 single-sided"
:       jmp vid_nl

; Column headers and a placeholder cell for every track.
scan_grid:
        COLOR C_GREY
        ldx #0
@head:  stx align_scratch
        jsr scan_column
        ldx #1
        jsr vid_goto
        PRINT "Tr Result"
        ldx align_scratch
        inx
        cpx #2
        bcc @head
        lda track_limit
        cmp #70
        bne @headed
        cpx #4
        bne @head
@headed:
        lda #1
        sta track
@cell:  jsr scan_place
        COLOR C_DARK
        lda track
        jsr print_pad2
        PRINT " --"
        inc track
        lda track
        cmp track_limit
        bcc @cell
        beq @cell
        rts

; Highlight the track now being read.
scan_mark:
        lda track
        jsr scan_place
        COLOR C_YELL
        lda track
        jmp print_pad2

; Result for the track just read: OK in green, or its bad-sector count in red.
scan_cell:
        lda track
        jsr scan_place
        COLOR C_GREY
        lda track
        jsr print_pad2
        lda #' '
        jsr vid_putc
        lda scan_tbad
        bne :+
        PRINTC C_GREEN, "OK"
        rts
:       pha
        COLOR C_RED
        pla
        jmp print_pad2

; A = track: put the cursor at its cell. Columns hold 18 tracks each.
scan_place:
        sec
        sbc #1
        ldx #0
:       cmp #18
        bcc @row
        sbc #18
        inx
        bne :-
@row:   clc
        adc #2
        sta scan_row
        jsr scan_column
        ldx scan_row
        jmp vid_goto

; X = column 0-3: A = its screen column (two columns for 35 tracks, four for 70).
scan_column:
        lda track_limit
        cmp #70
        beq @four
        lda scan_cols2,x
        rts
@four:  lda scan_cols4,x
        rts
scan_cols2: .byte 0, 20
scan_cols4: .byte 0, 10, 20, 30

.segment "CODE"
