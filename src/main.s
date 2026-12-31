; main.s -- cartridge entry and the resident part of the program.
;
; Contains: boot, drive probing, the menu, the fixed screen layout (draw_screen /
; draw_footer), the two baseline tests, the head exerciser, the 1570/1571 CIA
; screens, the DOS command console, ROM identification, the overlay loaders and
; the embedded drive payloads.
;
; Memory model: this file and everything resident live in bank 0 of the
; EasyFlash cartridge ($8000-$BFFF). Larger screens are linked as overlays that
; are copied into RAM at $1000 on entry (see easy_load_* and cart.cfg), because
; the C64 RAM test overwrites that RAM and so each entry reloads its overlay.
; The C64 KERNAL is never called.
.include "../inc/hw.inc"
.macpack longbranch
.include "../inc/drive.inc"

.include "../inc/print.inc"
.import vid_init, vid_cls, vid_putc, vid_pstr, vid_hex, vid_nl, vid_bol, vid_goto, vid_dec8, vid_clrline, vid_dot, vid_undot, vid_spin, vid_charset, vid_charset_rom
.importzp vid_row, vid_col, vid_color, vid_top, vid_rev
.import iec_init, iec_lines, iec_delay_ms
.importzp iec_err, timer_bad
.import drv_probe, drv_open15, drv_write, drv_exec, drv_read, drv_status, drv_command, drv_wait_status
.import drv_run, drv_poke, drv_job
.importzp drv_dev, drv_addr
.importzp job_res
.import drv_buf, drv_stat
.import key_wait, f3_key
.importzp testkey
.import c64_ramtest
.importzp ram_adr, ram_got, ram_exp
.import fetch_track, sector_init, sector_data, sector_error
.importzp track, sector
.import sector_viewer, disk_scan, disk_directory, slow_format, disk_validate, disk_performance, sector_check_buffers
.import disk_format, disk_bam, fast_format, alignment_check, file_performance, reverse_knock, head_step, head_step_done, step_active
.import speed_test
.ifndef ROM16
.import disk_scan_1571, pl_ciatest, pl_ciatest_end
.endif
.importzp sector_state
.import drv_run_set, drv_write_set, drv_seek

.segment "HEADER"
        .word start             ; cold start
        .word start             ; warm start
        .byte $C3,$C2,$CD,$38,$30   ; "CBM80"

.segment "ZEROPAGE"
tp:       .res 2
cptr:     .res 2
idx:      .res 1
mcnt:     .res 1
badmask:  .res 1
best_idx: .res 1
best_cnt: .res 1
best_mask: .res 1
tries:    .res 1
half:     .res 1                ; byte offset in a CRC row: 0 = lower 16K, 16 = upper 16K
found:    .res 1                ; bit n set = device 8+n answered
nfail:    .res 1
prevfound: .res 1
stable:   .res 1
hi:       .res 1
overlay_src: .res 2
overlay_dst: .res 2
ovl_bank: .res 1
ovl_pages: .res 1

; Test hook is owned by keys.s: the headless VICE harness stores a key code there
; to press menu/function keys (our keyboard scan bypasses the KERNAL).
.export end_passed, end_done, end_failed, end_stopped
.export bl_wait, menu_wait, ui_tick, head_loop, draw_screen, page_title, sel_present, command_loop, command_confirm
.ifndef ROM16
.export mode1571_loop, cia_wait, cia_active_prompt, cia_active_confirm, cia_active_wait
.endif
.export baseline_half, head_mech, select_drive_key, probe_all
.export mech_result, baseline_skipped, run_baseline_disk, head_seek
.export head_unknown, head_unknown_comm, print_digit_hint, res_pos, res_fail_text, print_quit_prompt, buffers_ready_res
.export cache_status, comm_fail, print_stat, buffers_ready, dos_result, tod_reset, select_return_wait, print_buffers_busy
.export print_job_media_hint, print_tod
.export drive_ramtest, drive_viatest, res_ok, nmi, run_baseline, sensors, bl_summary, rom_test
.export easy_ram_ok, easy_load_overlay
.export easy_load_fileoverlay, easy_load_speedoverlay
.exportzp found, nfail
.segment "BSS"
bl_disk: .res 1
log_first: .res 1
log_row: .res 1
stcache:  .res 160              ; last status line of each drive (40 bytes each)
par:      .res 2
head_par: .res 2                ; DOS job 4 track and sector
crc_res:  .res 16
command_buf: .res 32
command_len: .res 1
cia_model: .res 1
scan_unit: .res 1                ; non-zero while a probe is running
footer_pad: .res 1
scanbits: .res 1                ; drives found so far in the current pass
mech_action: .res 1
mech_result: .res 1             ; 0 complete, 1 IEC, 2 unreadable, 3 busy, 4 job error
baseline_skipped: .res 1
baseline_nodir: .res 1          ; nonzero: track 18 read, but no 1541 directory
baseline_fmt: .res 1            ; the format byte it had instead
easy_ram_ok: .res 1

.segment "CODE"

; ---------------------------------------------------------------------------
start:
        sei
        cld
        ldx #$FF
        txs
.ifdef ROM16
        lda #$35                ; the program is in RAM now: ROMs out
        sta $01
        lda #<nmi               ; RESTORE goes through the RAM vector
        sta $FFFA
        lda #>nmi
        sta $FFFB
.endif
        lda #$7F                ; no CIA interrupts, ever
        sta $DC0D
        sta $DD0D
        lda $DC0D
        lda $DD0D
        lda $DC0E
        and #$80                ; stop the KERNAL's jiffy timer, keep its 50/60 Hz bit
        sta $DC0E
        lda #0
        sta $DC0F
        lda #<nmi
        sta $0318
        lda #>nmi
        sta $0319
        jsr vid_init
        jsr iec_init
        lda #0
        sta found
        sta testkey
        ldx #159
:       sta stcache,x
        dex
        cpx #$FF
        bne :-
        lda #8
        sta drv_dev
        ; wait for the bus to come up, then probe all four drives
        lda #1
        sta scan_unit
        jsr draw_menu           ; the menu is up while the drives are probed
        COLOR C_GREY
        ldx #1                  ; check that CIA1 timer B counts at all
        jsr iec_delay_ms
        lda timer_bad
        beq :+
        PRINTLNC C_RED, " CIA1 timer B does not count"
        PRINTLN " Drive timing unreliable"
        COLOR C_GREY
:
        lda #24                 ; ~6 s: a drive powered up with the C64
        sta tries               ; needs a moment to start its DOS
        jsr probe_all
        jsr select_first        ; start on the first drive that answered
        jsr draw_footer
        jmp menu_wait
draw_menu:
        jsr draw_screen
        jsr vid_nl              ; a gap under the banner
        PRINTLNC C_WHITE, {" ", $90+C_WHITE, "B", $80+C_WHITE, "aseline (no disk needed)"}
        PRINTLN {" Baseline (disk ", $90+C_WHITE, "r", $80+C_WHITE, "equired)"}
        PRINTLN {" ", $90+C_WHITE, "D", $80+C_WHITE, "irectory"}
        PRINTLN {" ", $90+C_WHITE, "S", $80+C_WHITE, "peed test"}
        PRINTLN {" ", $90+C_WHITE, "A", $80+C_WHITE, "lignment check"}
        PRINTLN {" ", $90+C_WHITE, "W", $80+C_WHITE, "rite stress test (destructive)"}
        jsr vid_nl
        PRINTLN {" ", $90+C_WHITE, "H", $80+C_WHITE, "ead exerciser"}
        PRINTLN {" Sector ", $90+C_WHITE, "v", $80+C_WHITE, "iewer"}
        PRINTLN {" Disk ", $90+C_WHITE, "e", $80+C_WHITE, "rror scan"}
        PRINTLN {" ", $90+C_WHITE, "T", $80+C_WHITE, "imed disk read"}
        PRINTLN {" Disk BA", $90+C_WHITE, "M", $80+C_WHITE, ""}
        PRINTLN {" ", $90+C_WHITE, "F", $80+C_WHITE, "ormat"}
        PRINTLN {" Va", $90+C_WHITE, "l", $80+C_WHITE, "idate disk (destructive)"}
        PRINTLN {" Send DOS ", $90+C_WHITE, "c", $80+C_WHITE, "ommand"}
.ifndef ROM16                    ; the 16 KB ROM has no 1570/1571 pages
        jsr vid_nl
        PRINTLN {" ", $90+C_WHITE, "6", $80+C_WHITE, "526 CIA timers (1570/1571)"}
        PRINTLN {" 15", $90+C_WHITE, "7", $80+C_WHITE, "1 mode and side"}
        PRINTLN {" ", $90+C_WHITE, "G", $80+C_WHITE, "  Scan 1571 two-sided disk"}
.endif
        rts
menu:
        jsr draw_menu
menu_wait:
@key:   jsr key_wait
        cmp #'B'
        bne :+
        jsr run_baseline
        jmp menu
:       cmp #'R'
        bne :+
        jsr easy_load_overlay
        jsr run_baseline_disk
        jmp menu
:       cmp #'H'
        bne :+
        jsr run_head_exerciser
        jmp menu
:       cmp #'S'
        bne :+
        jsr easy_load_speedoverlay
        jsr speed_test
        jmp menu
:       cmp #'V'
        bne :+
        jsr sector_viewer
        jmp menu
:       cmp #'E'
        bne :+
        jsr easy_load_overlay
        jsr disk_scan
        jmp menu
.ifndef ROM16                    ; no 1571 pages in the 16 KB ROM
:       cmp #'G'
        bne :+
        jsr easy_load_overlay
        jsr disk_scan_1571
        jmp menu
.endif
:       cmp #'T'
        bne :+
        jsr disk_performance
        jmp menu
:       cmp #'D'
        bne :+
        jsr disk_directory
        jmp menu
:       cmp #'A'
        bne :+
        jsr easy_load_overlay
        jsr alignment_check
        jmp menu
:       cmp #'W'
        bne :+
        jsr easy_load_fileoverlay
        jsr file_performance
        jmp menu
:       cmp #'M'
        bne :+
        jsr easy_load_overlay
        jsr disk_bam
        jmp menu
:       cmp #'K'
        bne :+
        jsr easy_load_overlay
        jsr fast_format
        jmp menu
:       cmp #'L'
        bne :+
        jsr disk_validate
        jmp menu
:       cmp #'C'
        bne :+
        jsr command_console
        jmp menu
:       cmp #'F'
        bne :+
        jsr easy_load_overlay
        jsr disk_format
        jmp menu
:       cmp #'Z'
        bne :+
        jsr easy_load_overlay
        jsr slow_format
        jmp menu
.ifndef ROM16                    ; no 1571 pages in the 16 KB ROM
:       cmp #'7'
        bne :+
        jsr easy_load_overlay
        jsr mode1571
        jmp menu
:       cmp #'6'
        bne :+
        jsr cia_diagnostic
        jmp menu
.endif
:       jsr select_drive_key
        jcs menu
        jmp @key

selkeys: .byte '8','9','0','1'
dnum:    .byte 8,9,10,11

; Keys 8, 9, 0, 1 select units 8, 9, 10, 11; P probes them again, keeping the
; selected one if it still answers. C=1 for any of these; other keys stay in A.
select_drive_key:
        cmp #'P'
        bne @drive
        lda #12
        sta tries
        jsr probe_all
        jsr select_first
        sec
        rts
@drive:
        ldx #3
@find:  cmp selkeys,x
        beq @selected
        dex
        bpl @find
        clc
        rts
@selected:
        lda dnum,x
        sta drv_dev
        sec
        rts

nmi:    rti

.ifndef ROM16                    ; no 1571 pages in the 16 KB ROM
.segment "OVERLAY"
; Explicit operator choice: do not infer a 1571 from an unknown ROM.
mode1571:
        PAGE "1571 Mode and Head Side"
        jsr sel_present
        bne @present
        jsr select_return_wait
        jcs mode1571
        rts
@present:
        PRINTLNC C_RED, " 1571 ONLY. Close all drive files"
        PRINTLNC C_GREY, " A  1571 mode (two-sided)"
        PRINTLN " B  1541-compatible mode"
        PRINTLN " C  Select side 0 (1541 mode)"
        PRINTLN " D  Select side 1 (1541 mode)"
        jsr print_quit_prompt
mode1571_loop:
        jsr key_wait
        jsr select_drive_key
        jcs mode1571
        cmp #'Q'
        beq @exit
        cmp #'A'
        bcc mode1571_loop
        cmp #'E'
        bcs mode1571_loop
        pha
        lda #7
        jsr log_room
        pla
        sec
        sbc #'A'
        asl
        tax
        lda mode_commands,x
        sta par
        lda mode_commands+1,x
        sta par+1
        jsr buffers_ready
        bcc :+
        jsr end_failed
        jmp mode1571_loop
:
        ldx par
        ldy par+1
        lda #5
        jsr drv_command
        bcs @comm
        lda #8
        jsr dos_result
        jcc mode1571_loop
@comm:  jsr comm_fail
        jsr end_failed
        jmp mode1571_loop
@exit:  rts
mode_commands:
        .word mode_1571, mode_1541, mode_side0, mode_side1
mode_1571: .byte "U0>M1"
mode_1541: .byte "U0>M0"
mode_side0: .byte "U0>H0"
mode_side1: .byte "U0>H1"
.endif
.segment "CODE"

.ifndef ROM16                    ; no 1571 pages in the 16 KB ROM
; Verify both ROM halves before reading CIA registers, since the 1571CR
; has a different, reduced interface in place of a full 6526.
cia_diagnostic:
        jsr cia_title
        jsr sel_present
        jeq cia_wait
        PRINTLNC C_GREY, " Identifying drive ROM"
        jsr buffers_ready
        jcs cia_wait
        lda #16
        sta half
        lda #$C0
        jsr rom_run
        jcs cia_comm
        jsr match_rom
        lda best_cnt
        cmp #8
        jne cia_unsupported
        lda best_idx
        cmp #3
        beq :+
        cmp #4
        beq :+
        jmp cia_unsupported
:
        sta cia_model
        lda #0
        sta half
        lda #$80
        jsr rom_run
        jcs cia_comm
        jsr match_rom
        lda best_cnt
        cmp #8
        jne cia_unsupported
        lda best_idx
        cmp cia_model
        jne cia_unsupported
        DRV_RUN pl_ciamon, pl_ciamon_end, DRV_CODE, 1, 12
        jcs cia_comm
        PRINTC C_WHITE, " Timer A: $"
        lda drv_buf+4
        jsr vid_hex
        lda drv_buf+3
        jsr vid_hex
        PRINT " -> $"
        lda drv_buf+8
        jsr vid_hex
        lda drv_buf+7
        jsr vid_hex
        jsr vid_nl
        PRINT " Timer B: $"
        lda drv_buf+6
        jsr vid_hex
        lda drv_buf+5
        jsr vid_hex
        PRINT " -> $"
        lda drv_buf+10
        jsr vid_hex
        lda drv_buf+9
        jsr vid_hex
        jsr vid_nl
        PRINT " Controls A/B: $"
        lda drv_buf+1
        jsr vid_hex
        PRINT "/$"
        lda drv_buf+2
        jsr vid_hex
        PRINT " -> $"
        lda drv_buf+11
        jsr vid_hex
        PRINT "/$"
        lda drv_buf+12
        jsr vid_hex
        jsr vid_nl
        PRINT " A: "
        ldx #0
        jsr cia_timer_summary
        PRINT "  B: "
        ldx #1
        jsr cia_timer_summary
        jsr vid_nl
        PRINT " Clock sampled A: "
        lda drv_buf+11
        and #$20
        beq :+
        PRINT "CNT"
        jmp @clock_b
:       PRINT "CPU"
@clock_b:
        PRINT "  B: "
        lda drv_buf+12
        and #$60
        beq @clock_cpu
        cmp #$20
        beq @clock_cnt
        cmp #$40
        beq @clock_a
        PRINT "A+CNT"
        jmp @clock_end
@clock_a:
        PRINT "A"
        jmp @clock_end
@clock_cnt:
        PRINT "CNT"
        jmp @clock_end
@clock_cpu:
        PRINT "CPU"
@clock_end:
        jsr vid_nl
        PRINTLNC C_GREY, " B: A = A underflow, +CNT = CNT high."
        PRINTLN " Bit 0: timer enabled. Values sampled"
        PRINTLN " ~31k CPU cycles apart; read-only"
        PRINTLN " Stopped or unchanged is inconclusive"
        jsr end_done
        jmp cia_active_prompt

; A changed counter is an observation, not a complete CIA timer test.
cia_timer_summary:
        lda drv_buf+1,x
        cmp drv_buf+11,x
        bne @control
        and #1
        beq @stopped
        txa
        asl
        tax
        lda drv_buf+3,x
        cmp drv_buf+7,x
        bne @changed
        lda drv_buf+4,x
        cmp drv_buf+8,x
        bne @changed
        PRINT "unchanged"
        rts
@changed:
        PRINT "changed"
        rts
@stopped:
        PRINT "stopped"
        rts
@control:
        PRINT "control changed"
        rts
cia_unsupported:
        PRINTLNC C_YELL, " Unknown or unsupported ROM"
        PRINTLN " Full 6526 check skipped (incl. 1571CR)"
        jsr end_stopped
        jmp cia_wait
cia_active_prompt:
        PRINTLNC C_WHITE, " T for active timer test"
        jsr print_quit_prompt
@key:   jsr key_wait
        jsr select_drive_key
        jcs cia_diagnostic
        cmp #'Q'
        jeq cia_active_exit
        cmp #'T'
        bne @key
        jsr draw_screen
        PRINTLNC C_WHITE, "Active CIA Timer Test"
        PRINTLNC C_RED, " Alters timers and interrupt masks"
        PRINTLNC C_GREY, " Power-cycle drive after test"
        PRINTLNC C_WHITE, " Y to start"
        jsr print_quit_prompt
cia_active_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs cia_diagnostic
        cmp #'Q'
        jeq cia_active_exit
        cmp #'Y'
        bne cia_active_confirm
        jsr easy_load_overlay
        jsr buffers_ready
        jcs cia_failed
        DRV_RUN pl_ciatest, pl_ciatest_end, DRV_CODE, 1, 2
        bcc @result
        jsr comm_fail
        jsr end_failed
        jmp cia_active_reset
@result:
        PRINT " Timer failure bits: $"
        lda drv_buf+1
        jsr vid_hex
        jsr vid_nl
        PRINTLN " 1 A count, 2 A timeout,"
        PRINTLN " 4 B count, 8 B timeout"
        PRINT " Control failure bits: $"
        lda drv_buf+2
        jsr vid_hex
        jsr vid_nl
        PRINTLN " 1/2 A/B IRQ status, 4/8 stop,"
        PRINTLN " 10/20 A/B flag clear (hex)"
        PRINTLN " 40 B cascade, 80 mask (hex)"
        lda drv_buf+1
        ora drv_buf+2
        bne :+
        jsr end_passed
        jmp cia_active_reset
:       jsr end_failed
cia_active_reset:
        PRINTLNC C_YELL, " Power-cycle drive before further use"
cia_active_wait:
        jsr select_return_wait
        jcs cia_diagnostic
cia_active_exit:
        rts
cia_comm:
        jsr comm_fail
cia_failed:
        jsr end_failed
cia_wait:
        jsr select_return_wait
        jcs cia_diagnostic
        rts
cia_title:
        PAGE "1570/1571 CIA Timer Observation"
        rts

.endif
; Commands are deliberately not interpreted: the confirmation is required for
; every command because even innocuous-looking DOS commands can alter media.
command_console:
        lda #0
        sta command_len
command_entry:
        jsr sel_present
        bne command_draw
        jsr command_title
        jsr select_return_wait
        jcs command_entry
        rts
command_title:
        PAGE "Send DOS Command"
        rts
command_draw:
        jsr command_title
        PRINTLNC C_RED, " Commands can change or erase a disk"
        PRINTLNC C_GREY, " Type command; RETURN sends; STOP exits"
        PRINTLN " DEL edits; SHIFT for symbols"
        jsr print_digit_hint
        PRINT " >"
        ldx #0
@show: cpx command_len
        beq command_loop
        lda command_buf,x
        jsr vid_putc
        inx
        bne @show
command_loop:
        jsr key_wait
        cmp #$86
        bne :+
        jsr f3_key
        cmp #$03
        jeq command_exit
        cmp #0
        jeq command_loop
        jmp @append
:
        cmp #'P'                ; typed here, not a probe
        beq @append
        jsr select_drive_key
        jcs command_entry
        cmp #$03
        jeq command_exit
        cmp #$0D
        beq @enter
        cmp #$14
        beq @delete
        cmp #$85
        bne :+
        lda #'>'
:
        cmp #$20
        bcc command_loop
        cmp #$60
        bcs command_loop
@append:
        ldx command_len
        cpx #32
        bcs command_loop
        sta command_buf,x
        inc command_len
        jmp command_draw
@delete:
        lda command_len
        beq command_loop
        dec command_len
        jmp command_draw
@enter:
        lda command_len
        beq command_loop
        jsr vid_nl
        PRINTLNC C_WHITE, " Y to send    N to edit"
        jsr print_quit_prompt
command_confirm:
        jsr key_wait
        jsr select_drive_key
        jcs command_entry
        cmp #'N'
        jeq command_draw
        cmp #'Q'
        jeq command_exit
        cmp #'Y'
        bne command_confirm
        jsr drv_open15
        bcs @comm
        ldx #<command_buf
        ldy #>command_buf
        lda command_len
        jsr drv_command
        bcs @comm
        lda #120
        jsr dos_result
        bcc @wait
@comm:  jsr comm_fail
        jsr end_failed
@wait:  jsr select_return_wait
        bcc command_exit
        jmp command_console
command_exit:
        rts

