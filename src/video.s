; video.s -- 40x25 text screen, direct to screen RAM (no KERNAL).
; Lower-case character set. Text is ASCII; converted to screen codes here.
.include "../inc/hw.inc"

.export vid_init, vid_cls, vid_putc, vid_pstr, vid_bol, vid_hex, vid_nl, vid_goto, vid_clrline
.export vid_dec8, vid_dot, vid_undot, vid_spin, vid_charset, vid_charset_rom, spin_bs
.exportzp vid_row, vid_col, vid_color, vid_top, vid_rev

.segment "ZEROPAGE"
vid_row:   .res 1
vid_col:   .res 1
vid_color: .res 1
vid_top:   .res 1       ; first scrolling row
vid_rev:   .res 1       ; $80 = print in reverse video, 0 = normal
p1:        .res 2
sp:        .res 2       ; scroll src
dp:        .res 2       ; scroll dst
tmp:       .res 1
tmp2:      .res 1
dot_n:     .res 1       ; progress dots on screen, 0 = none
dot_row:   .res 1
dot_col:   .res 1
tmp3:      .res 1
spin_i:    .res 1       ; spinner frame
spin_bs:   .res 1       ; the fourth frame: a backslash, or a star on the ROM character set

.segment "CODE"

vid_init:
        jsr vid_charset
        lda #$1B                ; text mode, 25 rows, display on
        sta VIC_D011
        lda #$C8                ; 40 columns (bit3), no multicolour, no scroll
        sta VIC_D016
        lda #0                  ; black border round a blue screen
        sta VIC_BORDER
        lda #6
        sta VIC_BG
        lda #1
        sta vid_color
        lda #0
        sta vid_top
        sta vid_rev
        ; fall through
vid_cls:
        lda #0
        sta dot_n
        lda #<SCREEN
        sta dp
        lda #>SCREEN
        sta dp+1
        lda #<COLORRAM
        sta sp
        lda #>COLORRAM
        sta sp+1
        ldx #4                  ; 4 pages cover 1000 bytes (+24 spare)
        ldy #0
@l:     lda #$20
        sta (dp),y
        lda vid_color
        sta (sp),y
        iny
        bne @l
        inc dp+1
        inc sp+1
        dex
        bne @l
        lda #0
        sta vid_row
        sta vid_col
        rts

; A=col X=row. Rows 0-21 are the page's own and sit one below the banner on row 0;
; rows 22-24 (prompt, drive line, status) are the screen's.
vid_goto:
        sta vid_col
        cpx #22
        bcs :+
        inx
:       stx vid_row
        rts

; dp -> screen address of (vid_row, 0), sp -> colour RAM address
calc_addr:
        ldx vid_row
        lda rowlo,x
        sta dp
        sta sp
        lda rowhi,x
        sta dp+1
        clc
        adc #>(COLORRAM-SCREEN)
        sta sp+1
        rts

rowlo:  .repeat 25, i
        .byte <(SCREEN + i*40)
        .endrepeat
rowhi:  .repeat 25, i
        .byte >(SCREEN + i*40)
        .endrepeat

; clear the current line from the cursor column
vid_clrline:
        jsr calc_addr
        ldy vid_col
@l:     lda #$20
        sta (dp),y
        lda vid_color
        sta (sp),y
        iny
        cpy #40
        bne @l
        rts

vid_nl:
        jsr undot
        lda #0
        sta vid_col
        inc vid_row
        lda vid_row
        cmp #23
        bcc @ok
        jsr scroll
        lda #22
        sta vid_row
@ok:    rts

; Scroll the content area, leaving rows 23 and 24 untouched.
scroll:
        lda p1
        pha
        lda p1+1
        pha
        lda vid_row
        pha
        lda vid_top
        sta vid_row
@r:     jsr calc_addr           ; dp,sp = row
        lda dp
        clc
        adc #40
        sta p1
        lda dp+1
        adc #0
        sta p1+1
        ldy #0
@c:     lda (p1),y
        sta (dp),y
        iny
        cpy #40
        bne @c
        ; colour RAM
        lda sp
        clc
        adc #40
        sta p1
        lda sp+1
        adc #0
        sta p1+1
        ldy #0
@k:     lda (p1),y
        sta (sp),y
        iny
        cpy #40
        bne @k
        inc vid_row
        lda vid_row
        cmp #22
        bne @r
        lda #0
        sta vid_col
        jsr vid_clrline
        pla
        sta vid_row
        pla
        sta p1+1
        pla
        sta p1
        rts

; One progress dot at the cursor, never in the last two columns. Dots are
; temporary: the next character or newline erases them. Preserves A.
vid_dot:
        pha
        lda vid_col
        cmp #38
        bcs @r
        lda dot_n
        beq @first
        clc
        adc dot_col
        cmp vid_col
        bne @moved
        lda dot_row
        cmp vid_row
        beq @put
@moved: jsr undot
@first: lda vid_col
        sta dot_col
        lda vid_row
        sta dot_row
@put:   lda dot_n
        pha
        lda #0
        sta dot_n               ; so this dot does not erase the others
        lda #'.'
        jsr vid_putc
        pla
        clc
        adc #1
        sta dot_n
@r:     pla
        rts

; The lower-case character set is copied to RAM at $3800 so that screen code $5C (the pound
; sign) can become a backslash, which the ROM set does not have; the spinner needs it. Char ROM
; is only visible with I/O off ($01 = $33). The C64 RAM test overwrites $3800, so it runs on
; the ROM set (vid_charset_rom) and the RAM set is rebuilt afterwards. Preserves nothing.
vid_charset:
.ifdef ROM16
        lda $01                 ; the boot stub has set the port up already
        pha
.else
        lda #$37                ; the cartridge starts with the port direction register at 0, where
        sta $01                 ; writes to $01 do nothing: set the latch, then the outputs
        lda #$2F
        sta $00
.endif
        lda #$33
        sta $01
        ldx #0
@cp:    lda $D800,x
        sta $3800,x
        lda $D900,x
        sta $3900,x
        lda $DA00,x
        sta $3A00,x
        lda $DB00,x
        sta $3B00,x
        lda $DC00,x
        sta $3C00,x
        lda $DD00,x
        sta $3D00,x
        lda $DE00,x
        sta $3E00,x
        lda $DF00,x
        sta $3F00,x
        inx
        bne @cp
.ifdef ROM16
        pla
.else
        lda #$37
.endif
        sta $01
        ldx #7
@bs:    lda backslash,x
        sta $3800+$5C*8,x
        eor #$FF                ; the reversed twin
        sta $3800+$DC*8,x
        dex
        bpl @bs
        lda #$5C
        sta spin_bs
        lda #$1E                ; screen at $0400, characters at $3800
        sta VIC_D018
        rts

; Back to the ROM character set (no backslash: the spinner shows a star instead).
vid_charset_rom:
        lda #$17                ; screen at $0400, lower-case chars
        sta VIC_D018
        lda #$2A
        sta spin_bs
        rts

; A spinner in the cell after the one at the cursor (the cursor does not move; a gap of one
; keeps it off the text): each call shows the next
; of | / - \ going round. Like the dots it is erased by whatever is printed
; next. Preserves A, X, Y.
vid_spin:
        pha
        jsr undot
        txa
        pha
        tya
        pha
        lda vid_col             ; one cell on from the cursor, so there is a space after the text
        beq :+
        cmp #39
        bcs :+
        adc #1                  ; (carry is clear)
:       sta dot_col
        lda vid_row
        sta dot_row
        lda #1
        sta dot_n
        jsr calc_addr
        ldx spin_i
        inx
        txa
        and #3
        sta spin_i
        tax
        ldy dot_col
        lda spin_glyph,x
        cpx #3
        bne :+
        lda spin_bs
:       sta (dp),y
        lda vid_color
        sta (sp),y
        pla
        tay
        pla
        tax
        pla
        rts
spin_glyph: .byte $5D, $2F, $2D, $5C    ; | / - \ (the backslash is the patched code $5C)
backslash:  .byte $00, $40, $20, $10, $08, $04, $02, $00

; Blank the progress dots; the cursor goes back if it is still just after them.
; Preserves A, X, Y.
vid_undot:
undot:
        pha
        lda dot_n
        beq @r
        txa
        pha
        tya
        pha
        lda vid_row
        pha
        cmp dot_row
        bne @blank
        lda dot_col
        clc
        adc dot_n
        cmp vid_col
        bne @blank
        lda dot_col
        sta vid_col
@blank: lda dot_row
        sta vid_row
        jsr calc_addr
        ldy dot_col
        lda #$20
@l:     sta (dp),y
        iny
        dec dot_n
        bne @l
        pla
        sta vid_row
        pla
        tay
        pla
        tax
@r:     pla
        rts

; print one ASCII char in A; $0D = newline. Preserves X,Y.
vid_putc:
        jsr undot
        sta tmp
        txa
        pha
        tya
        pha
        lda tmp
        cmp #$0D
        beq @nl
        cmp #$61
        bcc :+
        cmp #$7B
        bcs :+
        sbc #$5F                ; 'a'..'z' -> 1..26 (carry is clear here: A-$5F-1)
        jmp @put
:       cmp #$40
        bne @put
        lda #0
@put:   sta tmp
        jsr calc_addr
        ldy vid_col
        lda tmp
        ora vid_rev
        sta (dp),y
        lda vid_color
        sta (sp),y
        inc vid_col
        lda vid_col
        cmp #40
        bcc @done
        jsr vid_nl
        jmp @done
@nl:    jsr vid_nl
@done:  pla
        tay
        pla
        tax
        rts

; print the zero-terminated string following the JSR
; Newline unless the cursor is already at the start of a line.
vid_bol:
        lda vid_col
        beq :+
        jmp vid_nl
:       rts

vid_pstr:
        pla
        sta p1
        pla
        sta p1+1
        jsr pstr
        lda p1+1
        pha
        lda p1
        pha
        rts

; Print the string after p1 up to its zero; p1 is left on the zero.
pstr:
@l:     inc p1
        bne :+
        inc p1+1
:       ldy #0
        lda (p1),y
        beq @end
        bmi @col
        cmp #10
        beq @nl
        cmp #PHRASES+1
        bcs @put
        tax                     ; a common phrase: print it, then carry on
        lda p1+1
        pha
        lda p1
        pha
        lda phrase_lo-1,x
        sta p1
        lda phrase_hi-1,x
        sta p1+1
        jsr pstr
        pla
        sta p1
        pla
        sta p1+1
        jmp @l
@nl:    jsr vid_nl
        jmp @l
@col:   pha                     ; $80+c sets colour c; $90+c adds reverse video
        and #$0F
        sta vid_color
        pla
        and #$10
        asl
        asl
        asl
        sta vid_rev
        jmp @l
@put:   jsr vid_putc
        jmp @l
@end:   rts

; Phrases used in many prompts (codes X_EXITS... in print.inc). Each address is
; one before its text because pstr advances first.
ph_stops: .byte "Any key stops", 0
phrase_lo: .byte <(ph_stops-1)
phrase_hi: .byte >(ph_stops-1)
PHRASES = phrase_hi-phrase_lo

vid_hex:
        pha
        lsr
        lsr
        lsr
        lsr
        jsr @nib
        pla
        and #$0F
@nib:   cmp #10
        bcc :+
        adc #6                  ; carry set: +7 -> 'A'..
:       adc #$30
        jmp vid_putc

; print A as decimal 0-255, no leading zeros. Preserves X and Y.
vid_dec8:
        sta tmp3
        txa
        pha
        tya
        pha
        lda tmp3
        ldx #0
        stx tmp2                ; "printed a digit" flag
        ldy #'0'-1
@h:     iny
        sec
        sbc #100
        bcs @h
        adc #100
        pha
        cpy #'0'
        beq @t
        tya
        jsr vid_putc
        inc tmp2
@t:     pla
        ldy #'0'-1
@u:     iny
        sec
        sbc #10
        bcs @u
        adc #10
        pha
        cpy #'0'
        bne @pt
        lda tmp2
        beq @o
@pt:    tya
        jsr vid_putc
@o:     pla
        ora #'0'
        jsr vid_putc
        pla
        tay
        pla
        tax
        rts
