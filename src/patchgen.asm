; =====================================================================
;  PATCHGEN  -  build a binary patch from ORIGINAL + MODIFIED   (ACME)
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
;
;  Patch format (all multi-byte values little endian):
;    any byte except $80 ... data byte, written at the cursor, cursor+1
;    $80 $80             ... literal $80 data byte
;    $80 $08 a           ... cursor = a          (8-bit file offset)
;    $80 $10 a a         ... cursor = a          (16-bit file offset)
;    $80 $20 a a a a     ... cursor = a          (32-bit file offset)
;    $80 $40 s s s s l l ... block move: copy l bytes from ORIGINAL
;                            offset s to the cursor, cursor+l
;    $80 $FF n n n n o o o o ms ms os os
;                        ... end: modified length n, original length o,
;                            16-bit byte sums of modified and original
;  Bytes the cursor skips over are taken unchanged from the original
;  at the same offset.  Offsets only ever increase.
; =====================================================================

!source "common.asm"

HASHLO   = $2000                ; 4096 x lo byte of last position
HASHHI   = $3000                ; 4096 x hi byte
RAMBASE  = $40                  ; first page of RAM buffer
MINCOPY  = 12                   ; shortest block worth a move record
ESC      = $80

; zero page ($40-$8F)
gP      = $40                   ; 3  current offset in modified
gm      = $43
go      = $44
gho     = $45                   ; 1 if original has a byte at gP
insync  = $46                   ; 1 if patch cursor == gP (+ pending)
npend   = $47
cS      = $48                   ; 3  best move source
cL      = $4B                   ; 2  best move length
delta   = $4D                   ; 3  last move source-dest
hasdelta= $50
mlen    = $51                   ; 2
mmax    = $53                   ; 2
cand    = $55                   ; 3
ncopy   = $5D                   ; 2
OL      = $60                   ; 3  original length
ML      = $63                   ; 3  modified length
cancopy = $66
hs_lo   = $67
hs_hi   = $68
ring    = $19E8                 ; 8 bytes (RAM)
hmask   = $71                   ; 2  index every (hmask+1)th position
big     = $73                   ; 1 = original >= 64K: index has a 3rd byte
hb_pg   = $74                   ; 2  REU page of the 3rd-byte table (4K)
hbyte   = $76                   ; 3rd byte being moved to/from the REU
reu_free= $77                   ; 2  first REU page after the loaded files

; ---------------------------------------------------------------------
; main
;   PATCHGEN main flow: asks for the three file names, opens the
;   files (the patch file is created first, so an existing name fails
;   before any slow work), loads both files if they fit (load_both),
;   indexes the original for move detection (build_hash; an original
;   of 64K or more also needs 4K of REU free after the two files),
;   writes the patch (generate), closes it and prints the statistics.
;
;   In:      JMPed to from entry.
;   Out:     Never returns: ends at cleanup.
!zone main
main 
        jsr pinl
        !text 147,142,28,"P",30,"R",154,"D",5," LABS",155,"  PATCHGEN 1.2  (C) 2026",5,13,13,0
        jsr init_io
        jsr pinl
        !text "ORIGINAL FILE: ",0
        ldx #0
        jsr getname
        jsr pinl
        !text "MODIFIED FILE: ",0
        ldx #1
        jsr getname
        jsr pinl
        !text "PATCH FILE:    ",0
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
        lda #LFN_OUT            ; create patch now: fails early if it exists
        ldx #2
        ldy #1                  ; ",S,W"
        jsr open_file
        ldx #0
        jsr rd_reset
        ldx #1
        jsr rd_reset
        jsr wr_reset

        jsr load_both
        lda #0
        sta cancopy
        lda mode
        beq .mem
        jmp .gen
.mem    lda #LFN_IN0            ; images are in memory, free the drive
        jsr CLOSE
        lda #LFN_IN1
        jsr CLOSE
        jsr pinl
        !text 13,"ORIGINAL IN ",0
        ldx #0
        jsr prwhere
        jsr pinl
        !text ", MODIFIED IN ",0
        ldx #4
        jsr prwhere
        lda #13
        jsr CHROUT
        lda #0
        sta big
        lda OL+2                ; original < 64K: 2-byte index in RAM
        beq .small
        clc                     ; >= 64K: the index needs a 3rd byte per
        lda reu_free            ; entry, a 4K table in the REU after the
        adc #16                 ; two files.  Room for 16 more pages?
        tax
        lda reu_free+1
        adc #0
        cmp reu_banks
        bcc .room
        bne .noroom
        txa
        beq .room
.noroom jsr pinl
        !text "NO REU ROOM FOR INDEX: BLOCK MOVES OFF",0
        jmp .g2
.room   lda reu_free
        sta hb_pg
        lda reu_free+1
        sta hb_pg+1
        inc big
        jmp .bh
.small  lda OL+1
        bne .bh
        lda OL
        cmp #8
        bcc .gen
.bh     jsr pinl
        !text "INDEXING ORIGINAL",0
        jsr build_hash
        inc cancopy
        jmp .g2
.gen    lda mode
        beq .g2
        jsr pinl
        !text 13,"STREAMING (NO ROOM: BLOCK MOVES OFF)",0
.g2     jsr pinl
        !text 13,"COMPARING",0
        jsr generate
        jsr close_out

        jsr pinl
        !text 13,13,"ORIGINAL:  ",0
        ldx #0
        jsr prlen
        jsr pinl
        !text "MODIFIED:  ",0
        ldx #1
        jsr prlen
        jsr pinl
        !text "PATCH:     ",0
        lda wr_l0
        sta num
        lda wr_l1
        sta num+1
        lda wr_l2
        sta num+2
        jsr prnum_bytes
        jsr pinl
        !text "MOVES:     ",0
        lda ncopy
        sta num
        lda ncopy+1
        sta num+1
        lda #0
        sta num+2
        jsr prdec
        jsr pinl
        !text 13,"DONE.",13,0
        jmp cleanup

; ---------------------------------------------------------------------
; load_both
;   Tries to hold both files in memory, so that moved blocks can be
;   detected. With an REU: original then modified in the REU; if the
;   REU fills up, the modified file goes to C64 RAM instead. Without
;   an REU: both in C64 RAM $4000-$CFFF.
;
;   In:      Readers 0 (original) and 1 (modified) open and reset.
;   Out:     mode = 0: original in store 0, modified in store 4, OL
;            and ML = their lengths, both files read to the end;
;            reu_free = first REU page after the files held there (0
;            without an REU). mode = 1: no room; both files reopened
;            from the start, to be compared straight from disk.
;   Changes: A, X, Y and the store and reader variables.
!zone load_both
load_both 
        jsr pinl
        !text 13,"LOADING",0
        lda reu_banks
        beq .ram
        ldx #0                  ; original -> REU page 0
        lda #0
        tay
        jsr st_reu
        lda #0
        sta ld_rd
        ldx #0
        jsr store_load
        bcc .o0
        jmp .stream
.o0     lda ld_pg               ; REU free after the original
        sta reu_free
        lda ld_pg+1
        sta reu_free+1
        ldx #4                  ; modified -> REU after original
        lda ld_pg
        ldy ld_pg+1
        jsr st_reu
        lda #1
        sta ld_rd
        ldx #4
        jsr store_load
        bcs .tram
        lda ld_pg               ; REU free after both files
        sta reu_free
        lda ld_pg+1
        sta reu_free+1
        jmp .ok
.tram   ldx #1                  ; REU full: modified -> RAM instead
        jsr reopen
        ldx #4
        lda #RAMBASE
        jsr st_ram
        lda #1
        sta ld_rd
        ldx #4
        jsr store_load
        bcc .ok
        bcs .stream
.ram    lda #0                  ; no REU
        sta reu_free
        sta reu_free+1
        ldx #0
        lda #RAMBASE
        jsr st_ram
        lda #0
        sta ld_rd
        ldx #0
        jsr store_load
        bcs .stream
        ldx #4
        lda ld_pg
        jsr st_ram
        lda #1
        sta ld_rd
        ldx #4
        jsr store_load
        bcs .stream
.ok     lda #0
        sta mode
        lda rd_l0               ; OL <- reader 0 length, ML <- reader 1

        sta OL
        lda rd_l1
        sta OL+1
        lda rd_l2
        sta OL+2
        lda rd_l0+1
        sta ML
        lda rd_l1+1
        sta ML+1
        lda rd_l2+1
        sta ML+2
        rts
.stream lda #1
        sta mode
        ldx #0
        jsr reopen
        ldx #1
        jmp reopen

; ---------------------------------------------------------------------
; Rolling hash over an 8 byte window (cyclic polynomial / "buzhash"):
;   h = 0 ; for each byte w: h = rol16(h,2) XOR w
; Sliding by one byte: h = rol16(h,2) XOR outgoing XOR incoming
; (the outgoing byte has been rotated 16 bits = back where it started).
; The table index is the low 12 bits.

; ---------------------------------------------------------------------
; rol2
;   Rotates the 16-bit rolling hash hs_hi:hs_lo left by 2 bits (bit
;   15 goes round to bit 0).
;
;   In:      hs_lo, hs_hi.
;   Out:     hs_lo, hs_hi rotated.
;   Changes: A; X = 0. Y is kept.
!zone hash
rol2    ldx #2
.r      lda hs_hi
        asl
        rol hs_lo
        rol hs_hi
        dex
        bne .r
        rts

; ---------------------------------------------------------------------
; hash_ptr
;   Points at the hash-table entry for the current hash. The table
;   has 4096 entries: low bytes at HASHLO ($2000), high bytes at
;   HASHHI ($3000), indexed by the low 12 bits of the hash.
;
;   In:      hs_lo, hs_hi.
;   Out:     Entry low byte at (lptr),y; high byte at the same place
;            + $1000.
;   Changes: A, Y, lptr. X is kept.
hash_ptr 
        lda #0
        sta lptr
        lda hs_hi
        and #$0F
        clc
        adc #>HASHLO
        sta lptr+1
        ldy hs_lo
        rts

; ---------------------------------------------------------------------
; hb_addr
;   Sets up a 1-byte REU transfer between hbyte and the third-byte
;   table entry for the current hash. Only used when the original is
;   64K or more: the table is 4096 bytes in the REU at page hb_pg,
;   indexed by the low 12 bits of the hash, like HASHLO/HASHHI.
;
;   In:      hs_lo, hs_hi, hb_pg.
;   Out:     reu_c, reu_a and reu_len ready for reu_dma (CMD_STASH to
;            store hbyte, CMD_FETCH to load it).
;   Changes: A. X and Y are kept.
hb_addr
        lda #<hbyte
        sta reu_c
        lda #>hbyte
        sta reu_c+1
        lda hs_lo
        sta reu_a
        lda hs_hi
        and #$0F
        clc
        adc hb_pg
        sta reu_a+1
        lda hb_pg+1
        adc #0
        sta reu_a+2
        lda #1
        sta reu_len
        lda #0
        sta reu_len+1
        rts

; ---------------------------------------------------------------------
; build_hash
;   Indexes the original for move detection. For each indexed
;   position s it hashes bytes s..s+7 and stores s in the table (a
;   later position with the same hash replaces an earlier one). To
;   keep the 4096 entries useful on big files only every Nth position
;   is indexed: N is the smallest power of 2 that leaves fewer than
;   4096 indexed positions (N = 1 below 4K, 16 near 64K, 64 for a
;   full 1541 disk). Positions are stored as low/high bytes in RAM;
;   for an original of 64K or more (big = 1) the third byte goes to a
;   4K table in the REU (see hb_addr).
;
;   In:      Original in store 0; OL = its length, at least 8 bytes.
;            If big = 1: hb_pg = REU page with 16 free pages.
;   Out:     Hash table $2000-$3FFF (and the REU table) filled;
;            hmask (2 bytes) = N - 1.
;   Changes: A, X, Y, pos (store 0), hs_lo, hs_hi, ring, cand, tmp,
;            tmp2, lptr, REU variables; prints a dot every 1K.
!zone build_hash
build_hash 
        lda OL+1                ; stride grows with size: ~1 entry per
        sta tmp                 ; slot.  Halve OL/256 until it is below
        lda OL+2                ; 16, doubling the stride each time.
        sta tmp2
        lda #0
        sta hmask
        sta hmask+1
.st     lda tmp2
        bne .sh
        lda tmp
        cmp #$10
        bcc .sd
.sh     lsr tmp2
        ror tmp
        sec
        rol hmask
        rol hmask+1
        jmp .st
.sd     lda #0
        tay
        sta lptr
        ldx #>HASHLO
.z      stx lptr+1
.z2     sta (lptr),y
        iny
        bne .z2
        inx
        cpx #>HASHLO+$20
        bne .z
        sta hs_lo
        sta hs_hi
        sta pos
        sta pos+1
        sta pos+2
.first  jsr rol2                ; hash of o[0..7], remember them in ring
        ldx #0
        jsr fetch
        ldy pos
        sta ring,y
        eor hs_lo
        sta hs_lo
        inc pos
        lda pos
        cmp #8
        bne .first
.l      sec                     ; s = pos-8 (cand is free until
        lda pos                 ; generate runs)
        sbc #8
        sta cand
        lda pos+1
        sbc #0
        sta cand+1
        lda pos+2
        sbc #0
        sta cand+2
        lda cand                ; only positions s with s & hmask == 0
        and hmask
        bne .skip
        lda cand+1
        and hmask+1
        bne .skip
        jsr hash_ptr            ; table[h] = s
        lda cand
        sta (lptr),y
        lda lptr+1
        clc
        adc #>(HASHHI-HASHLO)
        sta lptr+1
        lda cand+1
        sta (lptr),y
        lda big                 ; 3rd byte, original >= 64K only
        beq .skip
        lda cand+2
        sta hbyte
        jsr hb_addr
        lda #CMD_STASH
        jsr reu_dma
.skip   lda pos+2               ; done when pos == OL
        cmp OL+2
        bne .more
        lda pos+1
        cmp OL+1
        bne .more
        lda pos
        cmp OL
        beq .done
.more   jsr rol2
        ldx #0
        jsr fetch
        sta tmp
        lda pos
        and #7
        tay
        lda ring,y              ; outgoing byte o[pos-8]
        eor tmp
        eor hs_lo
        sta hs_lo
        lda tmp
        sta ring,y
        inc pos
        bne .l
        inc pos+1
        bne .dt
        inc pos+2
.dt     lda pos+1
        and #3
        bne .l
        lda #'.'
        jsr CHROUT
        jmp .l
.done   rts

; ---------------------------------------------------------------------
; generate
;   Writes the patch in a single forward pass over the modified file.
;   At each offset gP: a byte equal to the original at the same
;   offset costs nothing (up to 4 are held in PENDBUF in case another
;   change follows, as data is cheaper than a new address record). A
;   different byte first tries a block move (try_copy); failing that
;   it is written as data. Ends with the end record (lengths and
;   checksums).
;
;   In:      mode = 0 with both files in stores 0 and 4, or mode = 1
;            with both readers at the start of their files. cancopy =
;            1 if build_hash ran. Patch file open, writer reset.
;   Out:     Complete patch written (still to be flushed by
;            close_out); ncopy = number of moves.
;   Changes: Everything in PATCHGEN's zero page, A, X, Y; prints a
;            dot every 1K; checks RUN/STOP every 256 bytes.
!zone generate
generate 
        lda #0
        sta gP
        sta gP+1
        sta gP+2
        sta insync
        sta npend
        sta hasdelta
        sta ncopy
        sta ncopy+1
.loop   lda gP
        bne .nochk
        lda gP+1
        and #3
        bne .nostp
        lda #'.'
        jsr CHROUT
.nostp  jsr STOP
        bne .nochk
        jmp brk_abort
.nochk  lda mode
        bne .stream
        ; --- random access: modified byte at gP
        lda gP+2
        cmp ML+2
        bne .c1
        lda gP+1
        cmp ML+1
        bne .c1
        lda gP
        cmp ML
.c1     bcc .more
        jmp .end
.more   lda gP
        sta pos+4
        lda gP+1
        sta pos+5
        lda gP+2
        sta pos+6
        ldx #4
        jsr fetch
        sta gm
        lda #0
        sta gho
        lda gP+2
        cmp OL+2
        bne .c2
        lda gP+1
        cmp OL+1
        bne .c2
        lda gP
        cmp OL
.c2     bcs .cmp
        lda gP
        sta pos
        lda gP+1
        sta pos+1
        lda gP+2
        sta pos+2
        ldx #0
        jsr fetch
        sta go
        inc gho
        jmp .cmp
        ; --- streaming
.stream ldx #1
        jsr rd_byte
        bcc .sm
        jmp .end
.sm     sta gm
        lda #0
        sta gho
        ldx #0
        jsr rd_byte
        bcs .cmp
        sta go
        inc gho
        ; --- compare
.cmp    lda gho
        beq .diff
        lda gm
        cmp go
        bne .diff
        lda insync              ; identical byte
        beq .adv
        ldy npend               ; hold it: cheaper as data if a change
        lda gm                  ; follows within 4 bytes
        sta PENDBUF,y
        iny
        sty npend
        cpy #4
        bne .adv
        lda #0
        sta npend
        sta insync
.adv    inc gP
        bne .j
        inc gP+1
        bne .j
        inc gP+2
.j      jmp .loop

.diff   lda cancopy
        beq .data
        jsr try_copy
        bcc .data
        lda insync
        beq .a1
        jsr flush_pend
        jmp .cp
.a1     jsr emit_addr
.cp     jsr emit_copy
        clc
        lda gP
        adc cL
        sta gP
        lda gP+1
        adc cL+1
        sta gP+1
        bcc .j
        inc gP+2
        jmp .loop

.data   lda insync
        beq .a2
        jsr flush_pend
        jmp .d
.a2     jsr emit_addr
.d      lda gm
        jsr emit_data
        jmp .adv

.end    lda mode                ; streaming: count rest of original
        beq .er
.dr     ldx #0
        jsr rd_byte
        bcc .dr
.er     lda #ESC
        jsr wr_byte
        lda #$FF
        jsr wr_byte
        ldx #1                  ; modified length
        jsr wr_len4
        ldx #0                  ; original length
        jsr wr_len4
        lda rd_sl+1
        jsr wr_byte
        lda rd_sh+1
        jsr wr_byte
        lda rd_sl
        jsr wr_byte
        lda rd_sh
        jmp wr_byte

; ---------------------------------------------------------------------
; wr_len4
;   Writes a reader's byte count as 4 bytes, low byte first (used in
;   the end record).
;
;   In:      X = reader.
;   Changes: A (= 0 on exit). X and Y are kept.
wr_len4 
        lda rd_l0,x
        jsr wr_byte
        lda rd_l1,x
        jsr wr_byte
        lda rd_l2,x
        jsr wr_byte
        lda #0
        jmp wr_byte

; ---------------------------------------------------------------------

; ---------------------------------------------------------------------
; emit_data
;   Writes one data byte to the patch, doubling it if it is the
;   escape byte $80.
;
;   In:      A = byte.
;   Changes: Nothing: A, X and Y are kept.
!zone emit
emit_data                       ; A = byte
        cmp #ESC
        bne .w
        jsr wr_byte
.w      jmp wr_byte

; ---------------------------------------------------------------------
; flush_pend
;   Writes the identical bytes held in PENDBUF as data.
;
;   In:      PENDBUF[0 .. npend-1].
;   Out:     npend = 0.
;   Changes: A, Y. X is kept.
flush_pend 
        ldy #0
.l      cpy npend
        beq .d
        lda PENDBUF,y
        jsr emit_data
        iny
        bne .l
.d      lda #0
        sta npend
        rts

; ---------------------------------------------------------------------
; emit_addr
;   Writes an address record that moves the patch cursor to gP, in
;   the shortest form: $80 $08 (offset below 256), $80 $10 (below
;   64K) or $80 $20 (32-bit).
;
;   In:      gP.
;   Out:     insync = 1, npend = 0.
;   Changes: A. X and Y are kept.
!zone emit_addr
emit_addr                       ; cursor := gP
        lda #ESC
        jsr wr_byte
        lda gP+2
        beq .n32
        lda #$20
        jsr wr_byte
        lda gP
        jsr wr_byte
        lda gP+1
        jsr wr_byte
        lda gP+2
        jsr wr_byte
        lda #0
        jsr wr_byte
        jmp .x
.n32    lda gP+1
        beq .n16
        lda #$10
        jsr wr_byte
        lda gP
        jsr wr_byte
        lda gP+1
        jsr wr_byte
        jmp .x
.n16    lda #$08
        jsr wr_byte
        lda gP
        jsr wr_byte
.x      lda #1
        sta insync
        lda #0
        sta npend
        rts

; ---------------------------------------------------------------------
; emit_copy
;   Writes a block-move record: $80 $40, source offset (4 bytes),
;   length (2 bytes).
;
;   In:      cS = source offset in the original, cL = length.
;   Out:     ncopy + 1.
;   Changes: A. X and Y are kept.
!zone emit_copy
emit_copy 
        lda #ESC
        jsr wr_byte
        lda #$40
        jsr wr_byte
        lda cS
        jsr wr_byte
        lda cS+1
        jsr wr_byte
        lda cS+2
        jsr wr_byte
        lda #0
        jsr wr_byte
        lda cL
        jsr wr_byte
        lda cL+1
        jsr wr_byte
        inc ncopy
        bne .x
        inc ncopy+1
.x      rts

; ---------------------------------------------------------------------
; try_copy
;   Looks for a block move at gP: a run of at least MINCOPY (12)
;   bytes of the modified file that also exists somewhere in the
;   original. Two candidate sources are measured and the longer one
;   kept: 1. the same displacement as the previous move (catches code
;   shifted by an insertion or deletion); 2. where the hash table
;   last saw the next 8 bytes.
;
;   In:      gP = offset of a byte that differs from the original.
;            Both files in stores 0 and 4; OL, ML; hash table built
;            (with its REU third-byte table if big = 1).
;   Out:     C=1: cS = source offset, cL = length of the move; delta
;            and hasdelta updated for next time. C=0: no move worth
;            making.
;   Changes: A, X, Y, cand, cL, cS, mlen, mmax, pos (both stores),
;            hs_lo, hs_hi, lptr, tmp, tmp2, tmp3, hbyte, REU variables.
!zone try_copy
try_copy 
        lda #0
        sta cL
        sta cL+1
        lda hasdelta
        beq .c2
        clc
        lda gP
        adc delta
        sta cand
        lda gP+1
        adc delta+1
        sta cand+1
        lda gP+2
        adc delta+2
        sta cand+2
        jsr eval_cand
.c2     sec                     ; hash candidate needs >= 8 bytes left
        lda ML
        sbc gP
        sta tmp
        lda ML+1
        sbc gP+1
        sta tmp2
        lda ML+2
        sbc gP+2
        bne .ok8
        lda tmp2
        bne .ok8
        lda tmp
        cmp #8
        bcc .decide
.ok8    lda gP
        sta pos+4
        lda gP+1
        sta pos+5
        lda gP+2
        sta pos+6
        lda #0
        sta hs_lo
        sta hs_hi
        lda #8
        sta tmp3
.h      jsr rol2
        ldx #4
        jsr fetch
        eor hs_lo
        sta hs_lo
        jsr .inc4
        dec tmp3
        bne .h
        jsr hash_ptr
        lda (lptr),y
        sta cand
        lda lptr+1
        clc
        adc #>(HASHHI-HASHLO)
        sta lptr+1
        lda (lptr),y
        sta cand+1
        lda #0
        sta cand+2
        lda big                 ; original >= 64K: 3rd byte from the REU
        beq .ev
        jsr hb_addr
        lda #CMD_FETCH
        jsr reu_dma
        lda hbyte
        sta cand+2
.ev     jsr eval_cand
.decide lda cL+1
        bne .yes
        lda cL
        cmp #MINCOPY
        bcs .yes
        clc
        rts
.yes    sec
        lda cS
        sbc gP
        sta delta
        lda cS+1
        sbc gP+1
        sta delta+1
        lda cS+2
        sbc gP+2
        sta delta+2
        lda #1
        sta hasdelta
        sec
        rts
.inc4   inc pos+4
        bne .i
        inc pos+5
        bne .i
        inc pos+6
.i      rts

; ---------------------------------------------------------------------
; eval_cand
;   Measures how far the original from offset cand matches the
;   modified file from gP, and keeps the result if it beats the best
;   so far. The length is capped at the end of either file and at
;   65535.
;
;   In:      cand (3 bytes), gP, OL, ML; cS/cL = best match so far.
;   Out:     cS/cL replaced if this match is longer. A cand at or
;            past the end of the original is ignored.
;   Changes: A, X, mlen, mmax, pos (both stores), tmp, tmp2. Y is
;            kept.
!zone eval_cand
eval_cand 
        lda cand+2              ; cand must be < OL
        cmp OL+2
        bne .c
        lda cand+1
        cmp OL+1
        bne .c
        lda cand
        cmp OL
.c      bcc .in
        rts
.in     sec                     ; mmax = min(OL-cand, ML-gP, $FFFF)
        lda OL
        sbc cand
        sta mmax
        lda OL+1
        sbc cand+1
        sta mmax+1
        lda OL+2
        sbc cand+2
        beq .a
        lda #$FF
        sta mmax
        sta mmax+1
.a      sec
        lda ML
        sbc gP
        sta tmp
        lda ML+1
        sbc gP+1
        sta tmp2
        lda ML+2
        sbc gP+2
        bne .b
        lda tmp2
        cmp mmax+1
        bcc .set
        bne .b
        lda tmp
        cmp mmax
        bcs .b
.set    lda tmp
        sta mmax
        lda tmp2
        sta mmax+1
.b      lda #0
        sta mlen
        sta mlen+1
        lda cand
        sta pos
        lda cand+1
        sta pos+1
        lda cand+2
        sta pos+2
        lda gP
        sta pos+4
        lda gP+1
        sta pos+5
        lda gP+2
        sta pos+6
.l      lda mlen
        cmp mmax
        bne .go
        lda mlen+1
        cmp mmax+1
        beq .dn
.go     ldx #0
        jsr fetch
        sta tmp
        ldx #4
        jsr fetch
        cmp tmp
        bne .dn
        inc pos
        bne .p0
        inc pos+1
        bne .p0
        inc pos+2
.p0     jsr .inc4b
        inc mlen
        bne .l
        inc mlen+1
        jmp .l
.dn     lda cL+1                ; better than current best?
        cmp mlen+1
        bcc .bt
        bne .x
        lda cL
        cmp mlen
        bcs .x
.bt     lda mlen
        sta cL
        lda mlen+1
        sta cL+1
        lda cand
        sta cS
        lda cand+1
        sta cS+1
        lda cand+2
        sta cS+2
.x      rts
.inc4b  inc pos+4
        bne .i2
        inc pos+5
        bne .i2
        inc pos+6
.i2     rts

; ---------------------------------------------------------------------
code_end                        ; everything above must stay below $1900
splash_title
        !text "PATCHGEN 1.2 - BINARY DIFF",0
!source "splash.asm"