; ---------------------------------------------------------------------------
; Blank content area with fixed drive selector and status footer.
; Start a page: clear it, draw the footer and print the title that follows
; the JSR in white (the PAGE macro in inc/print.inc).
page_title:
        jsr draw_screen
        COLOR C_WHITE
        jmp vid_pstr

draw_screen:
        lda #0
        sta vid_top
        sta vid_rev
        COLOR C_GREY
        jsr vid_cls
        jsr draw_footer
        lda #0
        sta vid_col
        sta vid_row             ; the banner is on every page
        PRINTLNC C_CYAN, "Rad Restoration 1541 Diagnostic v0.5"
        lda #2
        sta vid_top
        rts

; Preserve content cursor and colors while updating the fixed footer.
draw_footer:
        jsr vid_undot           ; while the cursor is still after them
        lda vid_row
        pha
        lda vid_col
        pha
        lda vid_color
        pha
        lda vid_rev
        pha
        lda #0
        sta vid_rev
        ldx #23
        jsr vid_goto
        PRINTC C_GREY, "Drive "
        lda #0
        sta hi
@d:     ldx hi
        lda found
        and bits,x
        beq @absent
        lda #C_GREEN            ; green background: the drive answered
        bne @pad
@absent:
        lda #C_DARK             ; dark background: it did not
@pad:   sta footer_pad
        lda #$80
        sta vid_rev
        lda footer_pad
        sta vid_color
        lda #' '
        jsr vid_putc
        ldx hi
        lda drive_tens,x
        jsr vid_putc
        lda drv_dev             ; the selection key is brighter, yellow when selected
        sec
        sbc #8
        cmp hi
        beq @selected
        ldx hi
        lda found
        and bits,x
        beq @dim
        lda #C_LGREEN
        bne @key
@dim:   lda #C_MID
        bne @key
@selected:
        lda #C_YELL
@key:   sta vid_color
        ldx hi
        lda selkeys,x
        jsr vid_putc
        lda footer_pad
        sta vid_color
        lda #' '
        jsr vid_putc
        lda #0
        sta vid_rev
        lda #' '
        jsr vid_putc
        inc hi
        lda hi
        cmp #4
        bne @d
        PRINTC2 C_MID, " "      ; Probe always has its background
        PRINTC2 C_WHITE, "P"
        PRINTC2 C_MID, "robe "
        lda #0
        sta vid_rev
        jsr vid_clrline
        lda #0
        ldx #24
        jsr vid_goto
        lda scan_unit
        beq @scanned
        PRINTC C_GREY, "Scanning units 8-11"
        jmp @st
@scanned:
        jsr sel_present
        bne :+
        PRINTC C_RED, "No drive at selected unit"
        jmp @st
:
        COLOR C_GREY
        jsr print_cached
@st:    jsr vid_clrline
        pla
        sta vid_rev
        pla
        sta vid_color
        pla
        sta vid_col
        pla
        sta vid_row
        rts
drive_tens: .byte '0','0','1','1'

; A<>0 (Z clear) if the selected drive answered the last probe
sel_present:
        lda drv_dev
        sec
        sbc #8
        tax
        lda found
        and bits,x
        rts

; print the cached status line of the selected drive
print_cached:
        jsr cache_slot
        ldy #0
:       lda stcache,x
        beq @e
        jsr vid_putc
        inx
        iny
        cpy #39
        bne :-
@e:     rts

; copy drv_stat into the cache slot of drive drv_dev
cache_status:
        jsr cache_slot
        ldy #0
:       lda drv_stat,y
        sta stcache,x
        beq @e
        inx
        iny
        cpy #39
        bne :-
        lda #0
        sta stcache,x
@e:     jmp draw_footer

stoff:  .byte 0,40,80,120

; X = offset of drive drv_dev's slot in stcache.
cache_slot:
        ldx drv_dev
        lda stoff-8,x
        tax
        rts

bits:   .byte 1,2,4,8

; ---------------------------------------------------------------------------
; Probe devices 8-11 (retrying `tries` times if none answers).
; Keeps the selected device if it still answers, else picks the first found.
scan:
        lda #0
        sta prevfound
        sta stable
        lda #C_MID              ; light grey border while probing
        sta VIC_BORDER
@again: lda #0
        sta scanbits
        sta idx
        lda #8
        sta tp
@d:     jsr probe_spin          ; the status line turns while the drives are probed
        lda tp
        jsr drv_probe
        bcs @next
        ldx idx
        lda scanbits
        ora bits,x
        sta scanbits
        lda scanbits            ; show a drive as soon as it answers
        ora found
        sta found
        jsr draw_footer
@next:  inc idx
        inc tp
        lda tp
        cmp #12
        bne @d
        lda scanbits
        sta found
        ; Drives start up at different times: keep looking until the set of
        ; answering drives has not changed for 3 passes, or we run out of tries.
        lda found
        beq @nochg
        cmp prevfound
        bne @chg
        inc stable
        lda stable
        cmp #3
        bcs @done
        jmp @wait
@chg:   lda #0
        sta stable
@nochg: lda found
@wait:  sta prevfound
        dec tries
        beq @done
        ldx #125
        jsr iec_delay_ms
        jsr probe_spin
        ldx #125
        jsr iec_delay_ms
        jmp @again
@done:  lda #0
        sta VIC_BORDER
        rts

        .export probe_spin
; One step of the spinner at the end of "Scanning units 8-11" on the status line.
probe_spin:
        lda vid_row
        pha
        lda vid_col
        pha
        lda #19                 ; just after the text: vid_spin leaves the space
        ldx #24
        stx vid_row
        sta vid_col
        jsr vid_spin
        pla
        sta vid_col
        pla
        sta vid_row
        rts

; Probe the four drives and read each answering drive's DOS status line.
probe_all:
        lda #1
        sta scan_unit
        jsr draw_footer
        jsr scan
        ; clear the cache of drives that did not answer; read the others
        lda drv_dev
        pha
        lda #8
        sta drv_dev
@n:     jsr sel_present
        bne @read
        jsr cache_slot          ; absent: empty the slot
        lda #0
        sta stcache,x
        jmp @next
@read:  jsr drv_open15
        bcs @bad
        jsr drv_status
        bcs @bad
        jsr cache_status
        jmp @next
@bad:   lda #0
        sta drv_stat
        jsr cache_status        ; (empty: answered the probe but not the status read)
@next:  inc drv_dev
        lda drv_dev
        cmp #12
        bne @n
        pla
        sta drv_dev
        lda #0
        sta scan_unit
        jmp draw_footer

; if the selected drive is absent but another answered, select the first one
select_first:
        jsr sel_present
        bne @r
        ldx #0
:       lda found
        and bits,x
        bne @pick
        inx
        cpx #4
        bne :-
        rts                     ; nobody answered: leave the selection alone
@pick:  lda dnum,x
        sta drv_dev
@r:     rts

; ---------------------------------------------------------------------------
; elapsed-time clock (CIA1 time-of-day)
tod_reset:
        lda #0
        sta $DC0F               ; TOD, not alarm, on writes
        sta $DC0B               ; hours (this latches the clock)
        sta $DC0A
        sta $DC09
        sta $DC08               ; tenths: starts it running
        rts

; mm:ss.t of the TOD clock, then the line ends (file performance test).
print_tod:
        jsr print_mmss
        lda #'.'
        jsr vid_putc
        lda $DC08               ; tenths: releases the latch
        and #$0F
        ora #'0'
        jsr vid_putc
        jmp vid_bol             ; a time in the last columns has already wrapped
