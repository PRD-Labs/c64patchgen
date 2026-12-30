# PRD LABS PATCH TOOLS: binary diff and patch for the Commodore 64

**PATCHGEN 1.2 / PATCHAPPLY 1.2. Copyright (C) 2026 PRD LABS. Licensed under the GNU GPL, version 3 or later. The PRD LABS name and logo are not covered by the GPL: see [`TRADEMARKS.md`](TRADEMARKS.md).**

![PRD LABS logo as rendered in C64 characters](title_screen.png)

Two 6502 machine-language programs (ACME assembler syntax):

| Program | Asks for | Writes |
|---|---|---|
| `PATCHGEN` | original file, modified file, patch file name | new patch file (SEQ) |
| `PATCHAPPLY` | original file, patch file, output file name | new modified file (PRG) |

```
LOAD"PATCHGEN",8
RUN
```

Both start with a `10 SYS2061` line, so `RUN` works. They use the last-used drive (`$BA`, default 8).

Each program opens on the PRD LABS title screen: the logo emblem in multicolor characters, the wordmark in hi-res characters, the program name and copyright line. Press any key, or wait about 4 seconds. The program then runs in PRD LABS colours (black screen, white text) under a colour header line. Your original screen colours and character set (upper or lower case) are restored on exit.

## Non-destructive by design
* Input files are only ever opened for reading.
* Output files are opened as new files (`NAME,S,W` / `NAME,P,W`), never with `@0:`. If the name already exists the drive reports `63,FILE EXISTS`. The program prints that and stops, so nothing is overwritten.
* Every OPEN is followed by a drive-status check, and any error aborts cleanly. All files are closed, BASIC ROM and zero page `$02-$8F` are restored, and you return to BASIC.
* To force a file type, include it in the name: `NEWGAME,S` writes a SEQ file instead of PRG.
* RUN/STOP aborts at any time.

## Patch format
All multi-byte values are little-endian. The patch keeps a *cursor* (an offset into the file being rebuilt).

| Bytes | Meaning |
|---|---|
| any byte except `$80` | data: write this byte at the cursor, cursor + 1 |
| `$80 $80` | literal `$80` data byte |
| `$80 $08 aa` | cursor := `aa` (8-bit offset from start of file) |
| `$80 $10 aa aa` | cursor := 16-bit offset |
| `$80 $20 aa aa aa aa` | cursor := 32-bit offset |
| `$80 $40 ss ss ss ss ll ll` | **block move** (extension): copy `l` bytes from the *original* at offset `s` to the cursor, cursor + `l` |
| `$80 $FF nn nn nn nn oo oo oo oo ms ms os os` | **end** (extension): modified length, original length, 16-bit byte sums of modified and original |

Rules:
* Offsets only ever increase.
* Any bytes the cursor jumps over are copied unchanged from the original at the same offset.
* The end record supplies the unchanged tail and the final length, so files that shrink or grow both work.
* PATCHGEN always picks the smallest address form (8, 16 or 32-bit).
* A run of up to 3 unchanged bytes between two changes is sent as data, because that is cheaper than a new address record.

The end record lets PATCHAPPLY report whether you gave it the right original (`MATCHES PATCH` or `NOT THE FILE THIS PATCH WAS MADE FOR`). It also verifies the result's length and checksum (`VERIFIED OK`).

## Relocated-block detection (the bonus)
When both files are in memory (REU or RAM), PATCHGEN finds code that you moved, and code shifted by an insertion or deletion. A matched block becomes an 8-byte `$80 $40` move record instead of being re-sent byte by byte.

1. **Index the original.** It builds a 4096-entry table using a rolling hash over every 8-byte window. The hash is the cyclic-polynomial ("buzhash") kind, so sliding the window costs a rotate and two XORs. To keep the table useful on big files, only every Nth position is indexed, so the table holds roughly one entry per slot. N is 1 for files under 4 KB, 16 near 64 KB, and 64 for a full 1541 disk.
   * For an original under 64 KB the table lives in C64 RAM.
   * For an original of 64 KB or more, each entry needs a third byte. Those bytes go in a 4 KB table in the REU, straight after the two files.
2. **Two candidates per changed byte.** At every byte that differs from the original at the same offset, it tries:
   * the *same displacement as the last move*, which catches everything after an insertion or deletion immediately;
   * the hash-table hit for the next 8 bytes.
3. **Verify and extend.** Each candidate is compared byte by byte as far as it matches (up to 65535 bytes). A match of 12 bytes or more becomes a move record.

Results from the test runs:

| Change | Original size | Patch size |
|---|---|---|
| 20 bytes inserted into a 50 KB file | 50 KB | 72 bytes (one move) |
| 2 KB block relocated to the other end of a 50 KB file | 50 KB | 51 bytes |
| 600-byte block relocated, plus two byte edits | 6 KB | 49 bytes |

## REU / memory use
At start-up both programs detect a 1700/1764/1750-style REU (including REU emulation on cartridges such as the Ultimate 1541-II+, or in VICE) and measure it, up to 8 MB. They then pick the best place to hold the files:

| | PATCHGEN | PATCHAPPLY |
|---|---|---|
| REU present | original → REU; modified → REU after it, or C64 RAM if the REU is full | original → REU |
| no REU | both into C64 RAM `$4000-$CFFF` (36 KB total) | original into C64 RAM `$2000-$CFFF` (44 KB) |
| doesn't fit | **streaming**: both files read side by side; works for any size, but no block moves | **partly in memory**: the first 44 KB (or the REU's size) stays in memory and the rest is read from disk on demand. **Every patch works, including block moves.** |

**PATCHAPPLY never needs an REU.** When the original is bigger than memory, bytes beyond the in-memory part are read from the still-open original file:
* reading forward skips ahead;
* reading backward (a move whose source is behind the read point) reopens the original and reads forward from the start. Each rewind prints `<` and the total is reported as `REWINDS:`.

Moves after an insertion or deletion always read forward, so they never rewind. Only blocks moved from late in a big file to earlier positions cause rewinds. Each rewind costs a re-read up to that point, about 2 minutes per 50 KB on a stock 1541.

PATCHGEN needs the REU (or both files fitting in 36 KB of RAM) to *find* moved blocks. Without it, it still makes a correct patch, just without move records.

REU data is read through a 256-byte page cache, so access is mostly plain RAM reads with one DMA per page. BASIC ROM is switched out while the programs run and switched back in on exit.

Note: REU size detection writes one byte at the start of each 64 KB bank, so anything you had parked in the REU will be disturbed.

## Limits
* Files up to 16 MB (24-bit internally; 32-bit fields in the format).
* Block-move *detection* (PATCHGEN) needs both files held in REU or RAM.
  * Without an REU that means both files together fit in 36 KB of RAM.
  * With an REU, originals of any size work, as long as 4 KB of REU is left free after both files for the index. If it isn't, PATCHGEN prints `NO REU ROOM FOR INDEX: BLOCK MOVES OFF` and still makes a correct patch, just without move records.
  * On big originals the index covers every Nth position, so a moved block is spotted up to N-1 bytes after it starts. Those bytes go into the patch as data, and very short moved blocks may be missed. N is 16 near 64 KB and 64 for a full 1541 disk.
* Applying moves (PATCHAPPLY) works with any amount of memory.
* The 1541 handles the 3 open files plus the command channel. When the files fit in memory, the inputs are closed right after loading.
* Speed: stock KERNAL serial I/O (about 400 bytes/s) dominates. On a 50 KB file the CPU side of PATCHGEN takes about 10M instructions (roughly 30 s at 1 MHz), and reading the two files takes a few minutes. JiffyDOS or other fast-serial ROMs help a lot.

## Branding / title screen
* `tools/logo2c64.py` converts the PRD LABS logo image into a custom character set:
  * a 12 x 14 character multicolor emblem: white and light blue are shared colours, and red or green is set per character;
  * a 24 x 3 character hi-res wordmark.
  The output is `src/splash_data.asm` (170 characters).
* `src/splash.asm` shows it.
* The title screen runs before anything else and uses `$3800-$3FFF` for the character set only while it is visible, so it costs no working memory.
* It adds about 2.4 KB to each program, roughly 6 extra seconds of loading on a stock 1541.

## Building
```
acme -f cbm -o patchgen.prg   patchgen.asm
acme -f cbm -o patchapply.prg patchapply.asm
```
Run these from the `src` folder (`common.asm`, `splash.asm` and `splash_data.asm` are pulled in with `!source`). The main code (up to the `code_end` label) must end below `$1900`. Currently it ends at `$1683` for PATCHGEN and `$13FD` for PATCHAPPLY. The title-screen code and data after it only run once at start-up, before that memory is reused.

## How it was tested
No real C64 or VICE was available, so the programs were tested in a purpose-built harness (`tools/`):
* a 6502 emulator with KERNAL I/O traps, 1541-style error channel behaviour (62/63) and a 17xx REU emulation;
* a small ACME-subset assembler;
* an independent Python decoder for the patch format.

Cases covered:
* edits, `$80` bytes, appends, truncation and empty/tiny files;
* insertions, relocations and 12 randomised fuzz files;
* REU of 128/256/512 KB, the RAM-only path and the streaming path in both programs;
* 70 KB files with 32-bit offsets;
* overwrite refusal, missing files and a wrong original;
* move patches applied without an REU to a 60 KB original, so move sources lie beyond the 44 KB held in RAM, including a backward move that forces a rewind;
* move detection on originals over 64 KB (`tools/test_big.py`): a block moved from offset 90 KB to 10 KB in a 100 KB file, an insertion in a 70 KB file, and an REU too full for the index.

Every result was byte-identical, and every patch decoded correctly with the independent decoder.

The emulator can't confirm real-hardware details, such as how the KERNAL screen editor ends a typed line or serial-bus timing. Please give it a first run on a scratch disk, or in VICE.

## Licence
Copyright (C) 2026 PRD LABS

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <https://www.gnu.org/licenses/>.

The full licence text is in [`LICENSE`](LICENSE). Every source file carries the identifier `SPDX-License-Identifier: GPL-3.0-or-later`.

### PRD LABS name and logo
The PRD LABS name and logo stay the property of PRD LABS and are **not** licensed under the GPL. This applies to `tools/prd_labs_logo.jpg`, `title_screen.png`, `src/splash_data.asm`, and the logo as built into the programs. This is an additional term under section 7(e) of GPLv3.

You may redistribute unmodified copies with the logo. A modified version must remove or replace the logo and title screen, and must not present itself as a PRD LABS release. See [`TRADEMARKS.md`](TRADEMARKS.md) for the details.
