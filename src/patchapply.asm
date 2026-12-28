; =====================================================================
;  PATCHAPPLY  -  ORIGINAL + PATCH -> new MODIFIED file   (ACME)
;  Copyright (C) 2026 PRD LABS
;
;  This program is free software: you can redistribute it and/or modify
;  it under the terms of the GNU General Public License as published by
;  the Free Software Foundation, either version 3 of the License, or
;  (at your option) any later version.
;
;  This program is distributed in the hope that it will be useful,
;  but WITHOUT ANY WARRANTY; without even the implied warranty of
;  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;  GNU General Public License for more details.
;
;  You should have received a copy of the GNU General Public License
;  along with this program.  If not, see <https://www.gnu.org/licenses/>.
;
;  SPDX-License-Identifier: GPL-3.0-or-later
;  See patchgen.asm for the patch format.
;
;  No REU needed.  As much of the original as fits is held in the REU
;  (if present) or C64 RAM ($2000-$CFFF, 44K).  Anything beyond that is
;  read from disk on demand: reading forward just skips bytes, reading
;  backward (a block move whose source lies behind the read point)
;  reopens the original and skips forward from the start.
; =====================================================================

!source "common.asm"

RAMBASE  = $20                  ; RAM cache $2000-$CFFF (44K)
ESC      = $80

; zero page ($40-$8F)
aP      = $40                   ; 3  output position (cursor)
tgt     = $43                   ; 4  value read from patch
cS      = $47                   ; 3  move source
cL      = $4A                   ; 2  move length
CL      = $4C                   ; 3  bytes of original held in memory
ecnt    = $4F
oq      = $50                   ; 3  offset wanted by orig_at
os_pos  = $53                   ; 3  offset of next byte from disk stream
pbv     = $56                   ; 1 = pbb holds the stream's next byte
pbb     = $57
partial = $58                   ; 1 = original only partly in memory
nrew    = $59                   ; 2  number of rewinds

; ---------------------------------------------------------------------
; main
;   PATCHAPPLY main flow: asks for the three file names, opens the
;   files (the output is created as a new file), holds as much of the
;   original as fits in REU or RAM (the rest is read from disk when
;   needed), then decodes the patch record by record. At the end
;   record it copies the unchanged tail, closes the output and checks
;   both the original and the result against the lengths and
;   checksums in the patch.
;
;   In:      JMPed to from entry.
;   Out:     Never returns: ends at cleanup.
;   Notes:   An unknown record type aborts with BAD PATCH DATA.
!zone main
main
        jsr pinl
        !text 147,142,28,"P",30,"R",154,"D",5," LABS",155,"  PATCHAPPLY 1.2  (C) 2026",5,13,13,0
        jsr init_io
        jsr pinl
        !text "ORIGINAL FILE: ",0
        ldx #0
        jsr getname
        jsr pinl
        !text "PATCH FILE:    ",0
        ldx #1
        jsr getname
        jsr pinl
        !text "OUTPUT FILE:   ",0
        ldx #2
        jsr getname

        lda #LFN_IN0
        ldx #0
        ldy #0
        jsr open_file
        lda #LFN_IN1
        ldx #1
        ldy #0
        jsr open_file
        lda #LFN_OUT            ; new file; fails if the name exists
        ldx #2
        ldy #2                  ; ",P,W"
        jsr open_file
        ldx #0
        jsr rd_reset
        ldx #1
        jsr rd_reset
        jsr wr_reset
        lda #0
        sta pbv
        sta nrew
        sta nrew+1

        ; ---- hold as much of the original as fits in REU or RAM
        jsr pinl
        !text 13,"LOADING ORIGINAL",0
        lda #0
        sta ld_rd
        lda reu_banks
        beq .ram
        ldx #0
        lda #0
        tay
        jsr st_reu
        jmp .ld
.ram    ldx #0
        lda #RAMBASE
        jsr st_ram
.ld     ldx #0
        jsr store_load
        bcs .part
        lda #0                  ; whole file in memory
        sta partial
        lda rd_l0
        sta CL
        lda rd_l1
        sta CL+1
        lda rd_l2
        sta CL+2
        lda #LFN_IN0
        jsr CLOSE
        jsr pinl
        !text 13,"ORIGINAL IN ",0
        ldx #0
        jsr prwhere
        jmp .go
.part   lda #1                  ; memory full: keep the file open and
        sta partial             ; read the rest from disk when needed
        sec                     ; CL = bytes read - 1  (one byte was read
        lda rd_l0               ; to find out there was more)
        sbc #1
        sta CL
        sta os_pos
        lda rd_l1
        sbc #0
        sta CL+1
        sta os_pos+1
        lda rd_l2
        sbc #0
        sta CL+2
        sta os_pos+2
        lda ld_first            ; that byte is the stream's next byte
        sta pbb
        lda #1
        sta pbv
        jsr pinl
        !text 13,"FIRST ",0
        lda CL
        sta num
        lda CL+1
        sta num+1
        lda CL+2
        sta num+2
        jsr prdec
        jsr pinl
        !text " BYTES IN ",0
        ldx #0
        jsr prwhere
        jsr pinl
        !text ", REST FROM DISK",0

.go     lda #0
        sta aP
        sta aP+1
        sta aP+2
        jsr pinl
        !text 13,"PATCHING",0

; ---------------------------------------------------------------------
.loop   jsr getp
        cmp #ESC
        beq .esc
        jsr out_byte
        jmp .loop
.esc    jsr getp
        cmp #ESC
        bne .n80
        jsr out_byte            ; literal $80
        jmp .loop
.n80    cmp #$08
        bne .n8
        ldy #1
        jsr readtgt
        jsr fill_to
        jmp .loop
.n8     cmp #$10
        bne .n16
        ldy #2
        jsr readtgt
        jsr fill_to
        jmp .loop
.n16    cmp #$20
        bne .n32
        ldy #4
        jsr readtgt
        jsr fill_to
        jmp .loop
.n32    cmp #$40
        bne .nmv
        jsr do_move
        jmp .loop
.nmv    cmp #$FF
        beq .end
        jmp badpatch

; ---- end record
.end    ldy #0
.er     sty ecnt
        jsr getp
        ldy ecnt
        sta EREC,y
        iny
        cpy #12
        bne .er
        ldx #3
.et     lda EREC,x
        sta tgt,x
        dex
        bpl .et
        jsr fill_to             ; copy the unchanged tail
        lda partial
        beq .cl
.dr     ldx #0                  ; read the rest of the original so its
        jsr rd_byte             ; length and checksum can be verified
        bcc .dr
.cl     jsr close_out

        jsr pinl
        !text 13,13,"OUTPUT:    ",0
        lda wr_l0
        sta num
        lda wr_l1
        sta num+1
        lda wr_l2
        sta num+2
        jsr prnum_bytes
        lda nrew
        ora nrew+1
        beq .nr
        jsr pinl
        !text "REWINDS:   ",0
        lda nrew
        sta num
        lda nrew+1
        sta num+1
        lda #0
        sta num+2
        jsr prdec
        lda #13
        jsr CHROUT
        ; verify original
.nr     jsr pinl
        !text "ORIGINAL:  ",0
        lda EREC+4
        cmp rd_l0
        bne .obad
        lda EREC+5
        cmp rd_l1
        bne .obad
        lda EREC+6
        cmp rd_l2
        bne .obad
        lda EREC+7
        bne .obad
        lda EREC+10
        cmp rd_sl
        bne .obad
        lda EREC+11
        cmp rd_sh
        bne .obad
        jsr pinl
        !text "MATCHES PATCH",13,0
        jmp .vo
.obad   jsr pinl
        !text "*** NOT THE FILE THIS PATCH WAS MADE FOR",13,0
.vo     jsr pinl
        !text "RESULT:    ",0
        lda EREC+0
        cmp wr_l0
        bne .rbad
        lda EREC+1
        cmp wr_l1
        bne .rbad
        lda EREC+2
        cmp wr_l2
        bne .rbad
        lda EREC+8
        cmp wr_sl
        bne .rbad
        lda EREC+9
        cmp wr_sh
        bne .rbad
        jsr pinl
        !text "VERIFIED OK",13,"DONE.",13,0
        jmp cleanup
.rbad   jsr pinl
        !text "*** CHECKSUM MISMATCH - OUTPUT IS BAD",13,0
        jmp cleanup

; ---------------------------------------------------------------------
; getp
;   Returns the next byte of the patch file.
;
;   Out:     A = byte; X = 1.
;   Changes: A, X, Y, rptr.
;   Notes:   Aborts with PATCH FILE IS TRUNCATED if the patch ends.
!zone getp
getp
        ldx #1
        jsr rd_byte
        bcs .t
        rts
.t      jsr fatal
        !text "PATCH FILE IS TRUNCATED",0

; ---------------------------------------------------------------------
; badpatch
;   Aborts with BAD PATCH DATA.
;
;   In:      JMP here (it never returns).
badpatch
        jsr fatal
        !text "BAD PATCH DATA",0

; ---------------------------------------------------------------------
; readtgt
;   Reads a little-endian number of 1 to 4 bytes from the patch.
;
;   In:      Y = number of bytes.
;   Out:     tgt (4 bytes) = the number; bytes not read are 0.
;   Changes: A, X, Y, ecnt, tmp3.
;   Notes:   Aborts if the patch ends early (via getp).
readtgt
        sty ecnt
        lda #0
        sta tgt
        sta tgt+1
        sta tgt+2
        sta tgt+3
        ldy #0
.l      sty tmp3
        jsr getp
        ldy tmp3
        sta tgt,y
        iny
        cpy ecnt
        bne .l
        rts

; ---------------------------------------------------------------------
; out_byte
;   Writes one byte to the output file and advances the output cursor
;   aP. Every 1K it prints a dot and checks RUN/STOP.
;
;   In:      A = byte.
;   Out:     aP + 1.
;   Changes: A, and X/Y when the dot is printed.
;   Notes:   Aborts with BREAK if RUN/STOP is pressed.
!zone out_byte
out_byte
        jsr wr_byte
        inc aP
        bne .x
        inc aP+1
        bne .p
        inc aP+2
.p      lda aP+1
        and #3
        bne .x
        lda #'.'
        jsr CHROUT
        jsr STOP
        bne .x
        jmp brk_abort
.x      rts

; ---------------------------------------------------------------------
; fill_to
;   Copies the unchanged bytes of the original, from the cursor aP up
;   to offset tgt, to the output.
;
;   In:      tgt (4 bytes) = offset to fill up to; aP = cursor.
;   Out:     aP = tgt.
;   Changes: A, X, Y, oq and the original's read position.
;   Notes:   Aborts with BAD PATCH DATA if tgt is 16 MB or more, or
;            behind the cursor; aborts if the original is too short.
!zone fill_to
fill_to
        lda tgt+3
        bne .bad
        lda tgt+2
        cmp aP+2
        bne .c
        lda tgt+1
        cmp aP+1
        bne .c
        lda tgt
        cmp aP
.c      bcc .bad                ; offsets must not go backwards
.l      lda aP
        cmp tgt
        bne .go
        lda aP+1
        cmp tgt+1
        bne .go
        lda aP+2
        cmp tgt+2
        beq .d
.go     lda aP
        sta oq
        lda aP+1
        sta oq+1
        lda aP+2
        sta oq+2
        jsr orig_at
        jsr out_byte
        jmp .l
.d      rts
.bad    jmp badpatch

; ---------------------------------------------------------------------
; orig_at
;   Returns the byte of the original at offset oq. Offsets below CL
;   come from the copy in REU/RAM. Others (only when the original was
;   too big to hold) come from the still-open file: it skips forward
;   to oq, or reopens the file first (rewind) if oq is behind the
;   read point.
;
;   In:      oq (3 bytes) = offset.
;   Out:     A = byte.
;   Changes: A, X, Y, pos (store 0), os_pos, pbv.
;   Notes:   Aborts with ORIGINAL IS SHORTER THAN PATCH EXPECTS if oq
;            is past the end of the original.
!zone orig_at
orig_at
        lda oq+2                ; in the memory copy?
        cmp CL+2
        bne .c
        lda oq+1
        cmp CL+1
        bne .c
        lda oq
        cmp CL
.c      bcs .disk
        lda oq
        sta pos
        lda oq+1
        sta pos+1
        lda oq+2
        sta pos+2
        ldx #0
        jmp fetch
.disk   lda partial
        beq nofit
        lda oq+2                ; behind the disk read point? -> rewind
        cmp os_pos+2
        bne .c2
        lda oq+1
        cmp os_pos+1
        bne .c2
        lda oq
        cmp os_pos
.c2     bcs .fwd
        jsr rewind
.fwd    lda os_pos              ; skip forward to oq
        cmp oq
        bne .sk
        lda os_pos+1
        cmp oq+1
        bne .sk
        lda os_pos+2
        cmp oq+2
        beq os_next
.sk     jsr os_next
        jmp .fwd

; ---------------------------------------------------------------------
; os_next
;   Returns the next byte of the original as read from disk: the byte
;   held back after loading (pbb), if any, otherwise the next byte
;   from the file.
;
;   Out:     A = byte; os_pos + 1.
;   Changes: A, X, Y, pbv, os_pos, rptr.
;   Notes:   Aborts with ORIGINAL IS SHORTER THAN PATCH EXPECTS at
;            the end of the file.
os_next
        lda pbv
        beq .r
        lda #0
        sta pbv
        lda pbb
        jmp .i
.r      ldx #0
        jsr rd_byte
        bcs nofit
.i      inc os_pos
        bne .x
        inc os_pos+1
        bne .x
        inc os_pos+2
.x      rts

; ---------------------------------------------------------------------
; rewind
;   Reopens the original so it can be read again from the start.
;   Prints "<" and counts the rewind for the final report.
;
;   Out:     os_pos = 0; no byte held back (pbv = 0); nrew + 1.
;   Changes: A, X, Y, tmp3, sptr, OPNBUF.
;   Notes:   Aborts on a drive error.
rewind
        lda #'<'
        jsr CHROUT
        ldx #0
        jsr reopen
        lda #0
        sta os_pos
        sta os_pos+1
        sta os_pos+2
        sta pbv
        inc nrew
        bne .x2
        inc nrew+1
.x2     rts

; ---------------------------------------------------------------------
; nofit
;   Aborts with ORIGINAL IS SHORTER THAN PATCH EXPECTS.
;
;   In:      JMP here (it never returns).
nofit   jsr fatal
        !text "ORIGINAL IS SHORTER THAN PATCH EXPECTS",0

; ---------------------------------------------------------------------
; do_move
;   Carries out a block-move record: reads the source offset (4
;   bytes) and length (2 bytes) from the patch, then copies that many
;   bytes of the original, starting at the source offset, to the
;   output.
;
;   In:      Patch positioned just after the $80 $40 of the record.
;   Out:     aP advanced by the length.
;   Changes: A, X, Y, tgt, oq, cL.
;   Notes:   Aborts with BAD PATCH DATA if the source offset is 16 MB
;            or more, or if the original is too short.
!zone do_move
do_move
        ldy #4
        jsr readtgt
        lda tgt+3
        beq .s32
        jmp badpatch
.s32    lda tgt
        sta oq
        lda tgt+1
        sta oq+1
        lda tgt+2
        sta oq+2
        ldy #2
        jsr readtgt
        lda tgt
        sta cL
        lda tgt+1
        sta cL+1
.l      lda cL
        ora cL+1
        beq .d
        jsr orig_at
        jsr out_byte
        inc oq
        bne .n
        inc oq+1
        bne .n
        inc oq+2
.n      lda cL
        bne .dl
        dec cL+1
.dl     dec cL
        jmp .l
.d      rts

; ---------------------------------------------------------------------
code_end                        ; everything above must stay below $1900
splash_title
        !text "PATCHAPPLY 1.2 - APPLY A PATCH",0
!source "splash.asm"
