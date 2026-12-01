; reverse.s -- reverse knock (overlay). Seeks track 35 through DOS, steps inward
; against the stop with a payload, then has DOS recalibrate the head.
.macpack longbranch
.include "../inc/drive.inc"
.include "../inc/print.inc"
.import comm_fail, buffers_ready, head_unknown_comm
.import params_save, recalibrate, param_save
.import print_job_media_hint
.import vid_pstr, vid_nl, vid_hex
.import drv_write, drv_run
.importzp job_res
.import drv_run_set, drv_write_set, drv_seek
.export reverse_knock, reverse_done


.segment "FILEOVERLAY"
reverse_knock:
        PRINTLNC C_GREY, " Reverse knock: seeking track 35."
        jsr buffers_ready
        jcs reverse_done
        ldx #<seek_header
        ldy #>seek_header
        jsr drv_seek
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
        jmp reverse_done
@run:   jsr params_save
        jcs @comm
        PRINTLN " Moving head; do not address drive."
        DRV_RUN payload, payload_end, DRV_CODE, 4, 0
        jcs head_unknown_comm
        DRV_WRITE param_save, DRV_PARAM, 16
        jcs head_unknown_comm
        jsr recalibrate
        bcs reverse_done
        PRINTLN " Finished; head recalibrated."
        rts
@comm:  jsr comm_fail
reverse_done:
        rts

seek_header: .byte 35,0
payload: .incbin "../build/reverse.bin"
payload_end:
