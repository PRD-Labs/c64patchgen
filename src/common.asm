; =====================================================================
;  common.asm  -  shared code for PATCHGEN and PATCHAPPLY  (ACME syntax)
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
;  Memory map while running
;    $0801-$18FF  program code
;    $1900-$19FF  file names, drive status, open-name buffer, scratch
;    $1A00-$1AFF  saved zero page ($02-$8F) + variables
;    $1B00        store 0 window (REU page cache)
;    $1C00        store 4 window (REU page cache)
;    $1D00        reader 0 buffer
;    $1E00        reader 1 buffer
;    $1F00        writer buffer
;    $2000-$3FFF  PATCHGEN: hash table / PATCHAPPLY: RAM buffer
;    $4000-$CFFF  RAM buffer (BASIC ROM is switched out while running)
; =====================================================================

; ---------------- KERNAL ----------------
READST  = $FFB7
SETLFS  = $FFBA
SETNAM  = $FFBD
OPEN    = $FFC0
CLOSE   = $FFC3
CHKIN   = $FFC6
CHKOUT  = $FFC9
CLRCHN  = $FFCC
CHRIN   = $FFCF
CHROUT  = $FFD2
STOP    = $FFE1
FA      = $BA                   ; last used device number

; ---------------- REU (17xx) registers ----------------
REU_STATUS = $DF00
REU_CMD    = $DF01
REU_C64LO  = $DF02
REU_C64HI  = $DF03
REU_ADLO   = $DF04
REU_ADHI   = $DF05
REU_BANK   = $DF06
REU_LENLO  = $DF07
REU_LENHI  = $DF08
REU_IRQ    = $DF09
REU_ACR    = $DF0A
CMD_STASH  = $90                ; execute now, C64 -> REU
CMD_FETCH  = $91                ; execute now, REU -> C64

; ---------------- logical files ----------------
LFN_IN0  = 2                    ; reader 0
LFN_IN1  = 3                    ; reader 1
LFN_OUT  = 4                    ; writer
LFN_CMD  = 15

; ---------------- fixed buffers ----------------
NAME0   = $1900
NAME1   = $1928
NAME2   = $1950
DSBUF   = $1978                 ; 40 bytes drive status
OPNBUF  = $19A0                 ; 48 bytes name+suffix for OPEN
EREC    = $19D0                 ; 12 bytes end-record scratch
PENDBUF = $19E0                 ; 4 bytes pending identical bytes (gen)
WIN0    = $1B                   ; page numbers
WIN4    = $1C
RBUF0   = $1D
RBUF1   = $1E
WRBUF   = $1F00
MAXNAME = 38

; ---------------- zero page ($02-$8F are saved/restored) ----------------
ptr     = $02                   ; window ptr: store0 $02/$03, store4 $06/$07
pos     = $0A                   ; position:   store0 $0A-$0C, store4 $0E-$10
rptr    = $12
lptr    = $14
sptr    = $16
f_lo    = $18
f_hi    = $19
num     = $1A                   ; 3 bytes
tmp     = $1D
tmp2    = $1E
tmp3    = $1F
rd_n    = $20
rd_cur  = $21
wr_i    = $22
wr_sx   = $23
wr_sy   = $24
ld_st   = $25
ld_rd   = $26
ld_pg   = $27                   ; 2 bytes
ld_y    = $29
ld_first= $2A
reu_c   = $2B                   ; 2 bytes  C64 address
reu_a   = $2D                   ; 3 bytes  REU address
reu_len = $30                   ; 2 bytes
in_n    = $32
gn_x    = $33
pd_nz   = $34
pd_d    = $35
pd_x    = $36
; program specific zero page starts at $40

; ---------------- variables ----------------
zpsave  = $1A00                 ; $1A02-$1A8F used
V       = $1A90
saved_sp = V+0
saved01  = V+1
dev      = V+2
reu_banks= V+3                  ; number of 64K banks (0 = no REU)
reu_tmp  = V+4
of_lfn   = V+5
of_suf   = V+6
of_len   = V+7
of_comma = V+8
ds_n     = V+9
nlen     = V+10                 ; 3 bytes
rd_st    = V+13
mode     = V+14                 ; 0 = random access (RAM/REU), 1 = streaming
st_type  = V+15                 ; 5 bytes each, indexed by X = 0 or 4
st_bplo  = V+20
st_bphi  = V+25
st_cplo  = V+30
st_cphi  = V+35
st_win   = V+40
st_limlo = V+45
st_limhi = V+50
rd_lfn   = V+55                 ; 2 bytes each, indexed by X = 0 or 1
rd_cnt   = V+57
rd_idx   = V+59
rd_eof   = V+61
rd_bufpg = V+63
rd_sl    = V+65
rd_sh    = V+67
rd_l0    = V+69
rd_l1    = V+71
rd_l2    = V+73
wr_n     = V+75
wr_sl    = V+76
wr_sh    = V+77
wr_l0    = V+78
wr_l1    = V+79
wr_l2    = V+80
st_where = V+81                 ; 2 bytes: what each store landed in (for report)
sv_d020  = V+83                 ; screen state at start, restored on exit
sv_d021  = V+84
sv_286   = V+85
sv_d018  = V+86
; V+87 .. $1AFF free

; =====================================================================
;  BASIC stub:  10 SYS2061
; =====================================================================
* = $0801
        !byte $0B,$08,$0A,$00,$9E
        !text "2061"
        !byte $00,$00,$00

; =====================================================================
; ---------------------------------------------------------------------
; entry
;   Program start (SYS 2061 from the BASIC line). Saves the screen
;   state, shows the title screen, saves zero page $02-$8F, switches
;   to PRD LABS colours and banks out BASIC ROM, then jumps to main.
;
;   In:      Called from BASIC.
;   Out:     Does not return here: continues at main (in each program
;            file).
;   Changes: Everything. Sets saved_sp, saved01,
;            sv_d020/d021/286/d018, zpsave, $01 = $36,
;            border/background black, text colour white.
;   Notes:   The title screen code and data sit at $1900+, so nothing
;            may write there (variables, buffers) until splash has
;            returned.
!zone entry
entry
        lda $D020               ; keep the screen state on the stack:
        pha                     ; nothing may touch $1900+ until the
        lda $D021               ; title screen is done
        pha
        lda $0286
        pha
        lda $D018
        pha
        jsr splash              ; PRD LABS title screen
        ldx #$02
.s      lda $00,x
        sta zpsave,x
        inx
        cpx #$90
        bne .s
        pla
        sta sv_d018
        pla
        sta sv_286
        pla
        sta sv_d021
        pla
        sta sv_d020
        tsx
        stx saved_sp
        lda #0                  ; PRD LABS colours: black, white text
        sta $D020
        sta $D021
        lda #1
        sta $0286
        lda $01
        sta saved01
        lda #$36                ; BASIC ROM off, KERNAL + I/O on
        sta $01
        cld
        jsr CLRCHN
        jmp main

; ---------------------------------------------------------------------
; cleanup
;   Ends the program: closes every file and puts the machine back the
;   way BASIC left it. main JMPs here when done; fatal JMPs here on
;   errors.
;
;   In:      saved_sp, saved01, sv_* and zpsave as set by entry.
;   Out:     Returns to BASIC (RTS on the stack frame entry was
;            called with).
;   Changes: Everything. Closes logical files 4, 3, 2 and 15;
;            restores $01, screen colours, $D018 and zero page
;            $02-$8F.
!zone cleanup
cleanup 
        ldx saved_sp
        txs
        jsr CLRCHN
        lda #LFN_OUT
        jsr CLOSE
        lda #LFN_IN1
        jsr CLOSE
        lda #LFN_IN0
        jsr CLOSE
        lda #LFN_CMD
        jsr CLOSE
        lda saved01
        sta $01
        lda sv_d020
        sta $D020
        lda sv_d021
        sta $D021
        lda sv_286
        sta $0286
        lda sv_d018
        sta $D018
        ldx #$02
.r      lda zpsave,x
        sta $00,x
        inx
        cpx #$90
        bne .r
        rts

; ---------------------------------------------------------------------
; fatal
;   Prints an error message and aborts the program.
;
;   In:      Called as JSR fatal followed by !text "MESSAGE",0.
;   Out:     Never returns: prints the message on its own line, then
;            JMPs to cleanup.
;   Changes: A, X, Y, sptr.
!zone fatal
fatal 
        jsr CLRCHN
        lda #13
        jsr CHROUT
        pla
        sta sptr
        pla
        sta sptr+1
        jsr inc_sptr
        jsr prs
        lda #13
        jsr CHROUT
        jmp cleanup

; ---------------------------------------------------------------------
; pinl
;   Prints the zero-terminated string that follows the JSR, then
;   carries on after it.
;
;   In:      Called as JSR pinl followed by !text "...",0. The text
;            is PETSCII and may contain control codes (13 = RETURN,
;            colours).
;   Out:     Execution continues with the instruction after the 0
;            byte.
;   Changes: A, Y, sptr.
!zone pinl
pinl 
        pla
        sta sptr
        pla
        sta sptr+1
        jsr inc_sptr
        jsr prs
        lda sptr+1
        pha
        lda sptr
        pha
        rts

; ---------------------------------------------------------------------
; inc_sptr
;   Adds 1 to the 16-bit pointer sptr.
;
;   In:      sptr.
;   Out:     sptr + 1.
;   Changes: sptr and flags only (A, X, Y are kept).
inc_sptr 
        inc sptr
        bne .x
        inc sptr+1
.x      rts

; ---------------------------------------------------------------------
; prs
;   Prints a zero-terminated string.
;
;   In:      sptr = address of the string.
;   Out:     String printed; sptr points at its terminating 0.
;   Changes: A, Y, sptr.
!zone prs
prs 
.l      ldy #0
        lda (sptr),y
        beq .d
        jsr CHROUT
        jsr inc_sptr
        jmp .l
.d      rts

; ---------------------------------------------------------------------
; prdec
;   Prints a 24-bit unsigned number in decimal, without leading zeros
;   (0 prints as "0").
;
;   In:      num (3 bytes, low byte first).
;   Out:     Number printed at the cursor.
;   Changes: A, X, num (destroyed), tmp, tmp2, pd_nz, pd_d, pd_x. Y
;            is kept.
!zone prdec
prdec 
        lda #0
        sta pd_nz
        ldx #0
.dig    lda #0
        sta pd_d
.sub    sec
        lda num
        sbc p10,x
        sta tmp
        lda num+1
        sbc p10+1,x
        sta tmp2
        lda num+2
        sbc p10+2,x
        bcc .next
        sta num+2
        lda tmp2
        sta num+1
        lda tmp
        sta num
        inc pd_d
        jmp .sub
.next   lda pd_d
        bne .pr
        lda pd_nz
        bne .pr
        cpx #21
        bne .skip
.pr     lda pd_d
        ora #$30
        stx pd_x
        jsr CHROUT
        ldx pd_x
        inc pd_nz
.skip   inx
        inx
        inx
        cpx #24
        bne .dig
        rts
p10     !byte $80,$96,$98       ; 10000000
        !byte $40,$42,$0F       ; 1000000
        !byte $A0,$86,$01       ; 100000
        !byte $10,$27,$00       ; 10000
        !byte $E8,$03,$00       ; 1000
        !byte $64,$00,$00       ; 100
        !byte $0A,$00,$00       ; 10
        !byte $01,$00,$00       ; 1

; ---------------------------------------------------------------------
; prlen
;   Prints how many bytes a reader has read, as "nnn BYTES" and
;   RETURN.
;
;   In:      X = reader (0 or 1).
;   Changes: A, X, Y, num, tmp, tmp2, sptr.
;   Notes:   Falls through into prnum_bytes.
!zone prlen
prlen 
        lda rd_l0,x
        sta num
        lda rd_l1,x
        sta num+1
        lda rd_l2,x
        sta num+2

; ---------------------------------------------------------------------
; prnum_bytes
;   Prints num in decimal followed by " BYTES" and RETURN. Second
;   entry point of prlen.
;
;   In:      num (3 bytes).
;   Changes: A, X, Y, num, tmp, tmp2, sptr.
prnum_bytes 
        jsr prdec
        jsr pinl
        !text " BYTES",13,0
        rts

; ---------------------------------------------------------------------
; getname
;   Reads a file name typed at the keyboard (KERNAL line input), then
;   moves to the next screen line.
;
;   In:      X = name slot 0..2 (buffers NAME0..NAME2). The prompt is
;            already printed.
;   Out:     Name stored in the slot's buffer, length in nlen,x; X =
;            slot. Characters beyond MAXNAME (38) are ignored.
;   Changes: A, X, Y, sptr, in_n, gn_x.
;   Notes:   Aborts with NO FILE NAME - CANCELLED if nothing was
;            typed.
!zone getname
getname 
        stx gn_x
        lda nm_lo,x
        sta sptr
        lda nm_hi,x
        sta sptr+1
        jsr CLRCHN
        lda #0
        sta in_n
.l      jsr CHRIN
        cmp #13
        beq .d
        ldy in_n
        cpy #MAXNAME
        bcs .l
        sta (sptr),y
        inc in_n
        jmp .l
.d      lda #13                 ; the KERNAL does not move to the next
        jsr CHROUT              ; line after RETURN, so do it here
        ldx gn_x
        lda in_n
        sta nlen,x
        bne .ok
        jsr fatal
        !text "NO FILE NAME - CANCELLED",0
.ok     rts

nm_lo   !byte <NAME0,<NAME1,<NAME2
nm_hi   !byte >NAME0,>NAME1,>NAME2

; ---------------------------------------------------------------------
; open_file
;   Opens a file on the current drive and checks the drive's status.
;   Files are never opened with "@", so an existing file can never be
;   overwritten: the drive answers 63,FILE EXISTS instead.
;
;   In:      A = logical file number (also used as the secondary
;            address). X = name slot (0..2). Y = suffix: 0 none
;            (read), 1 ",S,W" (new SEQ file), 2 ",P,W" (new PRG
;            file). If the typed name already has a comma (e.g.
;            "NAME,S") a write suffix becomes just ",W".
;   Out:     File open and the drive reported no error.
;   Changes: A, X, Y, sptr, OPNBUF, of_lfn, of_suf, of_len, of_comma.
;   Notes:   On a drive error prints it and JMPs to cleanup; aborts
;            with DEVICE NOT PRESENT if OPEN fails.
!zone open_file
open_file 
        sta of_lfn
        sty of_suf
        lda nm_lo,x
        sta sptr
        lda nm_hi,x
        sta sptr+1
        lda nlen,x
        sta of_len
        ldy #0
        sty of_comma
.c      cpy of_len
        beq .cd
        lda (sptr),y
        sta OPNBUF,y
        cmp #','
        bne .nc
        sta of_comma
.nc     iny
        bne .c
.cd     ldx of_suf
        beq .ns
        lda of_comma
        beq .k
        ldx #3
.k      lda sufoff,x
        tax
.a      lda sufdata,x
        beq .ad
        sta OPNBUF,y
        iny
        inx
        bne .a
.ad     sty of_len
.ns     lda of_len
        ldx #<OPNBUF
        ldy #>OPNBUF
        jsr SETNAM
        lda of_lfn
        ldx dev
        ldy of_lfn
        jsr SETLFS
        jsr OPEN
        bcc .ok
        jmp devnp
.ok     jsr check_ds
        bcc .r
        jmp cleanup
.r      rts

sufoff  !byte 0,1,6,11
sufdata !byte 0
        !text ",S,W",0
        !text ",P,W",0
        !text ",W",0

; ---------------------------------------------------------------------
; devnp
;   Aborts with DEVICE NOT PRESENT.
;
;   In:      JMP here (it never returns).
devnp   jsr fatal
        !text "DEVICE NOT PRESENT",0

; ---------------------------------------------------------------------
; read_ds
;   Reads the drive's status line (e.g. "00, OK,00,00") from the
;   command channel.
;
;   In:      Command channel (logical file 15) open, see init_io.
;   Out:     DSBUF holds the line, RETURN included, 0-terminated (at
;            most 38 characters kept); ds_n = number kept.
;   Changes: A, X, Y.
;   Notes:   Aborts with DEVICE NOT PRESENT if the drive does not
;            answer.
!zone read_ds
read_ds 
        ldx #LFN_CMD
        jsr CHKIN
        bcc .go
        jmp devnp
.go     lda #0
        sta ds_n
.l      jsr CHRIN
        ldy ds_n
        cpy #MAXNAME
        bcs .sk
        sta DSBUF,y
        inc ds_n
.sk     cmp #13
        beq .d
        jsr READST
        beq .l
        and #$80
        beq .d
        jsr CLRCHN
        jmp devnp
.d      jsr CLRCHN
        ldy ds_n
        lda #0
        sta DSBUF,y
        rts

; ---------------------------------------------------------------------
; check_ds
;   Reads the drive status and says whether it is an error.
;
;   In:      Command channel open.
;   Out:     C=0: status starts with 0 or 1 (no error). C=1: error;
;            "DISK ERROR: " and the status line have been printed.
;   Changes: A, X, Y, sptr.
!zone check_ds
check_ds 
        jsr read_ds
        lda DSBUF
        cmp #'0'
        beq .ok
        cmp #'1'
        beq .ok
        jsr pinl
        !text 13,"DISK ERROR: ",0
        lda #<DSBUF
        sta sptr
        lda #>DSBUF
        sta sptr+1
        jsr prs
        sec
        rts
.ok     clc
        rts

; ---------------------------------------------------------------------
; init_io
;   Chooses the drive, opens its command channel, detects the REU and
;   prints a "DRIVE n   REU: ..." line.
;
;   In:      FA ($BA) = last used device.
;   Out:     dev = drive number (FA, or 8 if FA is below 8); logical
;            file 15 open; reu_banks set.
;   Changes: A, X, Y, num, tmp, tmp2, sptr, DSBUF and the REU
;            variables.
;   Notes:   Aborts with DEVICE NOT PRESENT if there is no drive.
!zone init_io
init_io 
        lda FA
        cmp #8
        bcs .d
        lda #8
.d      sta dev
        lda #0
        jsr SETNAM
        lda #LFN_CMD
        ldx dev
        ldy #15
        jsr SETLFS
        jsr OPEN
        bcc .o
        jmp devnp
.o      jsr read_ds             ; discard power-on message, checks presence
        jsr reu_detect
        jsr pinl
        !text "DRIVE ",0
        lda dev
        sta num
        lda #0
        sta num+1
        sta num+2
        jsr prdec
        jsr pinl
        !text "   REU: ",0
        lda reu_banks
        bne .r
        jsr pinl
        !text "NONE",13,13,0
        rts
.r      sta num+1               ; banks * 64K  = banks*256*256 bytes -> KB = banks*64
        lda #0
        sta num
        sta num+2
        lsr num+1
        ror num
        lsr num+1
        ror num                 ; num = banks*64
        jsr prdec
        jsr pinl
        !text "K",13,13,0
        rts

; ---------------------------------------------------------------------
; REU

; ---------------------------------------------------------------------
; reu_dma
;   Runs one REU transfer. The CPU is halted until it is done.
;
;   In:      A = command (CMD_STASH: C64 to REU, CMD_FETCH: REU to
;            C64). reu_c = C64 address, reu_a = REU address (3
;            bytes), reu_len = length (0 = 64K).
;   Out:     Transfer complete.
;   Changes: A. X and Y are kept.
!zone reu
reu_dma 
        pha
        lda reu_c
        sta REU_C64LO
        lda reu_c+1
        sta REU_C64HI
        lda reu_a
        sta REU_ADLO
        lda reu_a+1
        sta REU_ADHI
        lda reu_a+2
        sta REU_BANK
        lda reu_len
        sta REU_LENLO
        lda reu_len+1
        sta REU_LENHI
        lda #0
        sta REU_IRQ
        sta REU_ACR
        pla
        sta REU_CMD
        rts

; ---------------------------------------------------------------------
; reu_detect
;   Detects a 17xx-style REU and measures it.
;
;   Out:     reu_banks = number of 64K banks (0 = no REU, at most 128
;            = 8 MB).
;   Changes: A, X, reu_c, reu_a, reu_len, reu_tmp.
;   Notes:   Writes a tag byte at the start of each bank it probes,
;            so data already in the REU is disturbed.
reu_detect 
        lda #0
        sta reu_banks
        lda #$55
        sta REU_C64LO
        lda #$AA
        sta REU_C64HI
        lda REU_C64LO
        cmp #$55
        bne .no
        lda REU_C64HI
        cmp #$AA
        bne .no
        lda #$AA
        sta REU_C64LO
        lda #$55
        sta REU_C64HI
        lda REU_C64LO
        cmp #$AA
        bne .no
        lda REU_C64HI
        cmp #$55
        bne .no
        lda #<reu_tmp
        sta reu_c
        lda #>reu_tmp
        sta reu_c+1
        lda #0
        sta reu_a
        sta reu_a+1
        sta reu_len+1
        lda #1
        sta reu_len
        ldx #127                ; tag first byte of each bank, high to low
.w      stx reu_tmp
        stx reu_a+2
        lda #CMD_STASH
        jsr reu_dma
        dex
        bpl .w
        ldx #0                  ; count banks until a tag is wrong (wrap)
.r      stx reu_a+2
        lda #CMD_FETCH
        jsr reu_dma
        cpx reu_tmp
        bne .dn
        inx
        bpl .r
.dn     stx reu_banks
.no     rts

; ---------------------------------------------------------------------
; Readers: buffered sequential input. X = reader (0 or 1)

; ---------------------------------------------------------------------
; rd_reset
;   Prepares a reader for a freshly opened file: empty buffer, length
;   and checksum zero.
;
;   In:      X = reader: 0 uses logical file 2 and buffer $1D00, 1
;            uses logical file 3 and buffer $1E00.
;   Changes: A. X and Y are kept.
!zone readers
rd_reset 
        lda #0
        sta rd_cnt,x
        sta rd_idx,x
        sta rd_eof,x
        sta rd_sl,x
        sta rd_sh,x
        sta rd_l0,x
        sta rd_l1,x
        sta rd_l2,x
        lda rd_lfns,x
        sta rd_lfn,x
        lda rd_bufs,x
        sta rd_bufpg,x
        rts
rd_lfns !byte LFN_IN0,LFN_IN1
rd_bufs !byte RBUF0,RBUF1

; ---------------------------------------------------------------------
; rd_byte
;   Returns the next byte of a reader's file, refilling its buffer
;   from disk when empty. Every byte returned is added to the
;   reader's length (rd_l0-2) and 16-bit sum (rd_sl/sh).
;
;   In:      X = reader; its file open and the reader reset.
;   Out:     C=0 and A = byte, or C=1 at the end of the file.
;   Changes: A, Y, rptr. X is kept.
;   Notes:   Aborts on a read error or when RUN/STOP is pressed (via
;            rd_fill).
rd_byte 
        lda rd_idx,x
        cmp rd_cnt,x
        bcc .have
        lda rd_eof,x
        bne .end
        jsr rd_fill
        lda rd_cnt,x
        beq .end
.have   lda rd_bufpg,x
        sta rptr+1
        lda #0
        sta rptr
        ldy rd_idx,x
        lda (rptr),y
        inc rd_idx,x
        pha
        clc
        adc rd_sl,x
        sta rd_sl,x
        bcc .s
        inc rd_sh,x
.s      inc rd_l0,x
        bne .l
        inc rd_l1,x
        bne .l
        inc rd_l2,x
.l      pla
        clc
        rts
.end    sec
        rts

; ---------------------------------------------------------------------
; rd_fill
;   Reads up to 255 bytes from a reader's file into its buffer.
;
;   In:      X = reader.
;   Out:     rd_cnt,x = bytes read (0 if the file was already
;            finished), rd_idx,x = 0, rd_eof,x = 1 once the end of
;            the file was reached; X = reader.
;   Changes: A, Y, rptr, rd_n, rd_cur, rd_st.
;   Notes:   Aborts with I/O ERROR on a read error, or BREAK on
;            RUN/STOP.
rd_fill 
        stx rd_cur
        lda #0
        sta rd_cnt,x
        sta rd_idx,x
        sta rd_n
        lda rd_bufpg,x
        sta rptr+1
        lda #0
        sta rptr
        lda rd_lfn,x
        tax
        jsr CHKIN
        bcc .lp
        jmp ioerr
.lp     jsr CHRIN
        ldy rd_n
        sta (rptr),y
        inc rd_n
        jsr READST
        sta rd_st
        and #$82
        beq .ok
        jmp ioerr
.ok     lda rd_st
        and #$40
        bne .eof
        jsr STOP
        bne .nb
        jmp brk_abort
.nb     lda rd_n
        cmp #255
        bne .lp
        beq .dn
.eof    ldx rd_cur
        lda #1
        sta rd_eof,x
.dn     jsr CLRCHN
        ldx rd_cur
        lda rd_n
        sta rd_cnt,x
        rts

; ---------------------------------------------------------------------
; ioerr
;   Prints the drive status, then aborts with I/O ERROR.
;
;   In:      JMP here (it never returns).
ioerr   jsr CLRCHN
        jsr check_ds
        jsr fatal
        !text "I/O ERROR",0

; ---------------------------------------------------------------------
; brk_abort
;   Aborts with BREAK - STOPPED BY USER.
;
;   In:      JMP here (it never returns).
brk_abort 
        jsr CLRCHN
        jsr fatal
        !text "BREAK - STOPPED BY USER",0

; ---------------------------------------------------------------------
; Writer: buffered output to LFN_OUT, keeps length + 16-bit sum

; ---------------------------------------------------------------------
; wr_reset
;   Prepares the writer: empty buffer, length and checksum zero.
;
;   Changes: A. X and Y are kept.
!zone writer
wr_reset 
        lda #0
        sta wr_n
        sta wr_sl
        sta wr_sh
        sta wr_l0
        sta wr_l1
        sta wr_l2
        rts

; ---------------------------------------------------------------------
; wr_byte
;   Adds one byte to the output file. Bytes are collected in WRBUF
;   and written 256 at a time; length (wr_l0-2) and 16-bit sum
;   (wr_sl/sh) are updated.
;
;   In:      A = byte. Output file (logical file 4) open, writer
;            reset.
;   Changes: Nothing: A, X and Y are kept.
;   Notes:   Aborts on a write error.
wr_byte 
        stx wr_sx
        sty wr_sy
        ldy wr_n
        sta WRBUF,y
        pha
        clc
        adc wr_sl
        sta wr_sl
        bcc .s
        inc wr_sh
.s      inc wr_l0
        bne .l
        inc wr_l1
        bne .l
        inc wr_l2
.l      inc wr_n
        bne .x
        jsr wr_flush            ; 256 bytes
.x      pla
        ldx wr_sx
        ldy wr_sy
        rts

; ---------------------------------------------------------------------
; wr_flush
;   Writes the buffered bytes WRBUF[0 .. wr_n-1] to the output file;
;   wr_n = 0 means all 256.
;
;   In:      wr_n = number of bytes; output file open.
;   Out:     Bytes written. wr_n is left as it was (the caller resets
;            it).
;   Changes: A, X, Y, wr_i.
;   Notes:   Aborts with I/O ERROR if the output cannot be selected.
wr_flush 
        ldx #LFN_OUT
        jsr CHKOUT
        bcc .go
        jmp ioerr
.go     lda #0
        sta wr_i
.lp     ldy wr_i
        lda WRBUF,y
        jsr CHROUT
        inc wr_i
        lda wr_i
        cmp wr_n
        bne .lp
        jsr CLRCHN
        rts

; ---------------------------------------------------------------------
; wr_final
;   Writes whatever is still waiting in the output buffer.
;
;   Out:     Buffer written; wr_n = 0.
;   Changes: A, X, Y, wr_i.
!zone wr_final
wr_final 
        lda wr_n
        beq .x
        jsr wr_flush
        lda #0
        sta wr_n
.x      rts

; ---------------------------------------------------------------------
; close_out
;   Finishes the output file: writes the rest of the buffer, closes
;   the file and checks the drive status.
;
;   Out:     Output file complete and closed.
;   Changes: A, X, Y, wr_i, sptr.
;   Notes:   Aborts with WRITING FAILED if the drive reports an error
;            (e.g. 72,DISK FULL).
!zone close_out
close_out 
        jsr wr_final
        lda #LFN_OUT
        jsr CLOSE
        jsr check_ds
        bcc .x
        jsr fatal
        !text "WRITING FAILED",0
.x      rts

; ---------------------------------------------------------------------
; Stores: a file image held in RAM or REU, read through a 256 byte
; page window.  X = 0 or 4 selects the store; position is pos,x (24 bit).

; ---------------------------------------------------------------------
; st_ram
;   Sets up a store to hold a file in C64 RAM.
;
;   In:      X = store (0 or 4). A = first RAM page to use.
;   Out:     Store may use pages up to $CF; its page cache is empty.
;   Changes: A. X and Y are kept.
!zone stores
st_ram 
        sta st_bplo,x
        lda #0
        sta st_type,x
        sta st_bphi,x
        sta st_limhi,x
        lda #$D0
        sta st_limlo,x
        lda #$FF
        sta st_cphi,x
        rts

; ---------------------------------------------------------------------
; st_reu
;   Sets up a store to hold a file in the REU.
;
;   In:      X = store (0 or 4). A/Y = first REU page, low/high byte
;            (page = 256 bytes, so A/Y = REU address / 256).
;   Out:     Store may use the REU up to its end; its 256-byte window
;            is $1B00 (store 0) or $1C00 (store 4); page cache empty.
;   Changes: A. X and Y are kept.
st_reu 
        sta st_bplo,x
        tya
        sta st_bphi,x
        lda #1
        sta st_type,x
        lda #0
        sta st_limlo,x
        lda reu_banks
        sta st_limhi,x
        lda #WIN0
        cpx #0
        beq .w
        lda #WIN4
.w      sta st_win,x
        lda #$FF
        sta st_cphi,x
        rts

; ---------------------------------------------------------------------
; fetch
;   Reads one byte from a store. RAM stores are read in place; REU
;   stores fetch the 256-byte page holding the byte into their window
;   first, unless it is already there.
;
;   In:      X = store (0 or 4). pos,x (3 bytes) = offset in the
;            file. The offset is not checked: it must be below the
;            loaded length.
;   Out:     A = byte.
;   Changes: A, ptr,x, f_lo, f_hi, the store's cached page; for the
;            REU also reu_c, reu_a, reu_len and the window. X and Y
;            are kept.
fetch 
        lda pos+1,x
        clc
        adc st_bplo,x
        sta f_lo
        lda pos+2,x
        adc st_bphi,x
        sta f_hi
        cmp st_cphi,x
        bne .miss
        lda f_lo
        cmp st_cplo,x
        bne .miss
.hit    lda pos,x
        sta ptr,x
        lda (ptr,x)
        rts
.miss   lda f_lo
        sta st_cplo,x
        lda f_hi
        sta st_cphi,x
        lda st_type,x
        bne .reu
        lda f_lo
        sta ptr+1,x
        jmp .hit
.reu    lda st_win,x
        sta ptr+1,x
        sta reu_c+1
        lda #0
        sta reu_c
        sta reu_a
        sta reu_len
        lda f_lo
        sta reu_a+1
        lda f_hi
        sta reu_a+2
        lda #1
        sta reu_len+1
        lda #CMD_FETCH
        jsr reu_dma
        jmp .hit

; ---------------------------------------------------------------------
; store_load
;   Reads a whole file from a reader into a store, a page at a time,
;   printing a dot every 1K.
;
;   In:      X = store, already set up by st_ram or st_reu. ld_rd =
;            reader, with its file open and the reader reset.
;   Out:     X = store. C=0: whole file loaded; ld_pg = first free
;            page after it. C=1: it did not fit; the store holds the
;            first part (whole pages), the next byte has been read
;            into ld_first, and the reader is positioned after that
;            byte.
;   Changes: A, Y, lptr, ld_st, ld_pg, ld_y, ld_first, REU variables.
;   Notes:   The file's length and checksum are counted by the reader
;            (rd_l0-2, rd_sl/sh).
store_load 
        stx ld_st
        lda #$FF
        sta st_cphi,x
        lda st_bplo,x
        sta ld_pg
        lda st_bphi,x
        sta ld_pg+1
.page   ldx ld_rd
        jsr rd_byte
        bcs .done
        sta ld_first
        ldx ld_st
        lda ld_pg+1
        cmp st_limhi,x
        bcc .room
        bne .ovf
        lda ld_pg
        cmp st_limlo,x
        bcs .ovf
.room   lda #0
        sta lptr
        lda st_type,x
        bne .rw
        lda ld_pg
        bne .ss
.rw     lda st_win,x
.ss     sta lptr+1
        ldy #0
        lda ld_first
        sta (lptr),y
        iny
        sty ld_y
.fill   ldx ld_rd
        jsr rd_byte
        bcs .part
        ldy ld_y
        sta (lptr),y
        iny
        sty ld_y
        bne .fill
        jsr .flush              ; full page
        inc ld_pg
        bne .p2
        inc ld_pg+1
.p2     lda ld_pg
        and #3
        bne .page
        lda #'.'
        jsr CHROUT
        jmp .page
.part   jsr .flush
        inc ld_pg
        bne .done
        inc ld_pg+1
.done   ldx ld_st
        lda #$FF
        sta st_cphi,x
        clc
        rts
.ovf    sec
        rts
.flush  ldx ld_st
        lda st_type,x
        beq .fx
        lda st_win,x
        sta reu_c+1
        lda #0
        sta reu_c
        sta reu_a
        sta reu_len
        lda #1
        sta reu_len+1
        lda ld_pg
        sta reu_a+1
        lda ld_pg+1
        sta reu_a+2
        lda #CMD_STASH
        jsr reu_dma
.fx     rts

; ---------------------------------------------------------------------
; reopen
;   Closes a reader's file and opens it again, so it can be read from
;   the start.
;
;   In:      X = reader; its name is in the name slot of the same
;            number.
;   Out:     X = reader; file open; reader reset.
;   Changes: A, Y, tmp3, sptr, OPNBUF.
;   Notes:   Aborts on a drive error.
!zone reopen
reopen 
        stx tmp3
        lda rd_lfns,x
        jsr CLOSE
        ldx tmp3
        lda rd_lfns,x
        ldy #0
        jsr open_file           ; name slot = reader number
        ldx tmp3
        jmp rd_reset

; ---------------------------------------------------------------------
; prwhere
;   Prints where a store keeps its file: "RAM" or "REU".
;
;   In:      X = store (0 or 4).
;   Changes: A, Y, sptr.
!zone where
prwhere 
        lda st_type,x
        bne .r
        jsr pinl
        !text "RAM",0
        rts
.r      jsr pinl
        !text "REU",0
        rts
