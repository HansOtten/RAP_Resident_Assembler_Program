# RAP_Resident_Assembler_Program

RAP for Jolt and KIM, original, fixed and VT100 fullscreen editor
RAP - Resident Assembler Program for the KIM-1  

Made from RAPFIX.ASM, the bug fixed version of the JOLT / TIM
Resident Assembler Program (Super Jolt CP110 ROM).  
Changes for the KIM-1 are marked KIM.

Load at $2000, start: 2000 G from the KIM monitor, TTY mode.  
RAP goes back to the KIM monitor after .END or 'MEM'.

One-pass assembler. Source is read from the console (keyboard
or paper tape reader), the object code goes straight into RAM
at the .ORG address, the listing goes to the console.

Listing trick: before reading a line RAP prints 16 columns
(blanks, error flag, blank) and a LF only. The terminal echo
prints the source from column 16 onafter the CR RAP prints
address and object code in columns 0-15 of the same line.
At most three object bytes are printed per line.

Error flags: M multiply defined, S operand size / syntax,
O improper operand (addressing mode), U unknown opcode,
R branch out of range.

Line buffer: the stack page. S is reset to $FF for each line,
the characters are pushed with PHA and read back with
LDA (LINPTR),Y / DEC LINPTR from $01FF downward.

Symbol table: from the top of RAM downward, sorted, prefix
compressed. Each name byte holds a 6 bit character (ASCII
AND $3F) plus two flags:  
  bit 7  branch point, a later entry may back up to here  
  bit 6  first byte of an entry: back up to the last branch  
         point and replace the name from there  
A name is followed by a type byte with bits 7 and 6 set:  
  $EE hi lo            defined symbol, value  
  $EF hi lo ... 0 0    undefined symbol, list of   
                       that refer to it, ended by 0,0  
The table ends with $7F ($3F while still empty), $FF,$FF.  
The mnemonic table OPTAB uses the same format with a type 
byte $C0+class and a one byte base opcode.

Forward references: the operand address is added to the list
of the undefined symbol, the object gets a placeholder byte
(0 = branch, 1 = byte, 2 = word). When the label is defined
the list is worked off and the object code is patched.

Fixes against the Super Jolt ROM, from RAPFIX.ASM (marked FIX):  
1 .RES adds the low bytes first (the carry was lost, a .RES
  across a page gave a PC $100 too low).  
2 Memory full test: stops when less than $17 bytes are free
  (was inverted: stopped 256 bytes early, missed the last $17).  
3 LABEL = value: forward references to LABEL get the value
  (were patched with the address of the equate line). An
  equate without a label or with 'M' is ignored (overwrote
  the previous label).  
4 Branches to a number work (target came from the last
  symbol looked up).  
5 LDA/STA/... zp,Y with a zero page value use abs,Y (gave 'O'
  and a zp,X opcode)LDX/STX keep zp,Y.  
6 #value > 255 gives 'S' (high byte dropped silently).  
7 .END with an empty symbol table prints nothing (garbage).  
8 A label alone on a line: no more '00 U' and stray character.  
9 LABEL =5 (no space after =) works. It gave 'U' and left the  
  label half defined, which garbled the symbol table.  
10 .BYTE 'TEXT',0 stores the 0: everything after a string was
  ignored.
Still as in the original: forward referenced zero page labels
assemble as absolute.

Changes for the KIM-1 (marked KIM):  
1 Characters with GETCH and OUTCH of the KIM monitor, X and Y are  
  saved. The DEMON routines RAP used are in this source now.  
  The KIM hardware echoes the input, as RAP needs.  
2 Page zero moved from $DD-$FF to $AD-$CF: the KIM monitor uses  
  $EF-$FF, also in GETCH and OUTCH.  
3 RAP runs in RAM. LOOKUP does not insert an unknown opcode   
  OPTAB, and an implied opcode clears FWDREF: both wrote in OPTAB,  
  which did nothing in ROM.  
4 MEMSIZ was in Tiny BASIC. The new one starts behind RAP, does  
  not change the memory and stops at RAMEND. The symbol table  
  is at the top of that RAM.  
5 'MEM' and stop when the memory is full, when the symbol table  
  comes too close to RAP, or when PC is inside RAP.  
6 No reader control bit. DC1 and DC3 are still sent.  
7 JMP to the KIM monitor, was BRK.  
8 An undefined symbol after = .ORG or .RES gives 'O'. It corrupted  
  the symbol table or the object code.  

Do not use $AD-$D3 in page zero for data that must be there
during assembly. Programs can start at $0200 or behind RAP.