; mm:ss of the TOD clock.
print_elapsed:
        jsr print_mmss
        lda $DC08               ; tenths: releases the latch
        rts
print_mmss:
        lda $DC0B               ; reading hours latches the time
        lda $DC0A
        jsr vid_hex             ; minutes (BCD)
        lda #':'
        jsr vid_putc
        lda $DC09
        jmp vid_hex             ; seconds (BCD)

; ui_tick: called from long waits, one spinner step per call as a sign of life
ui_tick = vid_spin

; ---------------------------------------------------------------------------
; Baseline tests (B: no disk needed, R: disk required). Each check prints a
; label, then its result in column RES_COL.
; Results sit in one column at the end of the label line; any progress dots
; printed while the test ran are cleared first.
RES_COL = 33
res_pos:
        lda #RES_COL
        sta vid_col
        jmp vid_clrline
res_ok:
        jsr res_pos
        PRINTC C_GREEN, "OK"
        jmp vid_nl
res_fail:
        inc nfail
res_fail_text:
        jsr res_pos
        PRINTC C_RED, "Fail"
        jmp vid_nl
res_skip:
        jsr res_pos
        PRINTC C_YELL, "Skipped"
        jmp vid_nl
; The command ran, but only an observer can tell whether the drive did it.
res_done:
        jsr res_pos
        PRINTC C_WHITE, "Done"
        jmp vid_nl

run_baseline:
        lda #0
        sta bl_disk
        PAGE "Baseline (No Disk)"
        lda #0
        sta nfail
        sta baseline_skipped
        sta baseline_nodir
        jsr tod_reset
        jsr sel_present
        bne @go
        jmp bl_wait
@go:
        ; 1. C64 side
        lda #0
        sta easy_ram_ok
        PRINTC C_GREY, " C64 RAM"
        jsr vid_charset_rom     ; the test overwrites the RAM character set
        jsr c64_ramtest
        php
        jsr vid_charset
        plp
        bcc @ramok
        jsr res_fail
        PRINTC C_RED, "  $"
        lda ram_adr+1
        jsr vid_hex
        lda ram_adr
        jsr vid_hex
        PRINT " read $"
        lda ram_got
        jsr vid_hex
        PRINT " want $"
        lda ram_exp
        jsr vid_hex
        jsr vid_nl
        jmp @bus
@ramok:
        lda #1
        sta easy_ram_ok
        jsr res_ok
@bus:   PRINTC C_GREY, " IEC bus"
        jsr iec_lines
        and #(IEC_CLK_IN | IEC_DAT_IN)
        cmp #(IEC_CLK_IN | IEC_DAT_IN)
        beq @busok
        jsr res_fail
        PRINTLNC C_RED, "  A line is held low (cable/drive)"
        jmp @dos
@busok: jsr res_ok
        ; 2. the drive answers (any status will do); the later checks need it
@dos:   PRINTC C_GREY, " Drive responds"
        jsr drv_open15
        bcs @commfail
        jsr drv_status
        bcs @commfail
        jsr cache_status
        jsr res_ok
        jmp @rom
@commfail:
        jsr res_fail
        jsr comm_fail
        jmp bl_summary
        ; 3. ROM
@rom:   PRINTC C_GREY, " ROM checksum"
        jsr rom_test
        ; 4. drive RAM
        PRINTC C_GREY, " Drive RAM"
        jsr drive_ramtest
        ; 5. VIAs
        PRINTC C_GREY, " Drive VIAs"
        jsr drive_viatest
        ; 6. head
        PRINTC C_GREY, " Head bump"
        jsr head_bump
        jsr head_led
        bcc :+
        inc nfail
:
        jsr sensors
bl_summary:
        jsr vid_nl
        lda baseline_nodir
        beq :+
        PRINTC C_YELL, " No 1541 directory ($"
        lda baseline_fmt
        jsr vid_hex
        PRINTLN "): reformat"
:
        PRINTC C_GREY, " Took "
        jsr print_tod
        lda nfail
        bne :+
        lda baseline_skipped
        beq @passed
        PRINTLNC C_YELL, " Some checks skipped"
@passed:
        jsr end_passed
        jmp bl_wait
:       PRINTC C_RED, " "
        lda nfail
        jsr vid_dec8
        PRINTLN " check(s) failed"
        jsr end_failed
bl_wait:
        jsr select_return_wait
        bcc @r
        lda bl_disk
        jeq run_baseline
        jsr easy_load_overlay
        jmp run_baseline_disk
@r:     rts

.segment "OVERLAY"
; Tests that need a readable disk: DOS initialization, track 18 sector 0,
; head seeks and half-steps. Any failure counts, since the disk is expected.
run_baseline_disk:
        PAGE "Baseline (Disk Required)"
        lda #1
        sta bl_disk
        lda #0
        sta nfail
        sta baseline_skipped
        sta baseline_nodir
        jsr tod_reset
        jsr sel_present
        jeq bl_wait
        PRINTC C_GREY, " Disk initialize"
        jsr sector_init
        bcc :+
        jsr res_fail
        jsr sector_error
        jmp bl_summary
:       jsr res_ok
        PRINTC C_GREY, " Read track 18 sector 0"
        lda #18
        jsr fetch_track
        bcc :+
        jsr res_fail
        jsr sector_error
        jmp bl_summary
:       lda sector_data+2       ; DOS format byte
        sta baseline_fmt        ; the read worked; the directory is reported
        eor #$41                ; at the end, as a warning about the disk
        sta baseline_nodir
        jsr res_ok
        COLOR C_GREY
        lda #18
        jsr head_seek
        lda #35
        jsr head_seek
        lda #1
        jsr head_seek
        jsr baseline_half
        jsr sensors
        jmp bl_summary

; Report the failed sector_* operation from sector_state.
; Half-step both ways from track 18; a failure includes an unreadable disk.
baseline_half:
        lda #0
        jsr head_mech
        bcs @fail
        lda #1
        jsr head_mech
        bcs @fail
        rts
@fail:  inc nfail
        rts
.segment "CODE"

comm_fail:
        PRINTC C_RED, "  Communication failed (err "
        lda iec_err
        jsr vid_hex
        PRINTLN ")"
        rts

; Prompt, wait for a key; C=1 if it selected another drive.
; The one way out of every page, on the third line from the bottom of the screen.
; A finished page: Q leaves (C=0), Space runs it again (C=1); a drive key only
; changes the selected drive.
PROMPT_ROW = 22

select_return_wait:
        jsr prompt_row
        PRINTC C_GREY, " Q to exit, Space to repeat"
@key:   jsr key_wait
        jsr select_drive_key
        bcc :+
        jsr draw_footer
        jmp @key
:       cmp #' '
        beq @r                  ; equal: C=1
        cmp #'Q'
        bne @key
        clc
@r:     rts

; The last line of a test or action. Under the banner a page has one row fewer: if a
; result already stands on the last row above the prompt, the verdict goes beside it
; instead of on a new row that would scroll the page.
end_bol:
        lda vid_col
        beq @r
        cmp #31
        bcs @new
        lda vid_row
        cmp #PROMPT_ROW-1
        bne @new
        lda #31
        sta vid_col
@r:     rts
@new:   jmp vid_nl

end_passed:
        jsr end_bol
        PRINTLNC C_GREEN, " Passed"
        rts
end_done:
        jsr end_bol
        PRINTLNC C_GREEN, " Done"
        rts
end_failed:
        jsr end_bol
        PRINTLNC C_RED, " Failed"
        rts
end_stopped:
        jsr end_bol
        PRINTLNC C_YELL, " Stopped"
        rts

; Below any text that reaches the prompt line.
prompt_row:
        jsr vid_bol
        lda vid_row
        cmp #PROMPT_ROW
        bcs :+
        lda #0
        ldx #PROMPT_ROW
        jsr vid_goto
:       rts

; For a page with keys of its own; the cursor stays where it was.
print_quit_prompt:
        lda vid_row
        pha
        lda vid_col
        pha
        lda #0
        ldx #PROMPT_ROW
        jsr vid_goto
        PRINTC C_GREY, " Q to exit"
        pla
        sta vid_col
        pla
        sta vid_row
        rts

; Keep a page's running output above the prompt: A = its first row, which it
; returns to (cleared) when the next lines might not fit.
log_room:
        ldx vid_row
        cpx #PROMPT_ROW-2          ; (rows are one lower under the banner)
        bcc @r
        sta log_first
        sta log_row
        COLOR C_GREY
:       lda #0
        ldx log_row
        jsr vid_goto
        jsr vid_clrline
        inc log_row
        lda log_row
        cmp #PROMPT_ROW
        bne :-
        lda #0
        ldx log_first
        jsr vid_goto
@r:     rts

; After a payload or recalibration failed: the head may be anywhere.
head_unknown_comm:
        jsr comm_fail
head_unknown:
        PRINTLNC C_RED, " Head state unknown; power-cycle drive"
        sec
        rts

; Text-entry pages: the drive-selection digits are also ordinary characters.
print_digit_hint:
        PRINTLN " F3 then 8/9/0/1 types that digit"
        rts

; Only after closing every channel left something open (sector_check_buffers).
print_buffers_busy:
        PRINTLN " Drive buffers in use; reset the drive"
        rts

; Check that no open DOS file holds the drive buffers (sector_check_buffers).
; C=0 free; C=1 after printing why not (buffers in use, or no answer).
; The same on a results-column line: "Fail" first, then why.
buffers_ready_res:
        jsr sector_check_buffers
        bcc buffers_ok
        jsr res_fail_text
        jmp buffers_why
buffers_ready:
        jsr sector_check_buffers
        bcc buffers_ok
buffers_why:
        COLOR C_RED
        lda sector_state
        cmp #5
        bne @comm
        jsr print_buffers_busy
        sec
        rts
@comm:  jsr comm_fail
        sec
buffers_ok:
        rts

; A = DOS job result. These errors can also occur with damaged media or a drive fault.
; C=1 if it was one of them and the hint was printed.
print_job_media_hint:
        ldx #media_jobs_end-media_jobs-1
:       cmp media_jobs,x
        beq @hint
        dex
        bpl :-
        clc
        rts
@hint:  PRINTLN " Check for a readable disk"
        sec
        rts
media_jobs: .byte 2, 3, 4, 5, 9, 11, 15
media_jobs_end:

; Print the cached DOS status line (drv_stat) and a newline.
print_stat:
        ldy #0
:       lda drv_stat,y
        beq @e
        jsr vid_putc
        iny
        bne :-
@e:     jmp vid_nl

; Wait for a DOS command to finish (A = attempts, see drv_wait_status) and
; show its status line. C=1 if the drive stopped answering.
dos_result:
        jsr drv_wait_status
        bcs @e
        jsr cache_status
        jsr status_good
        php
        COLOR C_WHITE
        plp
        bcs :+
        COLOR C_RED
:       php
        PRINT " DOS status: "
        jsr print_stat
        plp
        bcc :+
        jsr end_done
        clc
        rts
:       jsr end_failed
        clc
@e:     rts

; C=1 if drv_stat reports success.
status_good:
        lda drv_stat
        cmp #'0'
        bne :+
        lda drv_stat+1
        cmp #'2'
        bcc @yes
        clc
        rts
:       cmp #'7'
        bne @no
        lda drv_stat+1
        cmp #'3'
        beq @yes
@no:    clc
        rts
@yes:   sec
        rts

; ---------------------------------------------------------------------------
; Drive RAM: both copies of the RAM test (see drive/ramtest.s)
drive_ramtest:
        lda easy_ram_ok
        bne :+
ramtest_skip:
        lda #1
        sta baseline_skipped
        jmp res_skip
:
        jsr easy_stage_ramtests
        ; payload takes ~0.6 s
        DRV_RUN pl_ramtest_a, pl_ramtest_a_end, $0300, 3, 6
        bcs @comm
        jsr ram_result
        bcs @bad
        DRV_RUN pl_ramtest_b, pl_ramtest_b_end, $0500, 3, 6
        bcs @comm
        jsr ram_result
        bcs @bad
        jmp res_ok
@bad:   rts                     ; (already reported)
@comm:  jsr res_fail
        jmp comm_fail

; The C64 RAM test overwrites the overlay, so load it for every invocation.
.ifndef ROM16
easy_load_overlay:
        lda #2
        ldx #$A0
        ldy #30
        bne easy_load_bank
easy_load_fileoverlay:
        lda #1
        ldx #$B0
        ldy #16
        bne easy_load_bank
easy_load_speedoverlay:
        lda #3
        ldx #$A0
        ldy #32
; A = bank, X = source page in ROMH, Y = pages to copy to $1000.
easy_load_bank:
        sta ovl_bank
        stx overlay_src+1
        sty ovl_pages
        ldx #overlay_copy_end-overlay_copy-1
:       lda overlay_copy,x
        sta $C000,x
        dex
        bpl :-
        jmp $C000
overlay_copy:
        php
        sei
        lda ovl_bank
        sta $DE00
        lda #0
        sta overlay_src
        sta overlay_dst
        lda #$10
        sta overlay_dst+1
        ldx ovl_pages
        ldy #0
:       lda (overlay_src),y
        sta (overlay_dst),y
        iny
        bne :-
        inc overlay_src+1
        inc overlay_dst+1
        dex
        bne :-
        lda #0
        sta $DE00
        plp
        rts
overlay_copy_end:
        .assert overlay_copy_end-overlay_copy <= 128, error, "overlay copy exceeds RAM stub"

; Reload after the C64 RAM test, which destroys both staging areas.
; Bank 1 mirrors bank 0 ROML so its NMI handler remains mapped.
easy_stage_ramtests:
        ldx #bank_copy_end-bank_copy-1
:       lda bank_copy,x
        sta $C000,x
        dex
        bpl :-
        jmp $C000
bank_copy:
        lda #1
        sta $DE00
        ldx #0
:       lda $A000,x
        sta $0900,x
        lda $A100,x
        sta $0A00,x
        lda $A200,x
        sta $0B00,x
        lda $A300,x
        sta $0C00,x
        inx
        bne :-
        lda #0
        sta $DE00
        rts
bank_copy_end:
        .assert bank_copy_end-bank_copy <= 128, error, "bank copy exceeds RAM stub"
        .assert nmi < $A000, lderror, "NMI handler must be in mirrored ROML"
.else
; 16 KB ROM build: overlays and RAM tests are unpacked from ROM by the boot stub
; (src/rom/boot16.s). This code must sit below $A000, where BASIC's half appears.
.segment "LOADER"
ROM_LOAD = $E003                ; A = chunk
easy_load_overlay:
        lda #1
        bne rom_chunk
easy_load_fileoverlay:
        lda #2
        bne rom_chunk
easy_load_speedoverlay:
        lda #3
        bne rom_chunk
easy_stage_ramtests:
        lda #4
rom_chunk:
        ldx #$37                ; both ROMs in
        stx $01
        jsr ROM_LOAD
        lda #$35                ; all RAM and I/O
        sta $01
        rts
.assert * < $A000, lderror, "loader must be below $A000"
.segment "CODE"
.endif

; C=1 (after printing FAIL + details) if the RAM test reported a failure
ram_result:
        lda drv_buf+6           ; phase of first failure; 0 = none
        bne @f
        clc
        rts
@f:     jsr res_fail
        PRINTC C_RED, "  $"
        lda drv_buf+3
        jsr vid_hex
        lda drv_buf+2
        jsr vid_hex
        PRINT " read $"
        lda drv_buf+4
        jsr vid_hex
        PRINT " want $"
        lda drv_buf+5
        jsr vid_hex
        jsr vid_nl
        PRINTC C_GREY, "  ("
        lda drv_buf+1
        jsr vid_dec8
        PRINT " bad, "
        lda drv_buf+6
        cmp #2
        beq :+
        PRINT "data"
        jmp :++
:       PRINT "address"
:       PRINTLN " test)"
        sec
        rts

; ---------------------------------------------------------------------------
drive_viatest:
        lda easy_ram_ok
        jeq ramtest_skip
        jsr easy_load_overlay
        DRV_RUN pl_viatest, pl_viatest_end, $0300, 1, 4
        bcc :+
        jsr res_fail
        jmp comm_fail
:       lda drv_buf+1
        ora drv_buf+2
        bne @bad
        jmp res_ok
@bad:   jsr res_fail
        PRINTC C_RED, "  VIA1 "
        lda drv_buf+1
        jsr vid_hex
        PRINT "  VIA2 "
        lda drv_buf+2
        jsr vid_hex
        jsr vid_nl
        PRINTLNC C_GREY, "  (bits: 1 T1, 2 T2, 4 T2 rate, 8 SR,"
        PRINTLN "   $10 data bus stuck)"
        rts

; ---------------------------------------------------------------------------
; Head exerciser page. Bump, seeks, half-steps and the motor pulse go through DOS
; jobs or short drive payloads; none leaves the head or port changed afterwards.
run_head_exerciser:
        lda #0                  ; DOS has the head; this RAM is never cleared and
        sta step_active         ; the baseline RAM test writes over it
        PAGE "Head Exerciser"
        PRINTLNC C_GREY, " F1  Bump head"
        PRINTLN " F2  Motor pulse"
        PRINTLN " F3  Seek track 18 (needs disk)"
        PRINTLN " F4  Seek track 35 (needs disk)"
        PRINTLN " F5  Pulse LED"
        PRINTLN " F6  Half-step inward (stays there)"
        PRINTLN " F7  Half-step outward (stays there)"
        PRINTLN " K   Reverse knock (mechanical stress)"
        jsr vid_nl
        jsr print_quit_prompt
head_loop:
        jsr key_wait
        pha
        lda #11                 ; room for this key's messages
        jsr log_room
        pla
        ldx step_active         ; keys that move the head through DOS, change
        beq @keys               ; drive or leave first put a half-stepped head back
        ldx #3
:       cmp step_keys,x
        beq @keys
        dex
        bpl :-
        pha
        jsr easy_load_fileoverlay
        jsr head_step_done
        pla
@keys:  jsr select_drive_key
        bcc :+
        jsr draw_footer
        jmp head_loop
:
        cmp #'Q'
        bne :+
        rts
:       pha
        jsr sel_present
        bne :+
        pla
        jmp head_loop
:       pla
        cmp #$85
        bne :+
        PRINTC C_GREY, " Head bump "
        jsr head_bump
        jmp head_loop
:       cmp #$86
        bne :+
        lda #18
        jsr head_seek
        jmp head_loop
:       cmp #$8A
        bne :+
        lda #35
        jsr head_seek
        jmp head_loop
:       cmp #$87
        bne :+
        jsr head_led
        jmp head_loop
:       cmp #$88
        bne :+
        lda #0
        beq @step
:       cmp #$8B
        bne :+
        lda #1
@step:  pha
        jsr easy_load_fileoverlay
        pla
        jsr head_step
        jmp head_loop
:       cmp #$89
        bne :+
        lda #2
        jsr head_mech
        jmp head_loop
:       cmp #'K'
        bne :+
        jsr easy_load_fileoverlay
        jsr reverse_knock
:       jmp head_loop
; F2, F5, F6, F7: motor pulse, LED and half-steps keep the head where it is.
step_keys: .byte $89, $87, $8B, $88

head_mech:
        sta mech_action
        lda #0
        sta mech_result
        COLOR C_GREY
        lda mech_action
        bne :+
        PRINT " Half-step out and return"
        jmp @named
:       cmp #1
        bne :+
        PRINT " Half-step in and return"
        jmp @named
:       PRINT " Motor pulse"
@named: jsr buffers_ready_res
        bcc @ready
        lda #1                  ; no answer
        ldx sector_state
        cpx #5
        bne @failed
        lda #3                  ; buffers busy
@failed:
        sta mech_result
        sec
        rts
@ready:
        lda mech_action
        cmp #2
        jeq @param
        lda #18
        sta head_par
        lda #0
        sta head_par+1
        ldx #<head_par
        ldy #>head_par
        jsr drv_seek
        jcs @comm
        lda job_res
        cmp #1
        beq @param
        jsr res_fail_text
        PRINTC C_RED, " Track 18 seek failed: job $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        lda job_res
        jsr print_job_media_hint
        lda #2                  ; unreadable disk
        bcs @failed
        lda #4                  ; other job error
        bcc @failed
@param: SETPTR drv_addr, DRV_PARAM
        lda mech_action
        jsr drv_poke
        bcs @comm
        DRV_RUN pl_mech, pl_mech_end, DRV_CODE, 4, 0
        bcs @comm
        jsr res_done
        clc
        rts
@comm:  lda #1
        sta mech_result
        jsr res_fail_text
        jsr comm_fail
        sec
        rts

head_led:
        PRINTC C_GREY, " LED"
        jsr buffers_ready_res
        bcc @ready
        rts
@ready:
        DRV_WRITE pl_led, DRV_CODE, pl_led_end-pl_led
        bcs @err
        SETPTR drv_addr, DRV_CODE
        jsr drv_exec
        bcs @err
        lda #0
        sta tries               ; phase: ON, OFF, ON, two seconds each
@phase: jsr res_pos
        lda tries
        lsr
        bcs @off
        PRINTC C_YELL, "ON"
        jmp @hold
@off:   PRINTC C_GREY, "OFF"
@hold:  lda #8
        pha
@wait:  ldx #250
        jsr iec_delay_ms
        pla
        sec
        sbc #1
        pha
        bne @wait
        pla
        inc tries
        lda tries
        cmp #3
        bne @phase
        lda #8
        jsr drv_wait_status
        bcs @err
        jsr cache_status
        jsr res_pos
        PRINTC C_GREEN, "OK"
        jsr vid_nl
        clc
        rts
@err:   jsr res_fail_text
        jsr comm_fail
        sec
        rts

; DOS job $B0 seeks and reads a header; it requires a readable disk.
head_seek:
        sta head_par
        lda #0
        sta head_par+1
        PRINTC C_GREY, " Seek track "
        lda head_par
        jsr vid_dec8
        ldx #<head_par
        ldy #>head_par
        jsr drv_seek
        bcc :+
        jsr res_fail
        jmp comm_fail
:       jsr head_job_result
        lda job_res
        cmp #1
        beq :+
        jsr print_job_media_hint
:       rts

; ---------------------------------------------------------------------------
; Head: have the DOS bump the head (steps out to the stop and back to track 1;
; the motor and LED come on for the duration).
head_bump:
        lda #$C0
        ldx #4
        jsr drv_job
        bcc :+
        jsr res_fail
        jmp comm_fail
:       jmp head_job_result
head_job_result:
        lda job_res
        cmp #1
        beq @ok
        jsr res_fail
        PRINTC C_RED, "  DOS job error $"
        lda job_res
        jsr vid_hex
        jsr vid_nl
        rts
@ok:    jmp res_ok

; Raw sensor bits from VIA2 port B ($1C00): bit4 write-protect, bit7 SYNC.
sensors:
        SETPTR drv_addr, $1C00
        lda #1
        jsr drv_read
        bcs @e
        PRINTC C_GREY, " Sensors, port B $"
        lda drv_buf
        jsr vid_hex
        jsr res_pos
        PRINTC C_WHITE, "WP "
        lda drv_buf
        and #$10
        beq :+
        PRINT "high"
        jmp :++
:       PRINT "low"
:       jmp vid_nl
@e:     inc nfail
        jmp comm_fail

; ---------------------------------------------------------------------------
; ROM identification
; Upload the checksum payload, run it for 8 blocks starting at page A,
; and leave the 8 CRCs in crc_res. C=1 on failure.
rom_run:
        sta par
        lda #8
        sta par+1
        DRV_WRITE par, DRV_PARAM, 2
        bcc :+
        rts
:
        ; payload takes ~0.55 s
        DRV_RUN pl_romcrc, pl_romcrc_end, DRV_CODE, 3, 16
        bcs @e
        ldx #15
:       lda drv_buf+1,x
        sta crc_res,x
        dex
        bpl :-
        clc
        rts
@e:     sec
        rts

; Compare crc_res with every known ROM. half: 16 = upper 16K, 0 = lower 16K.
; Out: best_idx, best_cnt (0..8), best_mask (bit7 = first block mismatch)
match_rom:
        lda #0
        sta idx
        sta best_cnt
        sta best_idx
        sta best_mask
@ent:   lda idx                 ; cptr = rom_crc + idx*32 + half
        asl
        asl
        asl
        asl
        asl
        clc
        adc half
        adc #<rom_crc
        sta cptr
        lda #>rom_crc
        adc #0
        sta cptr+1
        lda #0
        sta mcnt
        sta badmask
        ldy #0
@blk:   ldx #0
        lda crc_res,y
        cmp (cptr),y
        beq :+
        inx
:       iny
        lda crc_res,y
        cmp (cptr),y
        beq :+
        inx
:       iny
        cpx #0
        bne @mm
        inc mcnt
@mm:    cpx #1                  ; carry = this block mismatched
        rol badmask
        cpy #16
        bne @blk
        lda idx
        beq @take               ; first entry is the initial best
        lda mcnt
        cmp best_cnt
        bcc @nx
        beq @nx                 ; keep the first best
@take:  lda mcnt
        sta best_cnt
        lda idx
        sta best_idx
        lda badmask
        sta best_mask
@nx:    inc idx
        lda idx
        cmp #rom_count
        bne @ent
        rts

rom_flags:                      ; flags byte of ROM best_idx -> A (bit7 = 32K)
        lda best_idx
        asl
        asl
        tax
        lda rom_table+2,x
        rts

print_rom_name:
        lda best_idx
        asl
        asl
        tax
        lda rom_table,x
        sta tp
        lda rom_table+1,x
        sta tp+1
        ldy #0
:       lda (tp),y
        beq @e
        jsr vid_putc
        iny
        bne :-
@e:     rts

print_map:                      ; best_mask: '.' good, '#' bad (first block left)
        lda best_mask
        sta tp
        ldx #8
:       asl tp
        bcs @bad
        lda #'.'
        .byte $2C
@bad:   lda #'#'
        jsr vid_putc
        dex
        bne :-
        rts

rom_test:
        lda #16
        sta half
        lda #$C0
        jsr rom_run
        bcc :+
        jsr res_fail
        jmp comm_fail
:       jsr match_rom
        lda best_cnt
        cmp #8
        jeq @upper_ok
        jsr res_fail
        PRINTLNC C_RED, "  ROM does not match any known image"
        PRINTC C_GREY, "  Closest: "
        COLOR C_WHITE
        jsr print_rom_name
        jsr vid_nl
        jsr print_blocks
        PRINTLNC C_GREY, "  (2K blocks from $C000; # = differs)"
        PRINTLN "  Few bad = damaged ROM; all bad ="
        PRINTLN "  other version / JiffyDOS / clone"
        rts
@upper_ok:
        jsr rom_flags
        bpl @done16
        ; 32K image (1570/1571/1581): also check the lower half
        lda #0
        sta half
        lda #$80
        jsr rom_run
        bcc :+
        jsr res_fail
        jmp comm_fail
:       jsr match_rom_lower
        bcc @done16
        rts
@done16:
        jsr res_ok
        PRINTC C_GREY, "  "
        jsr print_rom_name
        jsr vid_nl
        lda best_idx
        asl
        asl
        tax
        lda rom_table+3,x       ; supported flag
        bne @sup
        PRINTLNC C_YELL, "  (this drive type is not supported yet)"
@sup:   rts

print_blocks:
        PRINTC C_GREY, "  Blocks OK: "
        lda best_cnt
        jsr vid_dec8
        PRINT "/8   map "
        jsr print_map
        jmp vid_nl

; lower half must match the same image the upper half identified.
; C=0 if fine; C=1 (after printing) if not.
match_rom_lower:
        lda best_idx
        pha
        jsr match_rom
        pla
        cmp best_idx
        bne @bad
        lda best_cnt
        cmp #8
        bne @bad
        clc
        rts
@bad:   jsr res_fail
        PRINTLNC C_RED, "  Upper ROM half OK, lower half bad"
        jsr print_blocks
        sec
        rts

.segment "RODATA"
.include "refs.inc"

.segment "DRVCODE"
pl_romcrc:
        .incbin "../build/romcrc.bin"
pl_romcrc_end:
; tools/mkeasy.py checks the two bank-1 payload lengths before packaging.
pl_ramtest_a = $0900
pl_ramtest_a_end = pl_ramtest_a + 508
pl_ramtest_b = pl_ramtest_a_end
pl_ramtest_b_end = pl_ramtest_b + 508
.segment "OVERLAY"
pl_viatest:
        .incbin "../build/viatest.bin"
pl_viatest_end:
.segment "DRVCODE"
pl_led:
        .incbin "../build/led.bin"
pl_led_end:
.ifndef ROM16                    ; no 1571 pages in the 16 KB ROM
pl_ciamon:
        .incbin "../build/ciamon.bin"
pl_ciamon_end:
.endif
pl_mech:
        .incbin "../build/mech.bin"
pl_mech_end:
