; Text output through vid_pstr, which prints the string that follows the call.
; Inside the string, ASCII 10 moves to the next line and a byte of $80+n sets the
; colour to n, so a coloured line is one call.
;   PRINT "text"          PRINTLN "text"        (adds a newline)
;   PRINTC c, "text"      PRINTLNC c, "text"    (set colour c first)
;   PRINTLN2 / PRINTLNC2  end with a blank line (two newlines)
.macro PRINT s
        jsr vid_pstr
        .asciiz s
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
.macro PRINTLNC c, s
        jsr vid_pstr
        .byte $80+c, s, 10, 0
.endmacro
.macro PRINTLNC2 c, s
        jsr vid_pstr
        .byte $80+c, s, 10, 10, 0
.endmacro
.macro COLOR c
        lda #c
        sta vid_color
.endmacro
