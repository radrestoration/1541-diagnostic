; drv.s -- talking to the drive's DOS over the IEC bus (command channel 15):
; memory write/execute/read (M-W, M-E, M-R) and the error channel.
.include "../inc/hw.inc"

.import iec_delay_ms, ui_tick, key_any
.import iec_listen, iec_second, iec_out, iec_out_eoi, iec_unlisten
.import iec_talk, iec_tksa, iec_in, iec_untalk, iec_abort
.importzp iec_eoi, iec_err

.export drv_open15, drv_probe, drv_write, drv_exec, drv_read, drv_status, drv_init_disk
.export drv_command, drv_wait_status, drv_close_all
.export drv_run, drv_run_exec, drv_poke, drv_job
.export drv_run_set, drv_write_set, drv_seek
.exportzp drv_dev, drv_src, drv_addr, drv_len
.exportzp run_src, run_len, run_addr, run_wait, run_nres, job_res, run_key
.export drv_buf, drv_stat

.segment "ZEROPAGE"
drv_dev:  .res 1        ; device number (8..11)
drv_src:  .res 2        ; C64 source pointer for drv_write
drv_addr: .res 2        ; drive address
drv_len:  .res 2        ; byte count
chunk:    .res 1
pos:      .res 2
wcnt:     .res 1
widx:     .res 1
run_src:  .res 2        ; drv_run: payload in C64 memory
run_len:  .res 2        ;          its length
run_addr: .res 2        ;          drive address to load and execute at
run_wait: .res 1        ;          wait before collecting results, x 250 ms
run_nres: .res 1        ;          number of result bytes to read back
job_res:  .res 1        ; drv_job result code
run_key:  .res 1        ; set nonzero if a key was seen while a payload ran
wait3:    .res 1
retry:    .res 1
wait2:    .res 1
jobn:     .res 1

.segment "BSS"
drv_buf:  .res 128      ; drv_read destination
drv_stat: .res 48       ; drv_status text, zero terminated
pokebuf:  .res 1

.segment "CODE"
.include "../inc/drive.inc"

; Is a device present? A = device. C=0 present. Leaves the bus idle.
drv_probe:
        jsr iec_listen          ; every device acks this frame; only the
        bcs @no                 ; addressed one keeps DATA low afterwards,
        lda #$6F                ; so the secondary address tells us whether
        jsr iec_second          ; anybody is really there
        bcs @no
        jsr iec_unlisten
        clc
        rts
@no:    jsr iec_abort
        sec
        rts

; OPEN the command channel (secondary address $FF), as OPEN 15,dev,15 does.
; The drive ignores writes to channel 15 until this has been sent.
drv_open15:
        lda drv_dev
        jsr iec_listen
        bcs @e
        lda #$FF
        jsr iec_second
        bcs @e
        jmp iec_unlisten
@e:     jsr iec_abort
        sec
        rts

; CLOSE the command channel (secondary address $EF), as CLOSE 15 does: DOS then
; closes every channel of the drive and frees their buffers. The drive does the
; closing while it still holds the bus (a file being written gets its last block,
; directory entry and BAM written first), so the UNLISTEN may be refused for a
; while: try it for up to ~10 s. Reopen the command channel afterwards.
drv_close_all:
        lda drv_dev
        jsr iec_listen
        bcs @e
        lda #$EF
        jsr iec_second
        bcs @e
        lda #40
        sta retry
@unl:   jsr iec_unlisten
        bcc @ok
        lda iec_err
        cmp #2                  ; E_RDY: still busy closing
        bne @e
        jsr iec_abort
        dec retry
        beq @e
        ldx #250
        jsr iec_delay_ms
        jsr ui_tick
        jmp @unl
@ok:    rts
@e:     jsr iec_abort
        sec
        rts

; Send a nonempty command: X/Y = address, A = length (1-255).
drv_command:
        stx drv_src
        sty drv_src+1
        sta drv_len
        jsr open15
        bcs @err
        ldy #0
@byte: lda (drv_src),y
        iny
        cpy drv_len
        beq @last
        jsr iec_out
        bcs @err
        jmp @byte
@last: jsr iec_out_eoi
        bcs @err
        jsr iec_unlisten
        bcs @err
        clc
        rts
@err:  jsr iec_abort
        sec
        rts

; address the command channel for writing
open15:
        lda drv_dev
        jsr iec_listen
        bcs @e
        lda #$6F
        jmp iec_second
@e:     rts

; send the 3 bytes "M-x" + address
mcmd:   sta chunk               ; A = 'W','E' or 'R'
        lda #'M'
        jsr iec_out
        bcs @e
        lda #'-'
        jsr iec_out
        bcs @e
        lda chunk
        jsr iec_out
        bcs @e
        lda drv_addr
        jsr iec_out
        bcs @e
        lda drv_addr+1
        ldx chunk
        cpx #'E'
        beq @last
        jmp iec_out
@last:  jmp iec_out_eoi         ; M-E: the address is the last byte
@e:     rts

; Write drv_len bytes from (drv_src) to drive memory at drv_addr.
; Sent as M-W commands of at most 32 data bytes each.
drv_write:
@next:  lda drv_len
        ora drv_len+1
        beq @done
        lda drv_len+1
        bne @32
        lda drv_len
        cmp #32
        bcc @n
@32:    lda #32
@n:     sta wcnt
        jsr open15
        bcs @err
        lda #'W'
        jsr mcmd
        bcs @err
        lda wcnt
        jsr iec_out
        bcs @err
        lda #0
        sta widx
@b:     ldy widx
        lda (drv_src),y
        ldx widx
        inx
        cpx wcnt
        beq @lastb
        jsr iec_out
        jmp @sent
@lastb: jsr iec_out_eoi         ; last byte of the M-W: EOI
@sent:  bcs @err
        inc widx
        lda widx
        cmp wcnt
        bne @b
        jsr iec_unlisten
        bcs @err
        lda drv_src             ; advance source, address, length
        clc
        adc wcnt
        sta drv_src
        bcc :+
        inc drv_src+1
:       lda drv_addr
        clc
        adc wcnt
        sta drv_addr
        bcc :+
        inc drv_addr+1
:       lda drv_len
        sec
        sbc wcnt
        sta drv_len
        bcs @next
        dec drv_len+1
        jmp @next
@done:  clc
        rts
@err:   jsr iec_abort
        sec
        rts

; Execute drive code at drv_addr (must end in RTS).
drv_exec:
        jsr open15
        bcs @e
        lda #'E'
        jsr mcmd
        bcs @e
        jsr iec_unlisten
        bcs @e
        rts
@e:     jsr iec_abort
        sec
        rts

; Read A bytes (1..128) from drive memory at drv_addr into drv_buf.
drv_read:
        sta pos
        jsr open15
        bcs @e
        lda #'R'
        jsr mcmd
        bcs @e
        lda pos
        jsr iec_out_eoi
        bcs @e
        jsr iec_unlisten
        bcs @e
        lda drv_dev
        jsr iec_talk
        bcs @e
        lda #$6F
        jsr iec_tksa
        bcs @e
        ldy #0
@r:     jsr iec_in
        bcs @e
        sta drv_buf,y
        iny
        cpy pos
        bne @r
        jsr iec_untalk
        bcs @e
        rts
@e:     jsr iec_abort
        sec
        rts

; Read the error channel into drv_stat (zero terminated, CR dropped).
drv_status:
        lda drv_dev
        jsr iec_talk
        bcs @e
        lda #$6F
        jsr iec_tksa
        bcs @e
        ldy #0
@r:     jsr iec_in
        bcs @e
        cmp #$0D
        beq @end
        sta drv_stat,y
        iny
        cpy #46
        bcs @end
        bit iec_eoi
        bpl @r
@end:   lda #0
        sta drv_stat,y
        jsr iec_untalk
        bcs @e
        lda drv_stat            ; a DOS status starts with a digit; a drive still busy
        cmp #'0'                ; with a command can answer a lone $FF instead
        bcc @e
        cmp #'9'+1
        bcs @e
        rts
@e:     jsr iec_abort
        sec
        rts

; Initialize the inserted disk via DOS I; the caller checks drv_stat afterwards.
drv_init_disk:
        jsr open15
        bcs @e
        lda #'I'
        jsr iec_out_eoi
        bcs @e
        jsr iec_unlisten
        bcs @e
        lda #60                 ; ~15 s: a disk it cannot read keeps the drive busy
        jmp drv_wait_status     ; retrying (and deaf to the bus) for several seconds
@e:     jsr iec_abort
        sec
        rts

; Retry status while a long-running DOS command occupies the drive.
; A = maximum number of attempts.
drv_wait_status:
        sta retry
@wait:  ldx #250
        jsr iec_delay_ms
        jsr ui_tick
        jsr drv_status
        bcc @ok
        dec retry
        bne @wait
@e:     jsr iec_abort
        sec
        rts
@ok:    clc
        rts

; Write the single byte A to drive memory at drv_addr.
drv_poke:
        sta pokebuf
        lda #<pokebuf
        sta drv_src
        lda #>pokebuf
        sta drv_src+1
        lda #1
        sta drv_len
        lda #0
        sta drv_len+1
        jmp drv_write

; Inline argument blocks for the DRV_RUN, RUN_SET and DRV_WRITE macros
; (inc/drive.inc): the bytes after the caller's JSR are copied to run_src..
; run_nres (8 bytes) or drv_src..drv_len (6 bytes), and the caller continues
; after them.
drv_write_set:
        ldx #drv_src
        ldy #6
        bne inline_copy
drv_run_set:
        ldx #run_src
        ldy #8
inline_copy:
        sty wcnt
        pla
        sta pos
        pla
        sta pos+1
        ldy #0
@c:     iny
        lda (pos),y
        sta 0,x
        inx
        cpy wcnt
        bne @c
        tya                     ; return past the block
        clc
        adc pos
        tax
        lda pos+1
        adc #0
        pha
        txa
        pha
        rts

; Seek with DOS job $B0 on buffer 4, whose track and sector live at $0E/$0F.
; X/Y = address of the track and sector bytes. C=0 when the job finished, with
; its result in job_res.
drv_seek:
        stx drv_src
        sty drv_src+1
        lda #$0E
        sta drv_addr
        lda #0
        sta drv_addr+1
        sta drv_len+1
        lda #2
        sta drv_len
        jsr drv_write
        bcs @e
        lda #$B0
        ldx #4
        jmp drv_job
@e:     rts

; Upload a payload, run it, wait, and fetch DRV_DONE + results.
; The payload turns interrupts off, so the drive cannot answer the bus while it
; runs: contacting it early just times out, and we retry. On success C=0 and
; drv_buf[0] = $A5, drv_buf[1..run_nres] = the payload's results.
drv_run:
        lda run_src
        sta drv_src
        lda run_src+1
        sta drv_src+1
        lda run_len
        sta drv_len
        lda run_len+1
        sta drv_len+1
        lda run_addr
        sta drv_addr
        lda run_addr+1
        sta drv_addr+1
        jsr drv_write
        bcs drv_run_fail
; Run code already in drive RAM: same as drv_run without the upload.
drv_run_exec:
        lda run_addr
        sta drv_addr
        lda run_addr+1
        sta drv_addr+1
        jsr drv_exec
        bcs drv_run_fail
        lda run_wait
        sta wait2
        beq @rd
@w:     lda #25                 ; 250 ms in 10 ms steps, sampling the keyboard
        sta wait3
@w10:   ldx #10
        jsr iec_delay_ms
        jsr key_any
        beq :+
        sta run_key
:       dec wait3
        bne @w10
        jsr ui_tick
        dec wait2
        bne @w
@rd:    lda #8                  ; each failed attempt costs ~1 s
        sta retry
@try:   lda #<DRV_DONE
        sta drv_addr
        lda #>DRV_DONE
        sta drv_addr+1
        lda run_nres
        clc
        adc #1
        jsr drv_read
        bcc drv_run_got
        jsr key_any
        beq :+
        sta run_key
:       jsr ui_tick
        dec retry
        bne @try
drv_run_fail:
        sec
        rts
drv_run_got:   lda drv_buf
        cmp #$A5
        bne drv_run_fail
        ; The parameter and result block ($0770-$07FF), and the speed test's
        ; events, lie in DOS's BAM buffer ($0700), so the BAM DOS holds in memory
        ; is no longer the disk's: a later DOS command that writes the BAM (a
        ; scratch, say) would write that back. Flag a disk change ($1C, as the
        ; write-protect sensor does when a disk is swapped) so DOS reads the BAM
        ; again before it next uses it. drv_buf is left alone.
        lda #$1C
        sta drv_addr
        lda #0
        sta drv_addr+1
        lda #1
        jsr drv_poke            ; a drive that stops answering now shows up next time
        clc
        rts

; Run a DOS job: A = job code, X = job number (0-5; buffer X is used).
; Returns C=0 and job_res = the DOS result code (1 = OK) when it finishes.
drv_job:
        stx jobn                ; (not `pos`: drv_read overwrites that)
        pha
        lda jobn
        sta drv_addr
        lda #0
        sta drv_addr+1
        pla
        jsr drv_poke
        bcs @e
        lda #60                 ; poll up to ~30 s (motor spin-up + stepping)
        sta retry
@p:     ldx #250
        jsr iec_delay_ms
        jsr ui_tick
        lda jobn
        sta drv_addr
        lda #0
        sta drv_addr+1
        lda #1
        jsr drv_read
        bcs @e
        lda drv_buf
        bmi @more               ; bit7 still set: not finished
        sta job_res
        clc
        rts
@more:  dec retry
        bne @p
@e:     sec
        rts
