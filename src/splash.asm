; =====================================================================
;  splash.asm  -  PRD LABS title screen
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
;  Shows the PRD LABS logo (multicolor emblem + hi-res wordmark, built
;  from a custom character set) until a key is pressed or ~4 seconds
;  pass.  It runs before anything else, so it may live at $1900+ (the
;  area the program later uses for buffers).  It only writes to the
;  screen, colour RAM, $3800-$3FFF and zero page $02, $FB-$FE.
;
;  Each program defines splash_title (ASCII, 0-terminated).
;
;  This code is GPL-3.0-or-later.  The logo data it shows
;  (splash_data.asm) is not: see TRADEMARKS.md.
; =====================================================================

SPL_CHARSET = $3800             ; custom chars: 0-63 ROM copy, 64+ logo
GETIN       = $FFE4
SCREEN      = $0400

!source "splash_data.asm"        ; logo characters and maps

; ---------------------------------------------------------------------
; splash
;   Shows the PRD LABS title screen: copies the ROM font (characters
;   0-63) and the logo characters to $3800, draws the emblem, the
;   wordmark and the text lines, switches to multicolour characters
;   and waits for a key or about 4 seconds (255 jiffies).
;
;   In:      Called from entry before anything else. splash_title =
;            the program's name line (ASCII, 0-terminated).
;   Out:     Normal character mode back ($D016 multicolour off, $D018
;            restored); keyboard buffer empty. The screen still holds
;            the logo codes until the program clears it.
;   Changes: A, X, Y, $02, $FB-$FE, screen RAM, colour RAM,
;            $3800-$3FFF, $D020-$D023.
;   Notes:   Lives at $1900+ and must only run once, at start-up.
!zone splash
splash
        lda #0
        sta $C6                 ; empty keyboard buffer
        lda $D018
        sta $02
        sei                     ; copy ROM font chars 0-63 (letters,
        lda #$33                ; digits, punctuation)
        sta $01
        ldx #0
.f      lda $D000,x
        sta SPL_CHARSET,x
        lda $D100,x
        sta SPL_CHARSET+$100,x
        inx
        bne .f
        lda #$37
        sta $01
        cli
        lda #<logo_chars        ; logo chars -> screen code 64 onwards
        sta $FB
        lda #>logo_chars
        sta $FC
        lda #<(SPL_CHARSET+$200)
        sta $FD
        lda #>(SPL_CHARSET+$200)
        sta $FE
        ldx #(LOGO_NCHARS*8+255)/256
        ldy #0
.c      lda ($FB),y
        sta ($FD),y
        iny
        bne .c
        inc $FC
        inc $FE
        dex
        bne .c
        ldx #0                  ; clear screen, colour white
.cl     lda #32
        sta SCREEN,x
        sta SCREEN+$100,x
        sta SCREEN+$200,x
        sta SCREEN+$2E8,x
        lda #1
        sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DAE8,x
        inx
        bne .cl
        ; emblem: rows 0..13, centred
        lda #<logo_emap
        sta .bm+1
        lda #>logo_emap
        sta .bm+2
        lda #<logo_ecol
        sta .bc+1
        lda #>logo_ecol
        sta .bc+2
        lda #<(SCREEN+0*40+(40-LOGO_EW)/2)
        sta $FD
        lda #>(SCREEN+0*40+(40-LOGO_EW)/2)
        sta $FE
        lda #LOGO_EW
        sta $FC
        lda #LOGO_EH
        jsr .blk
        ; wordmark: rows 15..17, centred, colour table = all white
        lda #<logo_wmap
        sta .bm+1
        lda #>logo_wmap
        sta .bm+2
        lda #<.white
        sta .bc+1
        lda #>.white
        sta .bc+2
        lda #<(SCREEN+15*40+(40-LOGO_WW)/2)
        sta $FD
        lda #>(SCREEN+15*40+(40-LOGO_WW)/2)
        sta $FE
        lda #LOGO_WW
        sta $FC
        lda #LOGO_WH
        jsr .blk
        ; text lines
        lda #<splash_title
        ldy #>splash_title
        ldx #19
        jsr .line
        lda #<.copy
        ldy #>.copy
        ldx #21
        jsr .line
        lda #<.gpl
        ldy #>.gpl
        ldx #22
        jsr .line
        lda #<.key
        ldy #>.key
        ldx #24
        jsr .line
        ; VIC: black, multicolor text, our charset
        lda #0
        sta $D020
        sta $D021
        lda #LOGO_D022
        sta $D022
        lda #LOGO_D023
        sta $D023
        lda $02
        and #$F0
        ora #$0E                ; chars at $3800
        sta $D018
        lda $D016
        ora #$10
        sta $D016
        ; wait for a key or 255 jiffies
        lda #0
        sta $FB
        lda $A2
        sta $FC
.w      jsr GETIN
        cmp #0
        bne .done
        lda $A2
        cmp $FC
        beq .w
        sta $FC
        inc $FB
        bne .w
.done   lda $D016
        and #$EF
        sta $D016
        lda $02
        sta $D018
        lda #0
        sta $C6
        rts

; ---------------------------------------------------------------------
; .blk
;   Draws a rectangle of characters from a map table and a colour
;   table.
;
;   In:      A = number of rows. $FC = width. $FD/$FE = screen
;            address of the top left. The map and colour table
;            addresses are patched into the operands of .bm and .bc
;            (self-modifying code).
;   Out:     Characters and colours stored; $FD/$FE moved down by the
;            rows drawn.
;   Changes: A, X, Y, $FB, $FD, $FE.
;   Notes:   At most 256 characters per call (X indexes the tables).
.blk    sta $FB
        ldx #0
.br     ldy #0
.bm     lda $FFFF,x
        sta ($FD),y
        lda $FE
        pha
        clc
        adc #>($D800-SCREEN)
        sta $FE
.bc     lda $FFFF,x
        sta ($FD),y
        pla
        sta $FE
        inx
        iny
        cpy $FC
        bne .bm
        lda $FD
        clc
        adc #40
        sta $FD
        bcc .bn
        inc $FE
.bn     dec $FB
        bne .br
        rts

; ---------------------------------------------------------------------
; .line
;   Prints one line of text, centred, in the ROM font.
;
;   In:      A/Y = address (low/high) of an ASCII string,
;            0-terminated, upper case, at most 40 characters. X =
;            screen row (0-24).
;   Out:     Screen codes stored in the row.
;   Changes: A, X (= 0), Y, $FB-$FE.
;   Notes:   Sets no colours: it relies on colour RAM being white
;            already.
.line   sta $FB
        sty $FC
        lda #<SCREEN
        sta $FD
        lda #>SCREEN
        sta $FE
.rw     cpx #0                  ; $FD = SCREEN + row*40
        beq .rd
        lda $FD
        clc
        adc #40
        sta $FD
        bcc .rn
        inc $FE
.rn     dex
        jmp .rw
.rd     ldy #0                  ; length -> centre column
.ln     lda ($FB),y
        beq .lz
        iny
        bne .ln
.lz     tya
        eor #$FF
        sec
        adc #40                 ; 40 - len
        lsr
        clc
        adc $FD
        sta $FD
        bcc .lc
        inc $FE
.lc     ldy #0
.lp     lda ($FB),y
        beq .lx
        cmp #$40
        bcc .ls
        cmp #$60
        bcs .ls
        sbc #$3F                ; C=0 here: subtract $40 -> screen code
.ls     sta ($FD),y
        iny
        bne .lp
.lx     rts

.copy   !text "(C) 2026 PRD LABS",0
.gpl    !text "FREE SOFTWARE: GPL V3+, NO WARRANTY",0
.key    !text "PRESS ANY KEY",0
.white  !fill LOGO_WW*LOGO_WH,1

