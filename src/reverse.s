; reverse.s -- reverse knock (overlay). Seeks track 35 through DOS, steps inward
; against the stop with a payload, then has DOS recalibrate the head.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.import end_done, end_failed
.import comm_fail, buffers_ready_res, head_unknown_comm
.import params_save, recalibrate, param_save
.import print_job_media_hint
.import vid_pstr, vid_nl, vid_hex
.import drv_write, drv_run
.importzp job_res
.import drv_run_set, drv_write_set, drv_seek
.export reverse_knock, reverse_done


.segment "FILEOVERLAY"
reverse_knock:
        PRINTC C_GREY, " Reverse knock: moving head"
        jsr buffers_ready_res   ; "Fail" and why, if the drive is busy or silent
        jcs rv_failed
        ldx #<seek_header       ; the waits below add dots to this line
        ldy #>seek_header
        jsr drv_seek
        bcs @comm
        lda job_res
        cmp #1
        beq @run
        jsr vid_nl
        PRINTC C_RED, " Track 35 seek failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        lda job_res
        jsr print_job_media_hint
        jmp rv_failed
@run:   jsr params_save
        bcs @comm
        DRV_RUN payload, payload_end, DRV_CODE, 4, 0
        bcs @lost
        DRV_WRITE param_save, DRV_PARAM, 16
        bcs @lost
        jsr recalibrate         ; ends the line
        bcs rv_failed
        jsr end_done
        rts
@lost:  jsr vid_nl
        jsr head_unknown_comm
        jmp rv_failed
@comm:  jsr vid_nl
        jsr comm_fail
rv_failed:
        jsr end_failed
reverse_done:
        rts

seek_header: .byte 35,0
payload: .incbin "../build/reverse.bin"
payload_end:
