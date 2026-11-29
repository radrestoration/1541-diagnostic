; headmanual.s -- manual half-track stepping page (overlay).
; The head is parked on track 18 through DOS, stepped by short payloads, and
; always recalibrated through DOS on exit.
.macpack longbranch
.include "../inc/drive.inc"
.import draw_screen, sel_present, select_drive_key, comm_fail, print_buffers_busy
.import print_missing_drive, sector_check_buffers, key_wait
.import vid_pstr, vid_nl, vid_dec8, vid_hex
.import drv_write, drv_job, drv_run, drv_read, drv_buf
.importzp vid_color, sector_state, drv_src, drv_addr, drv_len, job_res
.importzp run_src, run_len, run_addr, run_wait, run_nres
.export head_manual, manual_prompt, manual_loop, manual_wait, manual_phase

.macro PRINT s
        jsr vid_pstr
        .asciiz s
.endmacro

.segment "DATA"
manual_saved: .res 16
manual_phase: .res 1
manual_action: .res 1
manual_exit_pending: .res 1
manual_select: .res 1

.segment "FILEOVERLAY"
head_manual:
        jsr draw_screen
        lda #1
        sta vid_color
        PRINT "Manual Half-Track Exerciser"
        jsr vid_nl
        lda #15
        sta vid_color
        PRINT " Requires readable track 18."
        jsr vid_nl
        PRINT " S begins; Q/STOP exits."
        jsr vid_nl
        jsr sel_present
        bne manual_prompt
        jsr print_missing_drive
        jsr vid_nl
manual_prompt:
        jsr key_wait
        jsr select_drive_key
        jcs head_manual
        cmp #'Q'
        jeq manual_exit
        cmp #$03
        jeq manual_exit
        cmp #'S'
        bne manual_prompt
        jsr sel_present
        beq manual_prompt
        jsr sector_check_buffers
        bcc @seek
        lda sector_state
        cmp #5
        jne manual_comm
        jsr print_buffers_busy
        jsr vid_nl
        jmp manual_wait
@seek:
        lda #<manual_header
        sta drv_src
        lda #>manual_header
        sta drv_src+1
        lda #2
        sta drv_len
        lda #0
        sta drv_len+1
        sta drv_addr+1
        lda #$0e
        sta drv_addr
        jsr drv_write
        jcs manual_comm
        lda #$b0
        ldx #4
        jsr drv_job
        jcs manual_comm
        lda job_res
        cmp #1
        beq :+
        PRINT " Seek failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        jmp manual_wait
:
        lda #34
        sta manual_phase
        lda #0
        sta manual_exit_pending
        sta manual_select
        PRINT " F1 out  F3 in  Q/STOP recalibrates"
        jsr vid_nl
        PRINT " F5 motor on  F7 motor off"
        jsr vid_nl
        PRINT " DOS may stop motor while idle."
        jsr vid_nl
        PRINT " Drive change recalibrates first."
        jsr vid_nl
manual_loop:
        PRINT " Half-track index from T1: "
        lda manual_phase
        jsr vid_dec8
        jsr vid_nl
        jsr key_wait
        cmp #$85
        beq @out
        cmp #$86
        beq @in
        cmp #$87
        beq @motor_on
        cmp #$88
        beq @motor_off
        cmp #'Q'
        jeq manual_request_home
        cmp #$03
        jeq manual_request_home
        cmp #'8'
        beq @select
        cmp #'9'
        beq @select
        cmp #'0'
        beq @select
        cmp #'1'
        bne :+
@select:
        sta manual_select
        jmp manual_request_home
:
        jmp manual_loop
@out:   lda manual_phase
        beq manual_loop
        lda #0
beq manual_move
@in:    lda manual_phase
        cmp #68
        beq manual_loop
        lda #1
        bne manual_move
@motor_on:
        lda #2
        bne manual_move
@motor_off:
        lda #3
manual_move:
        sta manual_action
        lda #<DRV_PARAM
        sta drv_addr
        lda #>DRV_PARAM
        sta drv_addr+1
        lda #16
        jsr drv_read
        jcs manual_unknown
        ldx #15
:       lda drv_buf,x
        sta manual_saved,x
        dex
        bpl :-
        lda #<manual_action
        sta drv_src
        lda #>manual_action
        sta drv_src+1
        lda #1
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_write
        jcs manual_unknown
        lda #<manual_payload
        sta run_src
        lda #>manual_payload
        sta run_src+1
        lda #<(manual_payload_end-manual_payload)
        sta run_len
        lda #>(manual_payload_end-manual_payload)
        sta run_len+1
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #1
        sta run_wait
        lda #0
        sta run_nres
        jsr drv_run
        jcs manual_unknown
        ; Preserve the original parameter byte before installing the action.
        lda #<manual_saved
        sta drv_src
        lda #>manual_saved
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
        jcs manual_unknown
        lda manual_exit_pending
        jne manual_home
        lda manual_action
        cmp #2
        jcs manual_loop
        cmp #0
        bne :+
        dec manual_phase
        jmp manual_loop
:       inc manual_phase
        jmp manual_loop
manual_request_home:
        lda #1
        sta manual_exit_pending
        lda #2
        jmp manual_move
manual_home:
        lda #$c0
        ldx #4
        jsr drv_job
        bcs manual_unknown
        lda job_res
        cmp #1
        beq :+
        PRINT " Recalibration failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        jmp manual_head_unknown
:
        PRINT " Head recalibrated."
        jsr vid_nl
        lda manual_select
        beq :+
        jsr select_drive_key
:
        rts
manual_unknown:
        jsr comm_fail
manual_head_unknown:
        PRINT " Head state unknown; power-cycle drive."
        jsr vid_nl
        jmp manual_wait
manual_comm:
        jsr comm_fail
manual_wait:
        PRINT " Press any key."
        jsr vid_nl
        jsr key_wait
manual_exit:
        rts
manual_header: .byte 18,0
manual_payload: .incbin "../build/manualstep.bin"
manual_payload_end:
