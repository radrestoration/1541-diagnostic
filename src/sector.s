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
.include "../inc/print.inc"
.import draw_screen, sel_present, cache_status, comm_fail, print_stat, select_drive_key
.import print_missing_drive, print_select_return, select_return_wait, print_buffers_busy
.import tod_reset
.import vid_pstr, vid_putc, vid_hex, vid_dec8, vid_nl, vid_goto, vid_clrline
.importzp vid_color
.import drv_open15, drv_init_disk, drv_write, drv_job, drv_read, drv_command, drv_wait_status, drv_status, drv_run, drv_run_exec
.import iec_listen, iec_second, iec_out_eoi, iec_unlisten, iec_talk, iec_tksa, iec_in, iec_untalk, iec_abort
.importzp iec_eoi
.importzp drv_src, drv_len, drv_addr, job_res, drv_dev, run_src, run_len, run_addr, run_wait, run_nres, run_key
.import drv_buf, drv_stat
.import key_wait, key_get, key_any
.importzp testkey
.export sector_viewer, sector_loop, sector_data, disk_scan, disk_scan_1571, scan_sector, scan_wait
.export disk_directory, directory_loop, dir_wait
.exportzp dir_bad, dir_opened, dir_eof, dir_count, badlo, badhi
.export slow_format, format_confirm, format_sector, format_cancel_after, format_wait
.export disk_validate, validate_confirm, validate_wait
.export disk_performance, performance_loop, performance_wait, performance_select_loop
.export sector_error, sector_check_buffers, sector_init, sector_init_unchecked, sector_job, sector_count, sector_fetch
.exportzp joberr
.exportzp sector_state, track, sector
.export disk_bam, bam_loop, bam_wait
.export fast_format, quick_format, fast_name_loop, fast_id_loop, fast_confirm, fast_wait
.export alignment_check, alignment_job, alignment_results, alignment_wait, alignment_sectors
.export alignment_half, alignment_half_keys, alignment_half_wait
.export alignment_table_next, alignment_table_done, alignment_table_keys, alignment_cell
.export align_read_track, align_center, align_center_attempts, align_between, align_between_attempts
.exportzp align_done
.export pl_ciatest, pl_ciatest_end


; Content rows 1-21 hold entries; row 22 holds the page prompt.
DIR_LINES = 21

.segment "ZEROPAGE"
track:  .res 1
track_limit: .res 1
sector: .res 1
page:   .res 1
state:  .res 1                 ; 0 empty, 1 valid, 2 job, 3 IEC, 4 DOS, 5 buffers busy
sector_state = state
joberr: .res 1
stage:  .res 1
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
format_job: .res 1
perf_minutes: .res 1
perf_seconds: .res 1
perf_tenths: .res 1
bam_page: .res 1
bam_bits: .res 1
bam_bit: .res 1
bam_free: .res 1
bam_side: .res 1
bam_double: .res 1
align_page: .res 1
align_pass: .res 1
align_bad: .res 1
align_track_bad: .res 1
align_target: .res 1
align_done: .res 1
align_row: .res 1
align_percent_lo: .res 1
align_percent_hi: .res 1
align_percent_divisor: .res 1
align_percent_value: .res 1
align_percent_flag: .res 1
align_percent_kind: .res 1
align_scratch: .res 1
fast_name_len: .res 1
fast_id_len: .res 1
fast_quick: .res 1

.segment "BSS"
header: .res 2
fast_command: .res 21
scan_tbad: .res 1
scan_ft: .res 1
scan_fs: .res 1
scan_fj: .res 1
scan_row: .res 1
bam_counts: .res 35
align_counts: .res 35
align_params: .res 4
align_loaded: .res 1

.segment "DATA"
sector_data: .res 256
align_read_track: .res 35
align_center: .res 35
align_center_attempts: .res 35
align_between: .res 35
align_between_attempts: .res 35

.segment "CODE"
sector_viewer:
        jsr sel_present
        bne @present
        jsr draw_screen
        PRINTLNC 1, "Sector Viewer"
        jsr select_return_wait
        bcc :+
        jmp sector_viewer
:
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
        jsr draw_screen
        PRINTLNC 1, "Sector Viewer"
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
        PRINTLNC 15, " T/U track  S/A sector  R read"
        PRINTLN " N/P page  M layout  other key exits"
        lda state
        cmp #1
        bne :+
        jmp @data
:       
        cmp #2
        beq @job
        cmp #3
        beq @comm
        cmp #4
        bne :+
        jmp @dos
:
        cmp #5
        bne :+
        jmp @busy
:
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
        bcc :+
        jmp sector_viewer
:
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
:       cmp #'P'
        bne @mode
        dec page
        lda page
        and #3
        sta page
        jmp sector_draw
@mode:  cmp #'M'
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
        bcs :+
        jmp @track_changed
:
        lda #35
        sta track
        jmp @track_changed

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

; Read the selected sector into C64 RAM without repeating DOS initialization.
sector_fetch:
        jsr sector_job
        bcs @end
        lda #0
        sta drv_addr
        lda #3
        sta drv_addr+1
        lda #5
        sta stage
        lda #128
        jsr drv_read
        bcc :+
        jmp sector_comm
:
        ldx #127
:       lda drv_buf,x
        sta sector_data,x
        dex
        bpl :-
        lda #$80
        sta drv_addr
        lda #3
        sta drv_addr+1
        lda #6
        sta stage
        lda #128
        jsr drv_read
        bcc :+
        jmp sector_comm
:
        ldx #127
:       lda drv_buf,x
        sta sector_data+128,x
        dex
        bpl :-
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
        lda #2
        sta stage
        jsr drv_init_disk
        bcc :+
        jmp sector_comm
:
        jsr cache_status
        lda drv_stat
        cmp #'0'
        beq :+
        jmp sector_dos
:
        lda drv_stat+1
        cmp #'0'
        beq :+
        jmp sector_dos
:
        clc
        rts

sector_check_buffers:
        lda #1
        sta stage
        jsr drv_open15
        bcc :+
        jmp sector_comm
:
        ; The DOS buffer allocation map owns buffers 0-3 while files are open.
        ; Do not initialize the disk or overwrite buffer 0 in that case.
        lda #$4F
        sta drv_addr
        lda #$02
        sta drv_addr+1
        lda #1
        jsr drv_read
        bcc :+
        jmp sector_comm
:
        lda drv_buf
        and #$0F
        beq :+
        lda #5
        sta state
        sec
        rts
:
        clc
        rts

sector_job:
        lda #$80
        sta format_job
        ; fall through
sector_do_job:
        lda track
        sta header
        lda sector
        sta header+1
        lda #<header
        sta drv_src
        lda #>header
        sta drv_src+1
        lda #2
        sta drv_len
        lda #0
        sta drv_len+1
        lda #$06
        sta drv_addr
        lda #0
        sta drv_addr+1
        lda #3
        sta stage
        jsr drv_write
        bcs sector_comm
        lda #4
        sta stage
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
        lda #2
        sta vid_color
        lda state
        cmp #4
        bne :+
        PRINT " Disk initialization failed: "
        jsr print_stat
        jsr vid_nl
        rts
:
        cmp #5
        bne :+
        jsr print_buffers_busy
        jsr vid_nl
        rts
:
        cmp #2
        bne :+
        PRINT " Read failed: job $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        rts
:
        jmp comm_fail

disk_directory:
        jsr draw_screen
        PRINTLNC 1, "Directory"
        lda #0
        sta dir_opened
        sta dir_eof
        sta dir_bad
        jsr sel_present
        jeq dir_wait
        jsr sector_check_buffers
        bcc @buffers_free
        lda sector_state
        cmp #5
        bne @buffer_error
        lda #2
        sta vid_color
        jsr print_buffers_busy
        jsr vid_nl
        jmp dir_wait
@buffer_error:
        jmp dir_error
@buffers_free:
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
        jsr draw_screen
        PRINTLNC 1, "Directory"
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
        PRINT " N next page; other key exits"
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
        cmp #'N'
        bne dir_exit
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

dir_close:
        lda dir_opened
        beq @done
        lda #0
        sta dir_opened
        lda drv_dev
        jsr iec_listen
        bcs @fail
        lda #$E0
        jsr iec_second
        bcs @fail
        jsr iec_unlisten
        bcs @fail
@done:  clc
        rts
@fail:  jsr iec_abort
        sec
        rts

dir_dos_error:
        PRINTC 2, " Directory open failed: "
        jsr print_stat
        jsr vid_nl
        jsr dir_close
        jcc dir_wait
dir_error:
        jsr iec_abort
        jsr vid_nl
        lda dir_bad
        beq :+
        PRINTLNC 2, " Invalid or truncated directory."
        jmp :++
:
        jsr comm_fail
:
        jsr dir_close
        bcc dir_wait
        jsr comm_fail

dir_wait:
        jsr select_return_wait
        bcc :+
        jmp disk_directory
:
        rts

; BAM entries describe sectors 0 upwards, with set bits indicating free sectors.
.segment "OVERLAY"
disk_bam:
        jsr draw_screen
        PRINTLNC 1, "BAM (1541/1571 Format)"
        jsr sel_present
        jeq bam_wait
        jsr sector_init
        bcc :+
        jsr sector_error
        jmp bam_wait
:
        lda #18
        sta track
        lda #0
        sta sector
        jsr sector_fetch
        bcc :+
        jsr sector_error
        jmp bam_wait
:
        lda sector_data+2
        cmp #$41
        beq :+
        PRINTLNC 2, " Unsupported BAM format."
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
        jsr draw_screen
        PRINTLNC 1, "BAM  . free  # used  ! count mismatch"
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
        PRINTC 15, " N/P page  A/B side  other key exits"
bam_loop:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp disk_bam
:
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
        cmp #'P'
        bne @exit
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
        PRINTLNC 2, " Disk is not marked double-sided."
        jmp bam_loop
:
        jsr draw_screen
        PRINTLNC 1, "BAM Side 2"
        lda #53
        sta track
        lda #0
        sta sector
        jsr sector_fetch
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
        lda #0
        sta fast_quick
        beq fast_start
quick_format:
        lda #1
        sta fast_quick
fast_start:
        lda #0
        sta fast_name_len
        sta fast_id_len
        lda #'N'
        sta fast_command
        lda #':'
        sta fast_command+1
fast_name_draw:
        jsr draw_screen
        lda #1
        sta vid_color
        jsr fast_title
        jsr sel_present
        bne :+
        jsr select_return_wait
        bcs fast_start
        rts
:
        PRINTLNC 2, " All data on disk will be erased."
        lda fast_quick
        beq :+
        PRINTLN " Disk must already be formatted."
        jmp @mode
:
        PRINTLN " DOS uses current drive mode."
@mode:
        PRINTC 15, " Name (1-16): "
        ldx #0
@name: cpx fast_name_len
        beq :+
        lda fast_command+2,x
        jsr vid_putc
        inx
        bne @name
:
        jsr vid_nl
        PRINTLN " RETURN accepts; DEL edits; STOP exits"
        PRINTLN " F3 then 8/9/0/1 types that digit."
fast_name_loop:
        jsr fast_key
        jcs fast_start
        cmp #$03
        beq @exit
        cmp #$14
        beq @delete
        cmp #$0D
        beq @accept
        jsr fast_valid_char
        bcs fast_name_loop
        ldx fast_name_len
        cpx #16
        bcs fast_name_loop
        sta fast_command+2,x
        inc fast_name_len
        jmp fast_name_draw
@delete:
        lda fast_name_len
        beq fast_name_loop
        dec fast_name_len
        jmp fast_name_draw
@accept:
        lda fast_name_len
        beq fast_name_loop
        lda #0
        sta fast_id_len
        lda fast_quick
        beq :+
        jmp fast_quick_accept
:
        jmp fast_id_draw
@exit:  rts

fast_id_draw:
        jsr draw_screen
        lda #1
        sta vid_color
        jsr fast_title
        PRINTLNC 2, " All data on disk will be erased."
        PRINTC 15, " Name: "
        ldx #0
@name: cpx fast_name_len
        beq :+
        lda fast_command+2,x
        jsr vid_putc
        inx
        bne @name
:
        jsr vid_nl
        PRINT " ID (2 characters): "
        ldx #0
@id:   cpx fast_id_len
        beq :+
        lda fast_command+19,x
        jsr vid_putc
        inx
        bne @id
:
        jsr vid_nl
        PRINTLN " RETURN accepts; DEL edits; STOP exits"
        PRINTLN " F3 then 8/9/0/1 types that digit."
fast_id_loop:
        jsr fast_key
        jcs fast_start
        cmp #$03
        jeq fast_exit
        cmp #$14
        beq @delete
        cmp #$0D
        beq @accept
        jsr fast_valid_char
        bcs fast_id_loop
        ldx fast_id_len
        cpx #2
        bcs fast_id_loop
        sta fast_command+19,x
        inc fast_id_len
        jmp fast_id_draw
@delete:
        lda fast_id_len
        beq fast_id_loop
        dec fast_id_len
        jmp fast_id_draw
@accept:
        lda fast_id_len
        cmp #2
        bne fast_id_loop
        ldx fast_name_len
        lda #','
        sta fast_command+2,x
        lda fast_command+19
        sta fast_command+3,x
        lda fast_command+20
        sta fast_command+4,x
fast_quick_accept:
        jsr vid_nl
        PRINTLNC 2, " Format this disk? Y; other key exits"
fast_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs fast_start
        cmp #'Y'
        jne fast_exit
        jsr sector_check_buffers
        bcc @ready
        lda state
        cmp #5
        jne @comm
        lda #2
        sta vid_color
        jsr print_buffers_busy
        jsr vid_nl
        jmp fast_wait
@ready:
        lda #<fast_command
        sta drv_src
        lda #>fast_command
        sta drv_src+1
        lda fast_name_len
        clc
        adc #2
        ldx fast_quick
        bne :+
        adc #3
:
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        bcs @comm
        PRINTLNC 15, " Formatting; please wait."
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
        PRINTC 1, " DOS status: "
        jmp @status
@dos_error:
        PRINTC 2, " Format failed: "
@status:
        jsr print_stat
        jsr vid_nl
        jmp fast_wait
@comm:  jsr comm_fail
fast_wait:
        jsr select_return_wait
        jcs fast_start
fast_exit: rts

fast_title:
        lda fast_quick
        bne :+
        PRINT "DOS Format"
        jmp vid_nl
:
        PRINT "Quick Format"
        jmp vid_nl

; Carry means drive changed; F3 escapes the four drive-selection digits.
fast_key:
        jsr key_wait
        cmp #$86
        bne @select
        jsr key_wait
        cmp #'8'
        beq @literal
        cmp #'9'
        beq @literal
        cmp #'0'
        beq @literal
        cmp #'1'
        beq @literal
        cmp #$03
        beq @literal
        lda #0
@literal:
        clc
        rts
@select:
        jmp select_drive_key
fast_valid_char:
        cmp #' '
        bcc @bad
        cmp #$60
        bcs @bad
        cmp #','
        beq @bad
        cmp #':'
        beq @bad
        cmp #'*'
        beq @bad
        cmp #'?'
        beq @bad
        clc
        rts
@bad:   sec
        rts

alignment_check:
        jsr draw_screen
        PRINTLNC 1, "Alignment Check"
        jsr sel_present
        jeq alignment_wait
        jsr alignment_grid
        jsr align_msgs
        PRINT " Reading disk"
        jsr sector_init
        bcc :+
        jsr align_msgs
        jsr sector_error
        jmp alignment_wait
:
        lda #18
        sta track
        lda #0
        sta sector
        jsr sector_fetch
        bcc :+
        jsr align_msgs
        jsr sector_error
        jmp alignment_wait
:
        lda sector_data+2
        cmp #$41
        beq :+
        jsr align_msgs
        PRINTLNC 2, " Unsupported disk format."
        jmp alignment_wait
:
        lda sector_data+$a3
        sta align_params+2
        lda sector_data+$a2
        sta align_params+3
        lda #0
        sta align_loaded
        sta align_done
        sta run_key
        sta testkey
@release:
        jsr key_any             ; ignore the key that started the test
        bne @release
        jsr align_msgs
        PRINT " Any key stops"
        lda #1
        sta track
alignment_table_next:
        lda track
        sta align_target
        sta align_params+1
        jsr align_mark
        jsr align_dots
        jsr sector_count
        ora #$80                ; flag: the table does not need the outward sample
        sta align_params
        lda #0
        sta sector
        jsr sector_job
        bcc @positioned
        lda state
        cmp #3
        bne @unreadable
        jsr align_msgs
        jsr comm_fail
        jmp alignment_wait
@unreadable:
        ldx align_done
        lda #0
        sta align_read_track,x
        sta align_center,x
        sta align_center_attempts,x
        sta align_between,x
        sta align_between_attempts,x
        jmp @recorded
@positioned:
        lda #<align_params
        sta drv_src
        lda #>align_params
        sta drv_src+1
        lda #<$0770
        sta drv_addr
        lda #>$0770
        sta drv_addr+1
        lda #4
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_write
        bcc :+
        jsr align_msgs
        jsr comm_fail
        jmp alignment_wait
:
        lda #<align_payload
        sta run_src
        lda #>align_payload
        sta run_src+1
        lda #<(align_payload_end-align_payload)
        sta run_len
        lda #>(align_payload_end-align_payload)
        sta run_len+1
        lda #<$0400
        sta run_addr
        lda #>$0400
        sta run_addr+1
        lda #6
        sta run_wait
        lda #29
        sta run_nres
        lda align_loaded        ; DOS jobs leave $0400 alone: upload only once
        bne @again
        jsr drv_run
        bcs @ran
        lda #1
        sta align_loaded
        bne @ran                ; (carry is still clear)
@again: jsr drv_run_exec
@ran:   bcc :+
        jsr align_msgs
        jsr comm_fail
        PRINTLN " Head state unknown; power-cycle drive."
        jmp alignment_wait
:
        ldx align_done
        lda drv_buf+26
        sta align_read_track,x
        lda drv_buf+17
        sta align_center,x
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
@recorded:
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
        jsr align_msgs
        PRINT " Stopped."
        jmp alignment_table_done
@finished:
        jsr align_msgs
        PRINT " Done."
alignment_table_done:
        jsr vid_nl
        PRINT " H detail  S reads  Other key exits"
alignment_table_keys:
        jsr key_wait
        jsr select_drive_key
        jcs alignment_check
        cmp #'H'
        jeq alignment_half
        cmp #'S'
        jeq alignment_sectors
        rts

; Rows 20-22 are scratch: result, hint and a progress line.
align_msgs:
        lda #15
        sta vid_color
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
        lda #15
        sta vid_color
        lda #0
        ldx #22
        jsr vid_goto
        jmp vid_clrline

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

; A = 0-99, right-aligned in two columns.
print_pad2:
        pha
        cmp #10
        bcs :+
        lda #' '
        jsr vid_putc
:       pla
        jmp vid_dec8

; A = 0-100, right-aligned in three columns.
print_pad3:
        pha
        cmp #10
        bcs :+
        lda #' '
        jsr vid_putc
:       pla
        pha
        cmp #100
        bcs :+
        lda #' '
        jsr vid_putc
:       pla
        jmp vid_dec8

; Header plus every track number, with dim placeholders for the results.
alignment_grid:
        lda #15
        sta vid_color
        lda #0
        ldx #1
        jsr vid_goto
        PRINT "Tr Rd On%  Btw%     Tr Rd On%  Btw%"
        lda #0
        sta align_row
@cell:  ldx align_row
        jsr align_goto
        lda #11
        sta vid_color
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
        lda #7
        sta vid_color
        lda track
        jmp print_pad2

; Fill in the results for track index align_row.
alignment_cell:
        ldx align_row
        jsr align_goto
        lda #15
        sta vid_color
        lda align_row
        clc
        adc #1
        jsr print_pad2
        lda #' '
        jsr vid_putc
        ldx align_row
        lda align_read_track,x
        bne :+
        PRINT "--"
        jmp @percent
:       pha
        lda align_row
        clc
        adc #1
        cmp align_read_track,x
        bne @wrong
        lda #5
        bne @color
@wrong: lda #2
@color: sta vid_color
        pla
        jsr print_pad2
        lda #15
        sta vid_color
@percent:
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

alignment_sectors:
        jsr sel_present
        jeq alignment_check
        jsr draw_screen
        PRINTLNC 1, "Reference Disk Check"
        PRINTLNC 15, " Initializing disk"
        jsr sector_init
        bcc :+
        jsr sector_error
        jmp alignment_wait
:
        lda #0
        sta align_bad
        sta align_track_bad
        lda #1
        sta track
align_track:
        lda #0
        sta sector
        sta align_pass
        sta align_track_bad
        PRINTC 15, " Track "
        lda track
        jsr vid_dec8
        jsr vid_nl
alignment_job:
        jsr sector_job
        bcc @read_done
        lda state
        cmp #3
        bne @bad
        jsr comm_fail
        jmp alignment_wait
@bad:  inc align_track_bad
        lda #1
        sta align_bad
@read_done:
        lda testkey
        beq :+
        ldx #0
        stx testkey
        jmp @key
:       jsr key_get
@key:   jsr select_drive_key
        jcs alignment_check
        cmp #0
        bne @cancel
        inc sector
        jsr sector_count
        cmp sector
        bne alignment_job
        lda align_pass
        bne @track_done
        inc align_pass
        lda #0
        sta sector
        jmp alignment_job
@track_done:
        ldx track
        dex
        lda align_track_bad
        sta align_counts,x
        inc track
        lda track
        cmp #36
        jne align_track
        lda #0
        sta align_page
        jmp alignment_results
@cancel:
        jsr vid_nl
        PRINTLNC 7, " Check cancelled; no result."
        jmp alignment_wait

alignment_results:
        jsr draw_screen
        PRINTLNC 1, "Reference Disk Read Results"
        lda align_bad
        beq :+
        PRINTC 2, " Errors: alignment or media/drive fault."
        jmp :++
:
        PRINTC 15, " No read errors; alignment not proven."
:
        jsr vid_nl
        PRINTLN " Tr Failed read jobs (two passes)"
        lda align_page
        asl
        asl
        asl
        asl
        clc
        adc #1
        sta track
        lda #16
        sta rows
@line:  PRINT " "
        lda track
        jsr vid_dec8
        PRINT "  "
        ldx track
        dex
        lda align_counts,x
        jsr vid_dec8
        PRINT " / "
        jsr sector_count
        asl
        jsr vid_dec8
        jsr vid_nl
        inc track
        lda track
        cmp #36
        beq @footer
        dec rows
        bne @line
@footer:
        PRINT " N/P page; other key exits"
@key:   jsr key_wait
        jsr select_drive_key
        jcs alignment_check
        cmp #'N'
        bne @previous
        lda align_page
        cmp #2
        beq @key
        inc align_page
        jmp alignment_results
@previous:
        cmp #'P'
        bne align_exit
        lda align_page
        beq @key
        dec align_page
        jmp alignment_results
alignment_wait:
        jsr select_return_wait
        jcs alignment_check
align_exit:
        rts

alignment_half:
        jsr draw_screen
        PRINTLNC 1, "Half-Track Header Comparison"
        PRINTLNC 15, " Use a known accurately aligned disk."
        PRINTLN " Counts are observations, not offsets."
        PRINTLN " A/B/C test track 2/18/34 (about 10 s);"
        PRINTLN " other key exits"
alignment_half_keys:
        jsr key_wait
        jsr select_drive_key
        jcs alignment_half
        cmp #'A'
        bne :+
        lda #2
        bne @chosen
:       cmp #'B'
        bne :+
        lda #18
        bne @chosen
:       cmp #'C'
        jne align_exit
        lda #34
@chosen:
        sta align_target
        jsr sel_present
        beq alignment_half_keys
        jsr draw_screen
        PRINTLNC 1, "Half-Track Header Comparison"
        PRINTLNC 15, " Initializing disk"
        jsr sector_init
        bcc :+
        jsr sector_error
        jmp alignment_half_wait
:
        lda #18
        sta track
        lda #0
        sta sector
        jsr sector_fetch
        bcc :+
        jsr sector_error
        jmp alignment_half_wait
:
        lda sector_data+2
        cmp #$41
        beq :+
        PRINTLNC 2, " Unsupported reference disk format."
        jmp alignment_half_wait
:
        lda sector_data+$a3
        sta align_params+2
        lda sector_data+$a2
        sta align_params+3
        lda align_target
        sta track
        sta align_params+1
        jsr sector_count
        sta align_params
        lda #0
        sta sector
        jsr sector_job
        bcc :+
        lda state
        cmp #2
        bne @seek_comm
        PRINTC 2, " Reference track read failed: job $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        jmp alignment_half_wait
@seek_comm:
        jsr comm_fail
        jmp alignment_half_wait
:
        lda #<align_params
        sta drv_src
        lda #>align_params
        sta drv_src+1
        lda #< $0770
        sta drv_addr
        lda #> $0770
        sta drv_addr+1
        lda #4
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_write
        bcc :+
        jsr comm_fail
        jmp alignment_half_wait
:
        PRINTLN " Sampling; do not address drive."
        lda #<align_payload
        sta run_src
        lda #>align_payload
        sta run_src+1
        lda #<(align_payload_end-align_payload)
        sta run_len
        lda #>(align_payload_end-align_payload)
        sta run_len+1
        lda #<$0400
        sta run_addr
        lda #>$0400
        sta run_addr+1
        lda #40
        sta run_wait
        lda #29
        sta run_nres
        jsr drv_run
        bcc :+
        jsr comm_fail
        PRINTLNC 2, " Head state unknown; power-cycle drive."
        jmp alignment_half_wait
:
        PRINT " Track "
        lda align_target
        jsr vid_dec8
        jsr vid_nl
        PRINTLN " Valid headers / attempted syncs:"
        PRINT " Center "
        lda drv_buf+17
        jsr vid_dec8
        PRINT "/"
        lda drv_buf+23
        jsr vid_dec8
        PRINT "  timeout $"
        lda drv_buf+20
        jsr vid_hex
        jsr vid_nl
        PRINT " Out    "
        lda drv_buf+18
        jsr vid_dec8
        PRINT "/"
        lda drv_buf+24
        jsr vid_dec8
        PRINT "  timeout $"
        lda drv_buf+21
        jsr vid_hex
        jsr vid_nl
        PRINT " In     "
        lda drv_buf+19
        jsr vid_dec8
        PRINT "/"
        lda drv_buf+25
        jsr vid_dec8
        PRINT "  timeout $"
        lda drv_buf+22
        jsr vid_hex
        jsr vid_nl
        PRINTLN " Timeout: 00 none, 01 sync, 02 byte."
alignment_half_wait:
        jsr select_return_wait
        jcs alignment_half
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
        lda #5                  ; nothing readable between tracks is 0%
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
@red:   lda #2
        bne @set_color
@yellow:
        lda #7
        bne @set_color
@green: lda #5
@set_color:
        sta vid_color
        pla
        jsr print_pad3
@timeout:
        lda align_percent_flag
        bpl @blank
        lda #2
        sta vid_color
        lda #'*'
        bne @marker
@blank: lda #' '
@marker:
        jsr vid_putc
        lda #15
        sta vid_color
        rts

align_payload:
        .incbin "../build/align.bin"
align_payload_end:
pl_ciatest:
        .incbin "../build/ciatest.bin"
pl_ciatest_end:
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

; A full DOS format establishes sector headers and a valid empty filesystem.
; Read each formatted sector into buffer 0, write it back, then verify it.
slow_format:
        jsr draw_screen
        PRINTLNC 1, "Slow Format"
        jsr sel_present
        jeq format_wait
        PRINTLNC 2, " All data on this disk will be erased."
        PRINTLN " Both sides may be erased."
        PRINTLNC 15, " DOS format, name DIAGNOSTIC, ID DI."
        PRINTLN " A/B verifies 35/70 tracks (B: 1571)."
        lda #35
        sta track_limit
format_choice:
        PRINT " Verify tracks 1-"
        lda track_limit
        jsr vid_dec8
        PRINTLN ". Y formats; other"
        PRINTLN " key exits"
format_confirm:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp slow_format
:
        cmp #'Y'
        beq format_begin
        cmp #'A'
        bne :+
        lda #35
        sta track_limit
        jmp format_choice
:       cmp #'B'
        bne format_cancel_before
        lda #70
        sta track_limit
        jmp format_choice
format_cancel_before:
        rts

format_begin:
        jsr sector_check_buffers
        bcc @buffers_free
        lda state
        cmp #5
        beq :+
        jmp format_comm
:
        lda #2
        sta vid_color
        jsr print_buffers_busy
        jsr vid_nl
        jmp format_wait
@buffers_free:
        PRINTLN " Formatting; do not remove disk."
        PRINTLN " Any key stops verification."
        lda #<format_command
        sta drv_src
        lda #>format_command
        sta drv_src+1
        lda #format_command_end-format_command
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        bcc :+
        jmp format_comm
:
        lda #120
        jsr drv_wait_status
        bcc :+
        jmp format_comm
:
        jsr cache_status
        lda drv_stat
        cmp #'0'
        beq :+
        jmp format_dos_error
:
        lda drv_stat+1
        cmp #'0'
        beq :+
        jmp format_dos_error
:
        lda #1
        sta track
        lda #0
        sta sector

format_track:
        PRINTC 15, " Track "
        lda track
        jsr vid_dec8
        jsr vid_nl
format_sector:
        lda #$80
        sta format_job
        jsr sector_do_job
        bcc :+
        jmp format_error
:
        lda #$90
        sta format_job
        jsr sector_do_job
        bcc :+
        jmp format_error
:
        lda #$A0
        sta format_job
        jsr sector_do_job
        bcc :+
        jmp format_error
:
        lda testkey
        beq :+
        ldx #0
        stx testkey
        jmp @key
:       jsr key_get
@key:   cmp #0
        bne format_cancel_after
        inc sector
        jsr sector_count
        cmp sector
        bne format_sector
        lda #0
        sta sector
        inc track
        lda track
        cmp track_limit
        bcc format_track
        beq format_track
        PRINTC 5, " Tracks 1-"
        lda track_limit
        jsr vid_dec8
        PRINTLN " verified."
        jmp format_wait
format_cancel_after:
        PRINTLNC 7, " Verification cancelled; disk formatted."
        jmp format_wait
format_error:
        lda state
        cmp #3
        bne :+
        jmp format_comm
:
        PRINTC 2, " T"
        lda track
        jsr vid_dec8
        PRINT " S"
        lda sector
        jsr vid_dec8
        PRINT " "
        lda format_job
        cmp #$80
        beq @read
        cmp #$90
        beq @write
        PRINT "verify"
        jmp @code
@read:  PRINT "read"
        jmp @code
@write: PRINT "write"
@code:  PRINT " job error $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        jmp format_wait
format_dos_error:
        PRINTC 2, " Format failed: "
        jsr print_stat
        jsr vid_nl
        jmp format_wait
format_comm:
        jsr comm_fail
format_wait:
        jsr select_return_wait
        bcc :+
        jmp slow_format
:
        rts

format_command: .byte "N:DIAGNOSTIC,DI"
format_command_end:

; DOS validate rebuilds allocation information and can remove unclosed files.
disk_validate:
        jsr draw_screen
        PRINTLNC 1, "Validate Disk"
        jsr sel_present
        bne @warning
        jmp validate_wait
@warning:
        PRINTLNC 2, " Validate changes the disk."
        PRINTLN " Unclosed files may be removed."
        PRINTLN " Close all drive files first."
        PRINTLNC 15, " Y validates; other key exits"
validate_confirm:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp disk_validate
:
        cmp #'Y'
        beq :+
        rts
:
        jsr sector_check_buffers
        bcc @send
        lda state
        cmp #5
        bne @comm
        lda #2
        sta vid_color
        jsr print_buffers_busy
        jsr vid_nl
        jmp validate_wait
@send:  lda #<validate_command
        sta drv_src
        lda #>validate_command
        sta drv_src+1
        lda #validate_command_end-validate_command
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        bcs @comm
        lda #120
        jsr drv_wait_status
        bcs @comm
        jsr cache_status
        PRINTC 1, " DOS status: "
        jsr print_stat
        jsr vid_nl
        jmp validate_wait
@comm:  jsr comm_fail
        jmp validate_wait
validate_wait:
        jsr select_return_wait
        bcc :+
        jmp disk_validate
:
        rts

validate_command: .byte "V0"
validate_command_end:

; Timed DOS read jobs on track 18. This is not a motor RPM measurement or
; IEC data throughput: sector contents remain in the drive buffer.
disk_performance:
        jsr draw_screen
        PRINTLNC 1, "Timed Disk Read"
        jsr sel_present
        bne @present
        jmp performance_wait
@present:
        PRINTLNC 15, " Track 18 sectors 0-18, DOS reads only"
        PRINTLN " (not RPM or IEC speed). Any key stops"
        jsr sector_init
        bcc @ready
        jsr sector_error
        jmp performance_wait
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
        PRINTC 2, " Read failed at sector "
        lda sector
        jsr vid_dec8
        PRINT ": job $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        jmp @summary
@communication:
        jsr comm_fail
        jmp @summary
@success:
        inc sector
        lda testkey
        beq :+
        ldx #0
        stx testkey
        jmp @key
:       jsr key_get
@key:   cmp #0
        bne @cancel
        lda sector
        cmp #19
        bne performance_loop
        jmp @summary
@cancel:
        PRINTLNC 7, " Read cancelled."
@summary:
        PRINTC 15, " Sectors read: "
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
performance_wait:
        jsr select_return_wait
        bcc :+
        jmp performance_selected
:
        rts
performance_selected:
        jsr draw_screen
        PRINTLNC 1, "Timed Disk Read"
        PRINTLNC 15, " T runs test; other key exits"
performance_select_loop:
        jsr key_wait
        jsr select_drive_key
        bcs performance_selected
        cmp #'T'
        bne @exit
        jmp disk_performance
@exit:  rts

; Read every sector without writing to disk; any key stops. One cell per track,
; like the alignment table: the track number, then OK or the bad-sector count.
.segment "OVERLAY"
disk_scan:
        lda #35
        sta track_limit
        jmp scan_setup
disk_scan_1571:
        lda #70
        sta track_limit
scan_setup:
        jsr scan_title
        jsr sel_present
        bne :+
        jmp scan_wait
:       jsr scan_grid
        jsr align_msgs
        PRINTC 15, " Any key stops"
        jsr align_dots          ; progress dots go on row 22, not under the message
        jsr sector_init
        bcs :+
        jmp scan_start
:
        jsr scan_title          ; start again on a clean page, then the reason
        jsr sector_error
        jmp scan_wait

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
        jsr align_msgs
        jsr comm_fail
        jmp scan_wait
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
@next:  lda testkey
        beq :+
        ldx #0
        stx testkey
        jmp @key
:       jsr key_get
@key:   cmp #0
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
        pla
        beq :+
        PRINTC 7, " Stopped."
        jmp @count
:       PRINTC 15, " Done."
@count: lda badlo
        ora badhi
        bne :+
        PRINTC 5, " No bad sectors."
        jmp @end
:       PRINTC 2, " Bad: "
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
@end:   jsr vid_nl
scan_wait:
        jsr select_return_wait
        bcs scan_selected
        rts
scan_selected:
        jsr scan_title
        PRINTLNC 15, " R scans; other key exits"
        jsr key_wait
        jsr select_drive_key
        bcs scan_selected
        cmp #'R'
        bne :+
        jmp scan_setup
:
        rts

scan_title:
        jsr draw_screen
        PRINTC 1, "Disk Error Scan - "
        lda track_limit
        cmp #70
        bne :+
        PRINT "1571 two-sided"
        jmp :++
:       PRINT "1541 single-sided"
:       jmp vid_nl

; Column headers and a placeholder cell for every track.
scan_grid:
        lda #15
        sta vid_color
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
        lda #11
        sta vid_color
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
        lda #7
        sta vid_color
        lda track
        jmp print_pad2

; Result for the track just read: OK in green, or its bad-sector count in red.
scan_cell:
        lda track
        jsr scan_place
        lda #15
        sta vid_color
        lda track
        jsr print_pad2
        lda #' '
        jsr vid_putc
        lda scan_tbad
        bne :+
        PRINTC 5, "OK"
        rts
:       pha
        lda #2
        sta vid_color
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
