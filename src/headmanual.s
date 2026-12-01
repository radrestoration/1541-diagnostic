; headmanual.s -- manual half-track stepping page (overlay).
; The head is parked on track 18 through DOS, stepped by short payloads, and
; always recalibrated through DOS on exit.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.import sel_present, select_drive_key, comm_fail, buffers_ready, head_unknown, head_unknown_comm
.import select_return_wait, key_wait
.import vid_pstr, vid_nl, vid_dec8, vid_hex
.import drv_write, drv_job, drv_run, drv_read, drv_buf
.importzp drv_addr, job_res
.import drv_run_set, drv_write_set, drv_seek
.import page_title
.export params_save, recalibrate, param_save
.export head_manual, manual_prompt, manual_loop, manual_phase


.segment "DATA"
param_save: .res 16             ; payload parameter bytes, see params_save
manual_phase: .res 1
manual_action: .res 1
manual_exit_pending: .res 1
manual_select: .res 1

.segment "FILEOVERLAY"
head_manual:
        PAGE "Manual Half-Track Exerciser"
        PRINTLNC C_GREY, " Requires readable track 18."
        PRINTLN {" S begins; ", X_EXITS}
manual_prompt:
        jsr key_wait
        jsr select_drive_key
        jcs head_manual
        cmp #'S'
        jne manual_exit
        jsr sel_present
        beq manual_prompt
        jsr buffers_ready
        jcs manual_wait
        ldx #<manual_header
        ldy #>manual_header
        jsr drv_seek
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
        PRINTLN " F1 out  F3 in  F5 motor on  F7 off"
        PRINTLN " Other key recalibrates and exits"
        PRINTLN " DOS may stop an idle motor itself."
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
        jmp manual_request_home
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
        jsr params_save
        jcs manual_unknown
        DRV_WRITE manual_action, DRV_PARAM, 1
        jcs manual_unknown
        DRV_RUN manual_payload, manual_payload_end, DRV_CODE, 1, 0
        jcs manual_unknown
        DRV_WRITE param_save, DRV_PARAM, 16     ; put back what the action overwrote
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
        jsr recalibrate
        bcs manual_wait
        PRINTLN " Head recalibrated."
        lda manual_select
        beq :+
        jsr select_drive_key
:       rts
manual_unknown:
        jsr head_unknown_comm
        jmp manual_wait
manual_comm:
        jsr comm_fail
manual_wait:
        jsr select_return_wait
        jcs head_manual
manual_exit:
        rts
; Keep the 16 payload parameter bytes at DRV_PARAM in param_save, because a
; payload run overwrites them. C=1 if the drive did not answer.
params_save:
        SETPTR drv_addr, DRV_PARAM
        lda #16
        jsr drv_read
        bcs @e
        ldx #15
:       lda drv_buf,x
        sta param_save,x
        dex
        bpl :-
@e:     rts

; Have DOS bump the head back to a known track (job $C0, buffer 4).
; C=0 done; C=1 after printing why the head position is unknown.
recalibrate:
        lda #$C0
        ldx #4
        jsr drv_job
        jcs head_unknown_comm
        lda job_res
        cmp #1
        beq @ok
        PRINTC C_RED, " Recalibration failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        jmp head_unknown
@ok:    clc
        rts

manual_header: .byte 18,0
manual_payload: .incbin "../build/manualstep.bin"
manual_payload_end:
