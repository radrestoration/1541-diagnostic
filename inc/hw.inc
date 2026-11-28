; C64 hardware registers used directly (the KERNAL is never called)
CIA1_PRA = $DC00
CIA1_PRB = $DC01
CIA1_DDRA = $DC02
CIA1_DDRB = $DC03
CIA1_TBL = $DC06
CIA1_TBH = $DC07
CIA1_ICR = $DC0D
CIA1_CRA = $DC0E
CIA1_CRB = $DC0F
CIA2_PRA = $DD00
CIA2_DDRA = $DD02
CIA2_ICR = $DD0D
VIC_BORDER = $D020
VIC_BG = $D021
VIC_D018 = $D018
VIC_D011 = $D011
VIC_D016 = $D016
SCREEN = $0400
COLORRAM = $D800

; IEC output bits in CIA2 port A (writing 1 pulls the line LOW)
IEC_ATN = $08
IEC_CLK = $10
IEC_DAT = $20
; IEC input bits (1 = line high/released)
IEC_CLK_IN = $40
IEC_DAT_IN = $80
