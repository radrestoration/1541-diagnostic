; Process validated, timestamped sector headers from one standard track.
; An interval is a candidate, not proof of exactly one revolution: missed
; observations across multiple revolutions can still produce a full set.
; rpm_rev_count is 1..21 and must not change before rpm_rev_reset.
; rpm_rev_time is a monotonically increasing 24-bit cycle timestamp modulo
; 2^24. Callers must reject an anchor-to-header interval of >= 2^24 cycles;
; a modulo timestamp cannot distinguish it from a shorter interval.
; A = sector number. rpm_rev_feed returns A:
; 0 collecting, 1 candidate, 2 incomplete set, 3 duplicate sector,
; 4 invalid sector/count, 5 zero elapsed time.
; On 1, rpm_period contains the candidate interval. On 2, 3 or 5 the current
; header starts a new attempt; on 4 the tracker is cleared.
.importzp rpm_period
.export rpm_rev_reset, rpm_rev_feed
.exportzp rpm_rev_count, rpm_rev_time

.segment "ZEROPAGE"
rpm_rev_count: .res 1
rpm_rev_time:  .res 3
anchor_time:   .res 3
anchor_sector: .res 1
seen_count:    .res 1
seen:          .res 3
sector_in:     .res 1
mask:          .res 1
byte_index:    .res 1
result:        .res 1

.segment "CODE"
rpm_rev_reset:
        lda #0
        sta seen_count
        sta seen
        sta seen+1
        sta seen+2
        rts

rpm_rev_feed:
        cld
        sta sector_in
        lda rpm_rev_count
        beq invalid
        cmp #22
        bcs invalid
        lda sector_in
        cmp rpm_rev_count
        bcs invalid
        lda seen_count
        beq start
        lda sector_in
        cmp anchor_sector
        bne other
        lda seen_count
        cmp rpm_rev_count
        beq complete
        lda #2
        jmp restart
other:
        jsr sector_mask
        ldx byte_index
        lda seen,x
        and mask
        beq add_seen
        lda #3
        jmp restart
add_seen:
        lda seen,x
        ora mask
        sta seen,x
        inc seen_count
        lda #0
        rts
complete:
        sec
        lda rpm_rev_time
        sbc anchor_time
        sta rpm_period
        lda rpm_rev_time+1
        sbc anchor_time+1
        sta rpm_period+1
        lda rpm_rev_time+2
        sbc anchor_time+2
        sta rpm_period+2
        ora rpm_period+1
        ora rpm_period
        bne :+
        lda #5
        jmp restart
:
        lda #1
        jmp restart
invalid:
        jsr rpm_rev_reset
        lda #4
        rts
start:  lda #0
restart:
        sta result
        jsr rpm_rev_reset
        lda rpm_rev_time
        sta anchor_time
        lda rpm_rev_time+1
        sta anchor_time+1
        lda rpm_rev_time+2
        sta anchor_time+2
        lda sector_in
        sta anchor_sector
        jsr sector_mask
        ldx byte_index
        lda mask
        sta seen,x
        lda #1
        sta seen_count
        lda result
        rts
sector_mask:
        lda sector_in
        and #7
        tax
        lda bits,x
        sta mask
        lda sector_in
        lsr
        lsr
        lsr
        sta byte_index
        rts
bits:   .byte 1,2,4,8,16,32,64,128
