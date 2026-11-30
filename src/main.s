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
.include "../inc/drive.inc"

.include "../inc/print.inc"
.import vid_init, vid_cls, vid_putc, vid_pstr, vid_hex, vid_nl, vid_goto, vid_dec8, vid_clrline
.importzp vid_row, vid_col, vid_color, vid_top, vid_rev
.import iec_init, iec_abort, iec_lines, iec_delay_ms
.importzp iec_err, timer_bad
.import drv_probe, drv_open15, drv_write, drv_exec, drv_read, drv_status, drv_command, drv_wait_status
.import drv_run, drv_poke, drv_job
.importzp drv_dev, drv_src, drv_addr, drv_len
.importzp run_src, run_len, run_addr, run_wait, run_nres, job_res
.import drv_buf, drv_stat
.import key_get, key_wait
.importzp testkey
.import c64_ramtest
.importzp ram_adr, ram_got, ram_exp
.import sector_fetch, sector_init, sector_data
.importzp joberr, track, sector
.import sector_viewer, disk_scan, disk_scan_1571, disk_directory, slow_format, disk_validate, disk_performance, sector_check_buffers
.import disk_bam, fast_format, quick_format, alignment_check, file_performance, reverse_knock, head_manual
.import speed_test
.import pl_ciatest, pl_ciatest_end
.importzp sector_state

.macro SETPTR zp, lbl
        lda #<lbl
        sta zp
        lda #>lbl
        sta zp+1
.endmacro

C_WHITE = 1
C_RED   = 2
C_CYAN  = 3
C_GREEN = 5
C_YELL  = 7
C_GREY  = 15
C_DARK  = 11
C_MID   = 12
C_LGREEN = 13
C_LIGHT = 15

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
.export menu_wait, ui_tick, head_loop, draw_screen, sel_present, command_loop, command_confirm
.export mode1571_loop, cia_wait, cia_selected, cia_active_prompt, cia_active_confirm, cia_active_wait
.export baseline_half, head_mech, select_drive_key, probe_all
.export mech_result, baseline_skipped, baseline_dos, run_baseline_disk, head_seek
.export cache_status, comm_fail, print_stat, tod_reset, print_missing_drive, print_select_return, select_return_wait, print_buffers_busy
.export print_job_media_hint
.export drive_ramtest, drive_viatest, res_ok, nmi, run_baseline, sensors, bl_summary, rom_test
.export easy_stage_ramtests, easy_ram_ok, easy_load_overlay
.export easy_load_fileoverlay, easy_load_speedoverlay
.exportzp found, nfail
.segment "BSS"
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
baseline_dos: .res 2
baseline_dos_failed: .res 1
easy_ram_ok: .res 1

.segment "CODE"

; ---------------------------------------------------------------------------
start:
        sei
        cld
        ldx #$FF
        txs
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
        PRINTLNC C_RED, " CIA1 timer B does not count."
        PRINTLN " Drive timing unreliable."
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
        PRINTLNC2 C_CYAN, "Rad Restoration 1541 Diagnostic v0.1"
        PRINTLNC C_WHITE, " B  Baseline (no disk needed)"
        PRINTLN " R  Baseline (disk required)"
        PRINTLN " H  Head exerciser"
        PRINTLN " S  Speed test"
        PRINTLN " V  Sector viewer"
        PRINTLN " E  Scan disk for errors"
        PRINTLN " T  Timed disk read"
        PRINTLN " D  Directory"
        PRINTLN " A  Alignment check"
        PRINTLN " W  File performance test"
        PRINTLN " M  Show disk BAM"
        PRINTLN " Q/F  Quick/Slow format"
        PRINTLN " L  Validate disk (destructive)"
        PRINTLN " C  Send DOS command"
        jsr vid_nl
        PRINTLN " G  Scan 1571 two-sided disk"
        PRINTLN " 7  1571 mode and side"
        PRINTLN " 6  1570/1571 CIA timers"
        rts
menu:
        jsr draw_menu
menu_wait:
@key:   lda testkey
        beq :+
        ldx #0
        stx testkey
        jmp @got
:       jsr key_get
        beq @key
@got:   cmp #'B'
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
:       cmp #'G'
        bne :+
        jsr easy_load_overlay
        jsr disk_scan_1571
        jmp menu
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
:       cmp #'Q'
        bne :+
        jsr easy_load_overlay
        jsr quick_format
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
        jsr slow_format
        jmp menu
:       cmp #'7'
        bne :+
        jsr easy_load_overlay
        jsr mode1571
        jmp menu
:       cmp #'6'
        bne :+
        jsr cia_diagnostic
        jmp menu
:       cmp #'P'
        bne :+
        lda #12
        sta tries
        jsr probe_all
        jsr select_first
        jsr draw_footer
        jmp menu_wait
:       jsr select_drive_key
        bcc :+
        jmp menu
:       jmp @key

selkeys: .byte '8','9','0','1'
dnum:    .byte 8,9,10,11

; Keys 8, 9, 0, 1 select units 8, 9, 10, 11 respectively.
select_drive_key:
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

.segment "OVERLAY"
; Explicit operator choice: do not infer a 1571 from an unknown ROM.
mode1571:
        jsr draw_screen
        PRINTLNC C_WHITE, "1571 Mode and Head Side"
        jsr sel_present
        bne @present
        jsr select_return_wait
        bcc :+
        jmp mode1571
:
        rts
@present:
        PRINTLNC C_YELL, " 1571 ONLY. Close all drive files."
        PRINTLNC C_GREY, " A  1571 mode (two-sided)"
        PRINTLN " B  1541-compatible mode"
        PRINTLN " C  Select side 0 (1541 mode)"
        PRINTLN " D  Select side 1 (1541 mode)"
        PRINTLN " Other key exits"
mode1571_loop:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp mode1571
:
        cmp #'A'
        bcc @exit
        cmp #'E'
        bcs @exit
        sec
        sbc #'A'
        asl
        tax
        lda mode_commands,x
        sta par
        lda mode_commands+1,x
        sta par+1
        jsr sector_check_buffers
        bcc @send
        lda sector_state
        cmp #5
        beq :+
        jmp @comm
:
        COLOR C_RED
        jsr print_buffers_busy
        jsr vid_nl
        jmp mode1571_loop
@send:
        lda par
        sta drv_src
        lda par+1
        sta drv_src+1
        lda #5
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        bcs @comm
        lda #8
        jsr drv_wait_status
        bcs @comm
        jsr cache_status
        PRINTC C_WHITE, " DOS status: "
        jsr print_stat
        jsr vid_nl
        jmp mode1571_loop
@comm: jsr comm_fail
        jmp mode1571_loop
@exit:  rts
mode_commands:
        .word mode_1571, mode_1541, mode_side0, mode_side1
mode_1571: .byte "U0>M1"
mode_1541: .byte "U0>M0"
mode_side0: .byte "U0>H0"
mode_side1: .byte "U0>H1"
.segment "CODE"

; Verify both ROM halves before reading CIA registers, since the 1571CR
; has a different, reduced interface in place of a full 6526.
cia_diagnostic:
        jsr draw_screen
        PRINTLNC C_WHITE, "1570/1571 CIA Timer Observation"
        jsr sel_present
        bne :+
        jmp cia_wait
:
        PRINTLNC C_GREY, " Identifying drive ROM"
        jsr sector_check_buffers
        bcc @buffers_free
        lda sector_state
        cmp #5
        beq :+
        jmp cia_comm
:
        COLOR C_RED
        jsr print_buffers_busy
        jsr vid_nl
        jmp cia_wait
@buffers_free:
        lda #16
        sta half
        lda #$C0
        jsr rom_run
        bcc :+
        jmp cia_comm
:
        jsr match_rom
        lda best_cnt
        cmp #8
        beq :+
        jmp cia_unsupported
:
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
        bcc :+
        jmp cia_comm
:
        jsr match_rom
        lda best_cnt
        cmp #8
        beq :+
        jmp cia_unsupported
:
        lda best_idx
        cmp cia_model
        beq :+
        jmp cia_unsupported
:
        SETPTR run_src, pl_ciamon
        lda #<(pl_ciamon_end-pl_ciamon)
        sta run_len
        lda #>(pl_ciamon_end-pl_ciamon)
        sta run_len+1
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #1
        sta run_wait
        lda #12
        sta run_nres
        jsr drv_run
        bcc :+
        jmp cia_comm
:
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
        PRINTLN " ~31k CPU cycles apart; read-only."
        PRINTLN " Stopped or unchanged is inconclusive."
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
        PRINTLNC C_YELL, " Unknown or unsupported ROM."
        PRINTLN " Full 6526 check skipped (incl. 1571CR)."
        jmp cia_wait
cia_active_prompt:
        PRINTLNC C_GREY, " T active timer test; other key exits"
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp cia_selected
:
        cmp #'T'
        beq :+
        jmp cia_active_exit
:
        jsr draw_screen
        PRINTLNC C_YELL, "Active CIA Timer Test"
        PRINTLN " Alters timers and interrupt masks."
        PRINTLN " Power-cycle drive after test."
        PRINTLN " Y starts; other key exits"
cia_active_confirm:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp cia_selected
:
        cmp #'Y'
        beq :+
        jmp cia_active_exit
:
        jsr easy_load_overlay
        jsr sector_check_buffers
        bcc @run
        lda sector_state
        cmp #5
        beq :+
        jmp cia_comm
:
        jsr print_buffers_busy
        jsr vid_nl
        jmp cia_wait
@run:   SETPTR run_src, pl_ciatest
        lda #<(pl_ciatest_end-pl_ciatest)
        sta run_len
        lda #>(pl_ciatest_end-pl_ciatest)
        sta run_len+1
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #1
        sta run_wait
        lda #2
        sta run_nres
        jsr drv_run
        bcc @result
        jsr comm_fail
        jmp cia_active_reset
@result:
        PRINT " Timer failure bits: $"
        lda drv_buf+1
        jsr vid_hex
        jsr vid_nl
        PRINTLN " 1 A count, 2 A timeout,"
        PRINTLN " 4 B count, 8 B timeout."
        PRINT " Control failure bits: $"
        lda drv_buf+2
        jsr vid_hex
        jsr vid_nl
        PRINTLN " 1/2 A/B IRQ status, 4/8 stop,"
        PRINTLN " 10/20 A/B flag clear (hex)."
        PRINTLN " 40 B cascade, 80 mask (hex)."
cia_active_reset:
        PRINTLNC C_YELL, " Power-cycle drive before further use."
cia_active_wait:
        jsr key_wait
cia_active_exit:
        rts
cia_comm:
        jsr comm_fail
cia_wait:
        jsr select_return_wait
        bcs cia_selected
        rts
cia_selected:
        jsr draw_screen
        PRINTLNC C_WHITE, "1570/1571 CIA Timer Observation"
        PRINTLNC C_GREY, " R observes; other key exits"
        jsr key_wait
        jsr select_drive_key
        bcs cia_selected
        cmp #'R'
        bne :+
        jmp cia_diagnostic
:
        rts

; Commands are deliberately not interpreted: the confirmation is required for
; every command because even innocuous-looking DOS commands can alter media.
command_console:
        lda #0
        sta command_len
command_entry:
        jsr sel_present
        bne command_draw
        jsr draw_screen
        PRINTLNC C_WHITE, "Send DOS Command"
        jsr select_return_wait
        bcc :+
        jmp command_entry
:
        rts
command_draw:
        jsr draw_screen
        PRINTLNC C_WHITE, "Send DOS Command"
        PRINTLNC C_YELL, " Commands can change or erase a disk."
        PRINTLNC C_GREY, " Type command; RETURN sends; STOP exits"
        PRINTLN " DEL edits; SHIFT for symbols."
        PRINTLN " F3 then 8/9/0/1 types that digit."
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
        bne command_loop
        jmp command_exit
@literal:
        jmp @append
:
        jsr select_drive_key
        bcc :+
        jmp command_entry
:
        cmp #$03
        bne :+
        jmp command_exit
:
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
        PRINTLNC C_YELL, " Y sends; N edits; other key exits"
command_confirm:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jmp command_entry
:
        cmp #'N'
        bne :+
        jmp command_draw
:
        cmp #'Y'
        beq :+
        jmp command_exit
:
        jsr drv_open15
        bcs @comm
        SETPTR drv_src, command_buf
        lda command_len
        sta drv_len
        lda #0
        sta drv_len+1
        jsr drv_command
        bcs @comm
        lda #120
        jsr drv_wait_status
        bcs @comm
        jsr cache_status
        PRINTC C_WHITE, " DOS status: "
        jsr print_stat
        jsr vid_nl
        jmp @wait
@comm: jsr comm_fail
@wait:  jsr select_return_wait
        bcc command_exit
        jmp command_console
command_exit:
        rts

; ---------------------------------------------------------------------------
; Blank content area with fixed drive selector and status footer.
draw_screen:
        lda #0
        sta vid_top
        sta vid_rev
        COLOR C_GREY
        jsr vid_cls
        jsr draw_footer
        lda #1
        sta vid_top
        lda #0
        ldx #0
        jmp vid_goto

; Preserve content cursor and colors while updating the fixed footer.
draw_footer:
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
        lda #$80                ; Probe always has its background
        sta vid_rev
        PRINTC C_MID, " "
        PRINTC C_WHITE, "P"
        PRINTC C_MID, "robe "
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
        PRINTC C_RED, "No drive at selected unit."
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
        ldx drv_dev
        dex
        dex
        dex
        dex
        dex
        dex
        dex
        dex
        lda stoff,x
        tax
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
        lda drv_dev
        sec
        sbc #8
        tax
        lda stoff,x
        tax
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

bits:   .byte 1,2,4,8

; ---------------------------------------------------------------------------
; Probe devices 8-11 (retrying `tries` times if none answers).
; Keeps the selected device if it still answers, else picks the first found.
scan:
        lda #0
        sta prevfound
        sta stable
@again: lda #0
        sta scanbits
        sta idx
        lda #8
        sta tp
@d:     lda tp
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
        ldx #250
        jsr iec_delay_ms
        jmp @again
@done:  rts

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
        ldx drv_dev             ; absent: empty the slot
        dex
        dex
        dex
        dex
        dex
        dex
        dex
        dex
        lda stoff,x
        tax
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
; elapsed-time clock (CIA1 time-of-day) and a progress dot
tod_reset:
        lda #0
        sta $DC0F               ; TOD, not alarm, on writes
        sta $DC0B               ; hours (this latches the clock)
        sta $DC0A
        sta $DC09
        sta $DC08               ; tenths: starts it running
        rts

print_elapsed:
        lda $DC0B               ; reading hours latches the time
        lda $DC0A
        jsr vid_hex             ; minutes (BCD)
        lda #':'
        jsr vid_putc
        lda $DC09
        jsr vid_hex             ; seconds (BCD)
        lda $DC08               ; tenths: releases the latch
        rts

; called from long waits: one dot per call, as a sign of life
ui_tick:
        pha
        lda vid_col
        cmp #38
        bcs @r
        lda #'.'
        jsr vid_putc
@r:     pla
        rts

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
        jsr draw_screen
        PRINTLNC C_WHITE, "Baseline (No Disk)"
        lda #0
        sta nfail
        sta baseline_skipped
        sta baseline_dos
        sta baseline_dos_failed
        jsr tod_reset
        jsr sel_present
        bne @go
        jmp bl_wait
@go:
        ; 1. C64 side
        lda #0
        sta easy_ram_ok
        PRINTC C_GREY, " C64 RAM"
        jsr c64_ramtest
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
        PRINTLNC C_RED, "  A line is held low (cable/drive)."
        jmp @dos
@busok: jsr res_ok
        ; 2. drive answers; DOS status
@dos:   PRINTC C_GREY, " Drive DOS"
        jsr drv_open15
        bcs @commfail
        jsr drv_status
        bcs @commfail
        jsr cache_status
        lda drv_stat            ; "00", "73" (power-up) and "74" (no disk) are fine
        cmp #'0'
        bne :+
        lda drv_stat+1
        cmp #'0'
        beq @dosok
:       lda drv_stat
        cmp #'7'
        bne @dosbad
        lda drv_stat+1
        cmp #'3'
        beq @dosok
        cmp #'4'
        beq @dosok
@dosbad:
        lda #1
        sta baseline_dos_failed
        lda drv_stat
        sta baseline_dos
        beq :+
        lda drv_stat+1
        sta baseline_dos+1
:
        jsr res_fail
        jmp @showst
@dosok: jsr res_ok
        jmp @rom                ; the status is only shown on an error
@showst:
        PRINTC C_WHITE, "  "
        jsr print_stat
        jsr vid_nl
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
        lda baseline_dos_failed
        beq :+
        PRINTC C_RED, " Initial DOS status: "
        lda baseline_dos
        bne @dos_code
        PRINT "empty"
        jmp @dos_reported
@dos_code:
        jsr vid_putc
        lda baseline_dos+1
        beq @dos_reported
        jsr vid_putc
@dos_reported:
        jsr vid_nl
:
        PRINTC C_GREY, " Took "
        jsr print_elapsed
        jsr vid_nl
        lda nfail
        bne :+
        lda baseline_skipped
        beq @passed
        PRINTLNC C_YELL, " Checks OK; some skipped"
        jmp bl_wait
@passed:
        PRINTLNC C_GREEN, " Baseline passed"
        jmp bl_wait
:       PRINTC C_RED, " "
        lda nfail
        jsr vid_dec8
        PRINTLN " Check(s) failed"
bl_wait:
        jsr vid_nl
        jsr select_return_wait
        bcs bl_selected
        rts
bl_selected:
        jsr draw_screen
        PRINTLNC C_WHITE, "Baseline"
        PRINTLNC C_GREY, " B no disk needed  R disk required"
        PRINTLN " Any other key exits"
        jsr key_wait
        jsr select_drive_key
        bcs bl_selected
        cmp #'B'
        bne :+
        jmp run_baseline
:       cmp #'R'
        bne :+
        jsr easy_load_overlay
        jmp run_baseline_disk
:
        rts

.segment "OVERLAY"
; Tests that need a readable disk: DOS initialization, track 18 sector 0,
; head seeks and half-steps. Any failure counts, since the disk is expected.
run_baseline_disk:
        jsr draw_screen
        PRINTLNC C_WHITE, "Baseline (Disk Required)"
        lda #0
        sta nfail
        sta baseline_skipped
        sta baseline_dos_failed
        jsr tod_reset
        jsr sel_present
        bne :+
        jmp bl_wait
:
        PRINTC C_GREY, " Disk initialize"
        jsr sector_init
        bcc :+
        jsr res_fail
        jsr baseline_sector_error
        jmp bl_summary
:       jsr res_ok
        PRINTC C_GREY, " Read track 18 sector 0"
        lda #18
        sta track
        lda #0
        sta sector
        jsr sector_fetch
        bcc :+
        jsr res_fail
        jsr baseline_sector_error
        jmp bl_summary
:       lda sector_data+2       ; DOS format byte
        cmp #$41
        beq :+
        jsr res_fail
        PRINTLNC C_RED, " Not a 1541 format disk."
        jmp @seeks
:       jsr res_ok
@seeks:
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
baseline_sector_error:
        COLOR C_RED
        lda sector_state
        cmp #2
        bne :+
        PRINT " Read failed: job $"
        lda joberr
        jsr vid_hex
        jsr vid_nl
        lda joberr
        jmp print_job_media_hint
:       cmp #4
        bne :+
        PRINT " Disk initialization failed: "
        jsr print_stat
        jmp vid_nl
:       cmp #5
        bne :+
        jsr print_buffers_busy
        jmp vid_nl
:       jmp comm_fail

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
select_return_wait:
        jsr print_select_return
        jsr key_wait
        jmp select_drive_key
print_select_return:
        PRINTLNC 15, " Select drive or any other key"
        PRINT " to return to menu"
        rts
print_missing_drive:
        PRINT " No drive at selected unit."
        rts
print_buffers_busy:
        PRINT " Drive buffers in use; close files."
        rts

; A = DOS job result. These errors can also occur with damaged media or a drive fault.
print_job_media_hint:
        cmp #2
        beq @hint
        cmp #3
        beq @hint
        cmp #4
        beq @hint
        cmp #5
        beq @hint
        cmp #9
        beq @hint
        cmp #11
        beq @hint
        cmp #15
        bne @done
@hint:  PRINTLN " Check for a readable disk."
@done:  rts

print_stat:
        ldy #0
:       lda drv_stat,y
        beq @e
        jsr vid_putc
        iny
        bne :-
@e:     rts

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
        SETPTR run_src, pl_ramtest_a
        lda #<(pl_ramtest_a_end - pl_ramtest_a)
        sta run_len
        lda #>(pl_ramtest_a_end - pl_ramtest_a)
        sta run_len+1
        lda #<$0300
        sta run_addr
        lda #>$0300
        sta run_addr+1
        lda #3                  ; payload takes ~0.6 s
        sta run_wait
        lda #6
        sta run_nres
        jsr drv_run
        bcs @comm
        jsr ram_result
        bcs @bad
        SETPTR run_src, pl_ramtest_b
        lda #<(pl_ramtest_b_end - pl_ramtest_b)
        sta run_len
        lda #>(pl_ramtest_b_end - pl_ramtest_b)
        sta run_len+1
        lda #<$0500
        sta run_addr
        lda #>$0500
        sta run_addr+1
        jsr drv_run
        bcs @comm
        jsr ram_result
        bcs @bad
        jmp res_ok
@bad:   rts                     ; (already reported)
@comm:  jsr res_fail
        jmp comm_fail

; The C64 RAM test overwrites the overlay, so load it for every invocation.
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
        bne :+
        jmp ramtest_skip
:
        jsr easy_load_overlay
        SETPTR run_src, pl_viatest
        lda #<(pl_viatest_end - pl_viatest)
        sta run_len
        lda #>(pl_viatest_end - pl_viatest)
        sta run_len+1
        lda #<$0300
        sta run_addr
        lda #>$0300
        sta run_addr+1
        lda #1
        sta run_wait
        lda #4
        sta run_nres
        jsr drv_run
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
        jsr draw_screen
        PRINTLNC C_WHITE, "Head Exerciser"
        PRINTLNC C_GREY, " F1  Bump head"
        PRINTLN " F2  Motor pulse"
        PRINTLN " F3  Seek track 18 (needs disk)"
        PRINTLN " F4  Seek track 35 (needs disk)"
        PRINTLN " F5  Pulse LED"
        PRINTLN " F6  Half-step inward and return"
        PRINTLN " F7  Half-step outward and return"
        PRINTLN " K   Reverse knock (mechanical stress)"
        PRINTLN " M   Manual half-track stepping"
        jsr vid_nl
        PRINTLN " Any other key exits"
head_loop:
        jsr key_wait
        jsr select_drive_key
        bcc :+
        jsr draw_footer
        jmp head_loop
:
        pha
        jsr sel_present
        bne :+
        pla
        rts
:
        pla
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
        jsr head_mech
        jmp head_loop
:       cmp #$8B
        bne :+
        lda #1
        jsr head_mech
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
        jmp head_loop
:       cmp #'M'
        bne :+
        jsr easy_load_fileoverlay
        jsr head_manual
        jmp run_head_exerciser
:       rts

head_mech:
        sta mech_action
        lda #0
        sta mech_result
        COLOR C_GREY
        lda mech_action
        bne :+
        PRINT " Half-step outward and return"
        jmp @named
:       cmp #1
        bne :+
        PRINT " Half-step inward and return"
        jmp @named
:       PRINT " Motor pulse"
@named: jsr sector_check_buffers
        bcc @ready
        lda sector_state
        cmp #5
        beq :+
        jmp @comm
:
        jsr res_fail_text
        COLOR C_RED
        jsr print_buffers_busy
        jsr vid_nl
        lda #3
        sta mech_result
        sec
        rts
@ready:
        lda mech_action
        cmp #2
        bne :+
        jmp @param
:
        lda #18
        sta head_par
        lda #0
        sta head_par+1
        SETPTR drv_src, head_par
        lda #2
        sta drv_len
        lda #0
        sta drv_len+1
        sta drv_addr+1
        lda #$0E
        sta drv_addr
        jsr drv_write
        bcc :+
        jmp @comm
:
        lda #$B0
        ldx #4
        jsr drv_job
        bcc :+
        jmp @comm
:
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
        lda job_res
        cmp #2                  ; header not found
        beq @unreadable
        cmp #3                  ; sync not found
        beq @unreadable
        cmp #4                  ; data not found
        beq @unreadable
        cmp #5                  ; data checksum
        beq @unreadable
        cmp #9                  ; header checksum
        beq @unreadable
        cmp #11                 ; disk ID mismatch
        beq @unreadable
        cmp #15                 ; drive not ready
        beq @unreadable
        lda #4
        bne :+
@unreadable:
        lda #2
:       
        sta mech_result
        sec
        rts
@param: lda #<DRV_PARAM
        sta drv_addr
        lda #>DRV_PARAM
        sta drv_addr+1
        lda mech_action
        jsr drv_poke
        bcs @comm
        SETPTR run_src, pl_mech
        lda #<(pl_mech_end-pl_mech)
        sta run_len
        lda #>(pl_mech_end-pl_mech)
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
        PRINTC C_GREY, " LED on/off, 2 s each"
        jsr sector_check_buffers
        bcc @ready
        lda sector_state
        cmp #5
        beq :+
        jmp @err
:
        jsr res_fail_text
        COLOR C_RED
        jsr print_buffers_busy
        jsr vid_nl
        sec
        rts
@ready:
        SETPTR drv_src, pl_led
        lda #<(pl_led_end-pl_led)
        sta drv_len
        lda #>(pl_led_end-pl_led)
        sta drv_len+1
        lda #<DRV_CODE
        sta drv_addr
        lda #>DRV_CODE
        sta drv_addr+1
        jsr drv_write
        bcs @err
        lda #<DRV_CODE
        sta drv_addr
        lda #>DRV_CODE
        sta drv_addr+1
        jsr drv_exec
        bcs @err
        lda #18
        sta tries
@wait:  ldx #250
        jsr iec_delay_ms
        jsr ui_tick
        dec tries
        bne @wait
        lda #8
        jsr drv_wait_status
        bcs @err
        jsr cache_status
        jsr res_done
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
        SETPTR drv_src, head_par
        lda #2
        sta drv_len
        lda #0
        sta drv_len+1
        lda #$0E
        sta drv_addr
        lda #0
        sta drv_addr+1
        jsr drv_write
        bcc :+
        jsr res_fail
        jmp comm_fail
:       lda #$B0
        ldx #4
        jsr drv_job
bcc :+
        jsr res_fail
        jmp comm_fail
:
jsr head_job_result
lda job_res
cmp #1
beq :+
jsr print_job_media_hint
:
rts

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
        lda #<$1C00
        sta drv_addr
        lda #>$1C00
        sta drv_addr+1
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
        lda #<par
        sta drv_src
        lda #>par
        sta drv_src+1
        lda #2
        sta drv_len
        lda #0
        sta drv_len+1
        lda #<DRV_PARAM
        sta drv_addr
        lda #>DRV_PARAM
        sta drv_addr+1
        jsr drv_write
        bcc :+
        rts
:       SETPTR run_src, pl_romcrc
        lda #<(pl_romcrc_end - pl_romcrc)
        sta run_len
        lda #>(pl_romcrc_end - pl_romcrc)
        sta run_len+1
        lda #<DRV_CODE
        sta run_addr
        lda #>DRV_CODE
        sta run_addr+1
        lda #3                  ; payload takes ~0.55 s
        sta run_wait
        lda #16
        sta run_nres
        jsr drv_run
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
        bne :+
        jmp @upper_ok
:       jsr res_fail
        PRINTLNC C_RED, "  ROM does not match any known image"
        PRINTC C_GREY, "  Closest: "
        COLOR C_WHITE
        jsr print_rom_name
        jsr vid_nl
        PRINTC C_GREY, "  Blocks OK: "
        lda best_cnt
        jsr vid_dec8
        PRINT "/8   map "
        jsr print_map
        jsr vid_nl
        PRINTLNC C_GREY, "  (2K blocks from $C000; # = differs)"
        PRINTLN "  Few bad = damaged ROM; all bad ="
        PRINTLN "  other version / JiffyDOS / clone."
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
        PRINTC C_GREY, "  Blocks OK: "
        lda best_cnt
        jsr vid_dec8
        PRINT "/8   map "
        jsr print_map
        jsr vid_nl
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
pl_ciamon:
        .incbin "../build/ciamon.bin"
pl_ciamon_end:
pl_mech:
        .incbin "../build/mech.bin"
pl_mech_end:
