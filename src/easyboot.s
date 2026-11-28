; EasyFlash resets in Ultimax mode with bank 0 ROMH at $E000-$FFFF.
; Switch modes from the stack page, which remains visible in both modes.
.segment "BOOT"
boot:
        sei
        cld
        ldx #trampoline_end-trampoline-1
@copy:  lda trampoline,x
        sta $0100,x
        dex
        bpl @copy
        jmp $0100
trampoline:
        lda #7
        sta $DE02
        jmp ($8000)
trampoline_end:
nmi:    rti
        .res $22-(*-boot), $FF
        .word nmi, boot, nmi
