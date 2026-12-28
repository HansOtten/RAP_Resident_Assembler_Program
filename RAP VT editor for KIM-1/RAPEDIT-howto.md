# RAPEDIT: editor and assembler for the KIM-1

Write, assemble and run 6502 programs on the KIM-1 itself. RAPEDIT is a full screen editor (KIMEDIT) and a one-pass assembler, the Resident Assembler Program (RAP) of the JOLT computer, adapted to the KIM-1.

[![Watch the video](https://img.youtube.com/vi/2j31Yd3E4R8/hqdefault.jpg)](https://youtu.be/NncnTo_lr7Y)  
Click on the image above to watch a demo on youtube. 

## What you need

- A KIM-1, clone or the KIM-1 Simulator, with RAM from `$2000` to `$DFFF`
- A VT100 compatible terminal, 80 x 24, on the TTY interface

## Start

1. Load `RAPEDIT.BIN` at `$5000`.
2. In the KIM monitor type `5000` space `G`. The menu appears:

| Key | What it does |
|---|---|
| `E` | edit the text |
| `A` | assemble, show only the lines with errors |
| `L` | assemble with listing and symbol table |
| `Q` | back to the KIM monitor |

The first time, press `E` and then `^N` and `Y` in the editor, to start with an empty text. After `Q`, start again with `5000 G`; your text is still there.

## Your first program

Press `E` and type this. Lines without a label start with a space.

```
; HELLO FOR THE KIM-1
 .ORG $2000
OUTCH = $1EA0
START LDX #0
LOOP LDA TEXT,X
 BEQ DONE
 STX SAVEX
 JSR OUTCH
 LDX SAVEX
 INX
 BNE LOOP
DONE JMP $1C4F
SAVEX .RES 1
TEXT .BYTE $0D,$0A,'HELLO KIM-1',0
```

Press `^Q`, then `A`. It must say `0000 errors`. Press `Q` and run the program with `2000` space `G`.

## The editor

`^A` means Ctrl-A.

| Key | What it does |
|---|---|
| Arrows, or `^E` `^X` `^S` `^D` | up, down, left, right |
| Home, End, or `^A` `^Z` | begin, end of the line |
| PgUp, PgDn, or `^U` `^P` | page up, down |
| `^T` `^Y` | begin, end of the text |
| Backspace, Del | delete before, under the cursor |
| Ins, or `^J` | insert or overwrite: `INS` or `OVR` on the last row |
| `^B`, then move | select; `^B` again stops |
| `^C` `^K` `^V` | copy, cut, paste |
| `^F` `^G` | find, find next |
| `^R` | replace, from the cursor to the end |
| `^W` | save: store the text in the text area at `$8000`, no question |
| `^O` | load a text from another address in memory, replaces the text |
| `^N` | new text |
| `^L` | go to a line, asks for the number; only Return draws the screen again |
| `^Q` | back to the menu, stores the text too |

In a question, Return is ready and `^C` stops. Some terminals do not send Home, End, PgUp, PgDn, Ins or Del; then use the Ctrl keys.

## The assembler

A line is: `LABEL OPCODE OPERAND comment`. A line that starts with `;` is a comment.

| Directive | What it does |
|---|---|
| `.ORG $2000` | start address, `$0200` if there is none |
| `NAME = $1234` | give a name a value, with a space before the `=` |
| `.BYTE 1,$0D,'TEXT'` | bytes and strings |
| `.WORD $1234,NAME` | 16 bit values, low byte first |
| `.RES 10` | reserve bytes |
| `.END` | end, not required |

- Numbers: `$1F` hexadecimal, `31` decimal, `'A` a character.
- Write the accumulator as `A`: `ASL A`.
- Lower case is allowed. It counts as upper case, except between quotes.
- Not possible: expressions such as `NAME+1`, `*` for the current address, binary numbers.
- Define page zero names at the top, before you use them. Otherwise RAP uses absolute addressing.

A line with an error is shown with its line number and a letter. To go there, press `E` in the menu, then `^L`, type the number and press Return.

| Flag | Meaning |
|---|---|
| `M` | name defined twice |
| `U` | unknown opcode |
| `O` | addressing mode not possible, or a name that must be defined first |
| `S` | syntax error or value too large |
| `R` | branch too far |
| `*` | no memory: the symbol table is full, or the program would overwrite RAPEDIT |

`Undefined` shows names that are used but not defined.

## Memory

| Address | What is there |
|---|---|
| `$0200`-`$13FF` | free, if you have RAM there |
| `$2000`-`$4FFF` | free, for programs and texts to load with `^O` |
| `$5000`-`$6C23` | RAPEDIT |
| `$6C24`-`$77FF` | symbol table, about 700 names |
| `$7800`-`$7FFF` | cut and paste buffer |
| `$8000`-`$DFFF` | the text, 24K |

While assembling, RAP uses page zero `$AD`-`$E0`.

## Save on tape or disk

1. In the editor press `^W`. It shows where the text is, such as `Saved 8000-80C6`. The last byte is a `$00` and belongs to the file.
2. Go to the KIM monitor with `^Q` and `Q`, and save that part of memory as you always do.

To get it back, load it at `$8000`, start with `5000 G` and press `E`.

- Did you type more after `^W`? Press `^W` or `^Q` again before you save the memory. While you edit, the text is not in one piece.
- With a large text, over 12K, the cursor can move to the end after `^W`.
- A text file from a PC, with CR or CR LF, can be used too. Load it at a free address, for example `$2000`, with a `$00` behind it. Then press `^O` in the editor and type `2000`. This also removes the line feeds.

## Tips

- The KIM-1 cannot receive while it sends. Do not type too fast at a low baud rate, and use a delay for each character and line when you paste text.
- A crash of your program can damage the text. Save it on tape or disk before you run something new; `^W` alone is not enough.
- Other memory? Change the addresses at the top of `RAPEDIT.ASM` and assemble it with [PTASM](https://github.com/HansOtten/ptasm):

```
ptasm -65 -b RAPEDIT.ASM RAPEDIT.BIN
```
