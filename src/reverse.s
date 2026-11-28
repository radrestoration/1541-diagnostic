.macpack longbranch
.include "../inc/drive.inc"
.import draw_screen, sel_present, select_drive_key, comm_fail, print_buffers_busy
.import print_missing_drive, print_job_media_hint, sector_check_buffers
.import vid_pstr, vid_nl, vid_hex, key_wait
.import drv_write, drv_job, drv_run, drv_read, drv_buf
.importzp vid_color, sector_state, drv_src, drv_addr, drv_len, job_res
.importzp run_src, run_len, run_addr, run_wait, run_nres
.export reverse_knock, reverse_confirm, reverse_wait

.macro PRINT s
        jsr vid_pstr
        .asciiz s
.endmacro

.segment "DATA"
saved_parameters: .res 16

.segment "FILEOVERLAY"
reverse_knock:
        jsr draw_screen
        lda #1
        sta vid_color
        PRINT "REVERSE KNOCK"
        jsr vid_nl
        lda #7
        sta vid_color
        PRINT " Repeatedly moves toward inner stop."
        jsr vid_nl
        PRINT " This stresses the drive mechanism."
        jsr vid_nl
        PRINT " Readable disk required to seek T35."
        jsr vid_nl
        jsr sel_present
        bne :+
        jsr print_missing_drive
        jsr vid_nl
:
        lda #15
        sta vid_color
        PRINT " Y starts; N/STOP cancels."
        jsr vid_nl
reverse_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs reverse_knock
        cmp #'N'
        jeq reverse_exit
        cmp #$03
        jeq reverse_exit
        cmp #'Y'
        bne reverse_confirm
        jsr sel_present
        beq reverse_confirm
        jsr sector_check_buffers
        bcc @seek
        lda sector_state
        cmp #5
        jne @comm
        jsr print_buffers_busy
        jsr vid_nl
        jmp reverse_wait
@seek:
        lda #<seek_header
        sta drv_src
        lda #>seek_header
        sta drv_src+1
        lda #2
        sta drv_len
        lda #0
        sta drv_len+1
        sta drv_addr+1
        lda #$0e
        sta drv_addr
        jsr drv_write
        jcs @comm
        lda #$b0
        ldx #4
        jsr drv_job
        jcs @comm
        lda job_res
        cmp #1
        beq @run
        PRINT " Track 35 seek failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        lda job_res
        jsr print_job_media_hint
        jmp reverse_wait
@run:   lda #<DRV_PARAM
        sta drv_addr
        lda #>DRV_PARAM
        sta drv_addr+1
        lda #16
        jsr drv_read
        jcs @comm
        ldx #15
:       lda drv_buf,x
        sta saved_parameters,x
        dex
        bpl :-
        PRINT " Moving head; do not address drive."
        jsr vid_nl
        lda #<payload
        sta run_src
        lda #>payload
        sta run_src+1
        lda #<(payload_end-payload)
        sta run_len
        lda #>(payload_end-payload)
        sta run_len+1
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #4
        sta run_wait
        lda #0
        sta run_nres
        jsr drv_run
        bcs @unknown
        lda #<saved_parameters
        sta drv_src
        lda #>saved_parameters
        sta drv_src+1
        lda #<DRV_PARAM
        sta drv_addr
        lda #>DRV_PARAM
        sta drv_addr+1
        lda #16
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_write
        bcs @unknown
        lda #$c0
        ldx #4
        jsr drv_job
        bcs @unknown
        lda job_res
        cmp #1
        beq :+
        PRINT " Recalibration failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        jmp @head_unknown
:
        PRINT " Finished; head recalibrated."
        jsr vid_nl
        jmp reverse_wait
@unknown:
        jsr comm_fail
@head_unknown:
        PRINT " Head state unknown; power-cycle drive."
        jsr vid_nl
        jmp reverse_wait
@comm:  jsr comm_fail
reverse_wait:
        lda #15
        sta vid_color
        PRINT " Press any key."
        jsr vid_nl
        jsr key_wait
reverse_exit:
        rts

seek_header: .byte 35,0
payload: .incbin "../build/reverse.bin"
payload_end:
