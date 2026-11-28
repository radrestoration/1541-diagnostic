; c64test.s -- C64 RAM test (destructive) of the memory this program does not
; use: $0800-$7FFF and $C000-$CFFF. Three passes over each range: all $55, all
; $AA, then a value derived from the address (catches aliasing between pages).
; (Zero page, stack, $0200-$03FF and the screen hold the running program and
; are not touched; a fault there would stop this cartridge from running at all.)
.import ui_tick
.export c64_ramtest
.exportzp ram_adr, ram_got, ram_exp

.segment "ZEROPAGE"
rp:       .res 2
rstart:   .res 1
rend:     .res 1
rpass:    .res 1
rmask:    .res 1
rconst:   .res 1
ram_adr:  .res 2
ram_got:  .res 1
ram_exp:  .res 1

.segment "CODE"

; C=0 pass, C=1 fail (ram_adr/ram_got/ram_exp describe the first failure)
c64_ramtest:
        lda #0
        sta rpass
@pass:  ldx rpass
        lda @mask,x
        sta rmask
        lda @const,x
        sta rconst
        lda #$08
        ldx #$80
        jsr range
        bcs @bad
        jsr ui_tick
        lda #$C0
        ldx #$D0
        jsr range
        bcs @bad
        jsr ui_tick
        inc rpass
        lda rpass
        cmp #3
        bne @pass
        clc
@bad:   rts
@mask:  .byte $00,$00,$FF
@const: .byte $55,$AA,$00

; fill [A, X) pages then verify
range:  sta rstart
        stx rend
        sta rp+1
        lda #0
        sta rp
@fp:    ldy #0
@fb:    tya
        eor rp+1
        and rmask
        eor rconst
        sta (rp),y
        iny
        bne @fb
        inc rp+1
        lda rp+1
        cmp rend
        bne @fp
        lda rstart
        sta rp+1
@vp:    ldy #0
@vb:    tya
        eor rp+1
        and rmask
        eor rconst
        cmp (rp),y
        bne @fail
        iny
        bne @vb
        inc rp+1
        lda rp+1
        cmp rend
        bne @vp
        clc
        rts
@fail:  sta ram_exp
        lda (rp),y
        sta ram_got
        sty ram_adr
        lda rp+1
        sta ram_adr+1
        sec
        rts
