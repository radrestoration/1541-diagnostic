; headmanual.s -- half-track stepping for the head exerciser (file overlay), and the
; parameter save and recalibration it shares with the reverse knock.
; F6/F7 step the head and leave it there. The first step parks it on track 18 through
; DOS; head_step_done puts the parameters back and has DOS recalibrate.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.import comm_fail, buffers_ready_res, head_unknown, head_unknown_comm
.import res_pos, res_fail_text, print_job_media_hint
.import vid_pstr, vid_bol, vid_nl, vid_dec8, vid_hex
.import drv_write, drv_job, drv_run, drv_read, drv_buf
.importzp drv_addr, job_res, vid_color
.import drv_run_set, drv_write_set, drv_seek
.export params_save, recalibrate, param_save
.export head_step, head_step_done, step_active, step_phase


.segment "DATA"
param_save: .res 16             ; payload parameter bytes, see params_save
step_phase: .res 1              ; half-track index from track 1 (34 = track 18)
step_action: .res 1             ; payload parameter: 0 out, 1 in
step_active: .res 1             ; nonzero while the head is off DOS's track 18

.segment "FILEOVERLAY"
; A = 0 half-step outward, 1 inward. Prints one result line.
head_step:
        sta step_action
        COLOR C_GREY
        lda step_action
        bne @in_name
        PRINT " Half-step outward"
        jmp @named
@in_name:
        PRINT " Half-step inward"
@named: lda step_active
        bne @ready
        jsr buffers_ready_res
        jcs @end
        ldx #<step_header
        ldy #>step_header
        jsr drv_seek
        jcs @comm
        lda job_res
        cmp #1
        beq @parked
        jsr res_fail_text
        PRINTC C_RED, " Track 18 seek failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        lda job_res
        jmp print_job_media_hint
@parked:
        jsr params_save
        jcs @comm
        lda #34
        sta step_phase
        sta step_active
@ready: lda step_action
        bne @inward
        lda step_phase
        beq @limit
        bne @step
@inward:
        lda step_phase
        cmp #68
        beq @limit
@step:  DRV_WRITE step_action, DRV_PARAM, 1
        jcs @lost
        DRV_RUN step_payload, step_payload_end, DRV_CODE, 1, 0
        jcs @lost
        lda step_action
        bne @inc
        dec step_phase
        jmp @show
@inc:   inc step_phase
@show:  jsr res_pos
        PRINTC C_WHITE, "T"
        lda step_phase
        lsr
        clc
        adc #1
        jsr vid_dec8
        lda step_phase
        lsr
        bcc @whole
        PRINT ".5"
@whole: jmp vid_nl
@limit: jsr res_pos
        PRINTLNC C_YELL, "Limit"
@end:   rts
@lost:  lda #0
        sta step_active
        jsr res_fail_text
        jmp head_unknown_comm
@comm:  jsr res_fail_text
        jmp comm_fail

; Undo half-stepping, if any: restore the parameters, and recalibrate unless the
; head is back on track 18.
head_step_done:
        lda step_active
        beq @end
        lda #0
        sta step_active
        DRV_WRITE param_save, DRV_PARAM, 16
        jcs head_unknown_comm
        lda step_phase
        cmp #34
        beq @end
        PRINTC C_GREY, " Recalibrating head"
        jmp recalibrate         ; dots while it runs, then the line ends
@end:   rts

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
        php
        jsr vid_bol             ; the wait may have left dots on the line
        plp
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

step_header: .byte 18,0
step_payload: .incbin "../build/manualstep.bin"
step_payload_end:
