; Text output through vid_pstr, which prints the string that follows the call.
; Inside the string, ASCII 10 moves to the next line and a byte of $80+n sets the
; colour to n ($90+n: reverse video as well), so a coloured line is one call.
;   PRINT "text"          PRINTLN "text"        (adds a newline)
;   PRINTC c, "text"      PRINTLNC c, "text"    (set colour c first)
;   PRINTLN2 / PRINTLNC2  end with a blank line (two newlines)
;   PAGE "title"          new page (draw_screen) with a white title line
; A byte X_STOPS in a string prints that common phrase; strings with one
; need braces, e.g. PRINT {" ", X_STOPS}.
.macro PRINT s
        jsr vid_pstr
        .byte s, 0
.endmacro
.macro PRINTLN s
        jsr vid_pstr
        .byte s, 10, 0
.endmacro
.macro PRINTLN2 s
        jsr vid_pstr
        .byte s, 10, 10, 0
.endmacro
.macro PRINTC c, s
        jsr vid_pstr
        .byte $80+c, s, 0
.endmacro
.macro PRINTC2 c, s            ; reverse video
        jsr vid_pstr
        .byte $90+c, s, 0
.endmacro
.macro PRINTLNC c, s
        jsr vid_pstr
        .byte $80+c, s, 10, 0
.endmacro
.macro PRINTLNC2 c, s
        jsr vid_pstr
        .byte $80+c, s, 10, 10, 0
.endmacro
.macro PAGE s
        jsr page_title
        .byte s, 10, 0
.endmacro
X_STOPS = 1                     ; "Any key stops"
.macro COLOR c
        lda #c
        sta vid_color
.endmacro

; Colours used by the pages (C64 palette numbers), chosen for a blue background
C_WHITE  = 1
C_RED    = 10                   ; light red
C_CYAN   = 3
C_GREEN  = 13                   ; light green
C_YELL   = 7
C_DARK   = 14                   ; light blue: an absent drive's box
C_MID    = 15                   ; light grey
C_LGREEN = 13
C_GREY   = 15

; Store the address lbl in the two-byte pointer zp.
.macro SETPTR zp, lbl
        lda #<lbl
        sta zp
        lda #>lbl
        sta zp+1
.endmacro
