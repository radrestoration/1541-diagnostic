; unpack.inc -- unpacker for the format written by rad-tools pack/lzrep.py (described there).
; Set up_src and up_dst, then jsr unpack. Runs from ROM or RAM; no self-modification.
up_src   = $F6                  ; zero page the program does not use
up_dst   = $F8
up_off   = $FA                  ; offset-1
up_from  = $FC
up_len   = $FE
up_bits  = $F5

unpack: ldy #0
        lda #$80                ; no bits buffered (the marker bit)
        sta up_bits
@literals:
        jsr number
:       jsr getbyte
        jsr put
        bne :-
        jsr getbit
        bcs @new
        jsr number              ; same offset again
        bne @copy               ; (always: number leaves Z clear)
@new:   jsr number
        ldx up_len
        bmi @done               ; 128 ends the stream
        dex                     ; offset-1 = (hi-1)*128 + byte/2
        txa
        lsr
        sta up_off+1
        jsr getbyte
        ror                     ; C = the length's first bit
        sta up_off
        jsr numberc
        inc up_len              ; sent as length-1
        bne @copy
        inc up_len+1
@copy:  clc                     ; from = dst - (offset-1) - 1
        lda up_dst
        sbc up_off
        sta up_from
        lda up_dst+1
        sbc up_off+1
        sta up_from+1
:       lda (up_from),y
        inc up_from
        bne :+
        inc up_from+1
:       jsr put
        bne :--
        jsr getbit
        bcs @new
        bcc @literals
@done:  rts

; Store A and count down up_len; Z=1 when it reaches zero.
put:    sta (up_dst),y
        inc up_dst
        bne :+
        inc up_dst+1
:       lda up_len
        bne :+
        dec up_len+1
:       dec up_len
        bne :+
        lda up_len+1
:       rts

; up_len = next number (Elias gamma, interleaved). Returns with Z clear.
; numberc: the first "more" bit is already in C.
number: jsr getbit
numberc:
        ldx #1
        stx up_len
        dex
        stx up_len+1
:       bcc :+
        jsr getbit
        rol up_len
        rol up_len+1
        jsr getbit
        jmp :-
:       ldx #1
        rts

; C = next bit
getbit: asl up_bits
        bne :+
        jsr getbyte             ; keeps carry: the marker goes in at the bottom
        rol
        sta up_bits
:       rts

getbyte:
        lda (up_src),y
        inc up_src
        bne :+
        inc up_src+1
:       rts
