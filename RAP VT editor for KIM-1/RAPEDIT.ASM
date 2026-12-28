;*****************************************************************
;
;  RAPEDIT - RAP with the full screen editor KIMEDIT, for the KIM-1
;
;  Made from RAPKIM.ASM, the KIM-1 version of the JOLT / TIM
;  Resident Assembler Program. RAP reads the source from the text
;  area of the editor. Changes against RAPKIM are marked MEM.
;
;  This is the complete program: menu, RAP and the editor KIMEDIT.
;  Load at $5000, start: 5000 G from the KIM monitor, TTY mode.
;  The menu:
;    E   edit the text, ^Q in the editor comes back to the menu
;    A   assemble, print only the lines with errors
;    L   assemble with listing and symbol table
;    Q   to the KIM monitor
;
;  Memory
;    $5000 RAPORG  this program, the editor is the last part of it
;    EDLAST        symbol table, up to CLPBEG
;    $7800 CLPBEG  cut and paste area
;    $8000 TXTBEG  the text, up to TXTLIM
;    program       $0200-$4FFF where there is RAM. RAP does not
;                  store in RAPORG up to TXTLIM
;  RAPORG, CLPBEG and TXTLIM must be at the begin of a page.
;
;  One-pass assembler, the object code goes straight into RAM at
;  the .ORG address. Without .ORG it starts at $0200.
;  Lower case is accepted, it counts as upper case except between
;  quotes. .END is not needed, the end of the text is enough.
;
;  A line with an error is printed as: line number, error flag,
;  source. Flag * is: no memory there or symbol table full.
;
;  Listing trick: before reading a line RAP prints 16 columns
;  (blanks, error flag, blank) and a LF only. The source follows
;  from column 16 on; after the CR RAP prints
;  address and object code in columns 0-15 of the same line.
;  At most three object bytes are printed per line.
;
;  Error flags: M multiply defined, S operand size / syntax,
;  O improper operand (addressing mode), U unknown opcode,
;  R branch out of range.
;
;  Line buffer: the stack page. S is reset to $FF for each line,
;  the characters are pushed with PHA and read back with
;  LDA (LINPTR),Y / DEC LINPTR from $01FF downward.
;
;  Symbol table: from the top of RAM downward, sorted, prefix
;  compressed. Each name byte holds a 6 bit character (ASCII
;  AND $3F) plus two flags:
;    bit 7  branch point, a later entry may back up to here
;    bit 6  first byte of an entry: back up to the last branch
;           point and replace the name from there
;  A name is followed by a type byte with bits 7 and 6 set:
;    $EE hi lo            defined symbol, value
;    $EF hi lo ... 0 0    undefined symbol, list of addresses
;                         that refer to it, ended by 0,0
;  The table ends with $7F ($3F while still empty), $FF,$FF.
;  The mnemonic table OPTAB uses the same format with a type
;  byte $C0+class and a one byte base opcode.
;
;  Forward references: the operand address is added to the list
;  of the undefined symbol, the object gets a placeholder byte
;  (0 = branch, 1 = byte, 2 = word). When the label is defined
;  the list is worked off and the object code is patched.
;
;  Fixes against the Super Jolt ROM, from RAPFIX.ASM (marked FIX):
;  1 .RES adds the low bytes first (the carry was lost, a .RES
;    across a page gave a PC $100 too low).
;  2 Memory full test: stops when less than $17 bytes are free
;    (was inverted: stopped 256 bytes early, missed the last $17).
;  3 LABEL = value: forward references to LABEL get the value
;    (were patched with the address of the equate line). An
;    equate without a label or with 'M' is ignored (overwrote
;    the previous label).
;  4 Branches to a number work (target came from the last
;    symbol looked up).
;  5 LDA/STA/... zp,Y with a zero page value use abs,Y (gave 'O'
;    and a zp,X opcode); LDX/STX keep zp,Y.
;  6 #value > 255 gives 'S' (high byte dropped silently).
;  7 .END with an empty symbol table prints nothing (garbage).
;  8 A label alone on a line: no more '00 U' and stray character.
;  9 LABEL =5 (no space after =) works. It gave 'U' and left the
;    label half defined, which garbled the symbol table.
;  10 .BYTE 'TEXT',0 stores the 0: everything after a string was
;    ignored.
;  Still as in the original: forward referenced zero page labels
;  assemble as absolute.
;
;  Changes for the KIM-1 (marked KIM): see RAPKIM.ASM
;
;  Changes for the editor (marked MEM):
;  1 RDLINE reads the source from memory. No backslash to cancel a
;    line, no DC1 and DC3.
;  2 Menu, error count, print only the errors (MUTE in WRT).
;  3 No MEMSIZ: the symbol table is below the cut and paste area.
;  4 STOBYT does not store in RAP, the editor and the text.
;
;  Do not use $AD-$E0 in page zero for data that must be there
;  during assembly.
;
;  Build: ptasm -65 -x3 -g1 -s -l "RAPEDIT.ASM" "RAPEDIT.pap"  "RAPEDIT.lst" "RAPEDIT.sym"
;
;*****************************************************************
;
;  Settings
;
RAPORG  .EQU    $5000        ;start of this program
CLPBEG  .EQU    $7800        ;cut and paste area
CLPLIM  .EQU    $8000        ;last byte + 1
TXTBEG  .EQU    $8000        ;text area, first byte
TXTLIM  .EQU    $E000        ;last byte + 1
INSLIN  .EQU    0            ;editor: how Return moves the rows below
                             ;0: print them again, always works, slow
                             ;1: ESC [1L, all newer terminals
                             ;2: ESC M, a real VT100
EDZP    .EQU    $D4          ;editor: page zero, 18 bytes, is restored
;
;  KIM-1
;
SBD     .EQU    $1742        ;bit 0 = 0 suppresses the echo
KIMGET  .EQU    $1E5A        ;read a character, changes Y
KIMPUT  .EQU    $1EA0        ;print a character, changes Y
KIMMON  .EQU    $1C4F        ;start of the monitor
;
; RAP page zero, $AD-$E0. $30 lower than in the
; TIM version, except RAMPTR and SYMTOP
;
RAMPTR  .EQU    $D0          ;pointer for MEMSIZ (lo)
SYMTOP  .EQU    $D1          ;page above RAM = top of symbols
TEMP    .EQU    $AD          ;scratch
TYPSAV  .EQU    $AE          ;type byte while skipping an entry
LABPTR  .EQU    $AF          ;value of label on this line (AF/B0)
ERRFLG  .EQU    $B1          ;error flag for listing (' ' = none)
BYTCNT  .EQU    $B2          ;object bytes still to list
RMARK   .EQU    $B4          ;flag bits for a table insert
CLASS   .EQU    $B5          ;opcode class, JMP (CLASS) vector lo
OPCODE  .EQU    $B6          ;opcode being built, vector hi
FWDREF  .EQU    $BD          ;<>0: operand was a forward ref
PCL     .EQU    $BE          ;location counter lo
PCH     .EQU    $BF          ;location counter hi
NAMPTR  .EQU    $C0          ;name buffer pointer $01xx (C0/C1)
VALL    .EQU    $C2          ;operand value lo
VALH    .EQU    $C3          ;operand value hi, base opcode
SAVPTR  .EQU    $C4          ;saved table pointer (C4/C5)
TBLPTR  .EQU    $C6          ;table pointer (C6/C7)
STKSAV  .EQU    $C8          ;saved S during lookup, counter
DEPTH   .EQU    $C9          ;depth of table byte in lookup
FLAGS   .EQU    $CA          ;flags for a new entry
CHR6    .EQU    $CB          ;current name character, 6 bit
XSAV    .EQU    $CC          ;saved X, ref pointer lo (CC/CD)
CHAR    .EQU    $CD          ;last character read from line
LINPTR  .EQU    $CE          ;line pointer $01xx (CE/CF)
NOINS   .EQU    $D2          ;KIM: <>0: LOOKUP does not insert
RIOSAV  .EQU    $D3          ;KIM: character in WRT and RDT
SRCPTR  .EQU    $D4          ;MEM: next source character (D4/D5)
SRCLIN  .EQU    $D6          ;begin of this source line (D6/D7)
LINENO  .EQU    $D8          ;its number (D8/D9)
MUTE    .EQU    $DA          ;<>0: WRT does not print
QUIET   .EQU    $DB          ;<>0: only the errors
ERRCNT  .EQU    $DC          ;number of errors
MEMF    .EQU    $DD          ;<>0: STOBYT could not store
QUOT    .EQU    $DE          ;1: between quotes
DECV    .EQU    $DF          ;number in PRDEC (DF/E0)

        .ORG    RAPORG

; --------------------------------------------------------------
;  MENU    MEM: also after assembling
; --------------------------------------------------------------
MENU    LDX     #$FF
        TXS
        CLD
        INX
        STX     MUTE
        LDY     #TMENU-TEXTS
        JSR     PRTXT
        JSR     RDT
        AND     #$DF         ;upper case
        CMP     #'E'
        BNE     MENU1
        LDA     #$01         ;edit the text in memory
        JSR     EDITS
        JMP     MENU
MENU1   LDX     #$00
        CMP     #'L'
        BEQ     RAP
        INX
        CMP     #'A'
        BEQ     RAP
        CMP     #'Q'
        BNE     MENU
        JMP     KIMMON

; --------------------------------------------------------------
;  RAP     assemble the text. X = 1: print only the errors
; --------------------------------------------------------------
RAP     STX     QUIET
        JSR     CRLF
        STX     MUTE
        LDX     #$00
        STX     PCL          ;MEM: PC = $0200
        STX     NAMPTR       ;name buffer lo
        STX     RAMPTR
        STX     LINENO
        STX     LINENO+1
        STX     ERRCNT
        STX     MEMF
        INX                  ;X = 1
        STX     LINPTR+1     ;line pointer hi: page 1
        STX     NAMPTR+1     ;name buffer hi: page 1
        INX
        STX     PCH
        LDA     #$20
        STA     ERRFLG       ;no error
        LDA     TXTB         ;MEM: source
        STA     SRCPTR
        LDA     TXTB+1
        STA     SRCPTR+1
        LDX     CLPB+1       ;MEM: empty symbol table at the end
        DEX                  ;of the page before cut and paste:
        STX     SYMTOP
        LDY     #$FF
        LDA     #$3F         ;$3F (end), $FF, $FF
        STA     (RAMPTR),Y
        TYA
        DEY
        STA     (RAMPTR),Y
        DEY
        STA     (RAMPTR),Y
        INC     SYMTOP       ;SYMTOP = page above it

; --------------------------------------------------------------
;  NEWLIN  start a new listing line: 14 blanks, then SPACES
;  SPACES  X blanks, error flag, blank, LF (no CR), then LINEND
; --------------------------------------------------------------
NEWLIN  LDX     #$0E
SPACES  JSR     SPACE
        DEX
        BNE     SPACES
        LDA     ERRFLG       ;error flag
        CMP     #$20
        BEQ     SPACE0
        JSR     ERRLIN       ;MEM: count and print it
        LDA     ERRFLG
SPACE0  JSR     WRT
        JSR     SPACE
        LDA     #$0A         ;LF only
        JMP     LINEND       ;check memory, read line

; --------------------------------------------------------------
;  SKPSYM  (part of LOOKUP) skip the value of a symbol entry:
;  two value bytes, and the reference list if type bit 0 is set
; --------------------------------------------------------------
SKPSYM  LDA     (TBLPTR),Y   ;type byte
        STA     TYPSAV
        JSR     DECPTR       ;skip value hi
        JSR     DECPTR       ;skip value lo
        LDA     TYPSAV
        JSR     SKPREF       ;skip references
        JMP     LOOKS1       ;fetch next entry

; --------------------------------------------------------------
;  DOLINE  assemble the line in the buffer
; --------------------------------------------------------------
DOLINE  LDA     #$03         ;max 3 object bytes listed
        STA     BYTCNT
        LDA     #$00         ;FIX 3: no label yet
        STA     LABPTR+1
        STA     NOINS        ;KIM: insert allowed
        JSR     GETCH        ;first character
        BEQ     OPFLD        ;blank: no label
        JSR     ISEOL        ;';' or CR?
LABEOL  BEQ     ENDLIN       ;yes: comment/empty line
        JSR     SYMLUK       ;label: find/insert it
        CMP     #$0F         ;new (undefined)?
        BEQ     DEFLAB
        LDA     #$4D         ;no: 'M' multiply defined
        STA     ERRFLG
        BNE     MLAB         ;always, the label is ignored

;  DEFLAB  remember the label entry for '='. FIX 3: unless the
;  opcode is '=', define it now (DEFRES: type $EF -> $EE, patch
;  all forward references, value = PC); for '=' PSEQU does it
;  with the value. Continues in OPFLD after its SKIPSP.
;  MLAB    (also for 'M') FIX 8: a label alone on a line ends
;  with CR, which NXTNAM has already read: do not read on
;  (gave '00 U' and a stray character).
DEFLAB  LDA     TBLPTR       ;LABPTR -> entry
        STA     LABPTR
        LDA     TBLPTR+1
        STA     LABPTR+1
MLAB    LDA     CHAR         ;FIX 8: name ended by CR?
        CMP     #$0D         ;(then Z=1, A=CR: end of
        BEQ     DEFLB0       ;line, do not read on)
        JSR     SKIPSP       ;opcode field
DEFLB0  PHP                  ;keep Z (end of line)
        CMP     #$3D         ;'='
        BEQ     DEFLB1
        LDX     LABPTR+1     ;no label ('M')?
        BEQ     DEFLB1
        JSR     DEFRES       ;define, value = PC
DEFLB1  PLP
        JMP     OPFLD1
ENDLIN  JMP     CRPAD        ;CR and blank listing line

; --------------------------------------------------------------
;  DELREF  remove 2 bytes at TBLPTR from the symbol table
;  DELBYT  remove 1 byte: move the table up until $FF,$FF
;          returns Y = 1
; --------------------------------------------------------------
DELREF  JSR     DELBYT
DELBYT  JSR     SAVTBL
        LDY     #$01
        LDA     (TBLPTR),Y
        TAX
        DEY
        LDA     (TBLPTR),Y
DELB1   CMP     #$FF
        BNE     DELB2
        INX
        BEQ     DELB3
DELB2   INY                  ;move byte up
        STA     (TBLPTR),Y
        TAX
        DEY
        JSR     DECPTR
        JMP     DELB1
DELB3   JSR     RESTBL       ;restore TBLPTR
        LDY     #$01
        RTS

; --------------------------------------------------------------
;  OPFLD   opcode field: print PC, look up the mnemonic in OPTAB
;          (OPTTOP downward), dispatch on its class
; --------------------------------------------------------------
OPFLD   JSR     SKIPSP       ;skip blanks
OPFLD1  BEQ     LABEOL       ;nothing: label only line
        JSR     WROA         ;print location
        JSR     SPAC2
        LDA     CHAR         ;FIX 9: '=' is not in OPTAB,
        CMP     #$3D         ;a space after it is not needed
        BNE     OPFLD2
        JMP     PSEQU
OPFLD2  LDA     #OPTTOP&$FF  ;KIM: TBLPTR = OPTTOP
        STA     TBLPTR
        LDA     #OPTTOP/256
        STA     TBLPTR+1
        STA     NOINS        ;KIM: OPTAB is in RAM, no insert
        JSR     LOOKUP       ;class in A, base in VALH
        STY     NOINS        ;Y = 0
        CMP     #$0F         ;not found?
        BNE     DISPAT
        LDA     #$55         ;'U' unknown opcode,
        STA     ERRFLG
        LDA     #$1E         ;treat as implied (C=1)
DISPAT  STA     CLASS        ;class
        LDX     VALH
        STX     OPCODE       ;base opcode
        SBC     #$17         ;C=1: class-$17
        BMI     OPERND       ;instruction with operand
        ASL     A            ;pseudo op / branch / implied
        TAX
        LDA     PSVEC,X
        STA     CLASS
        LDA     PSVEC+1,X
        STA     OPCODE
        JMP     (CLASS)      ;to PSxxxx handler

; --------------------------------------------------------------
;  OPERND  parse the operand, X = addressing mode:
;    1 A     2 #     3 (abs)  4 (zp),Y  5 (zp,X)
;    6 zp    7 abs   8 zp,X   9 abs,X  10 zp,Y  11 abs,Y
;  zp/abs is decided by the value (VALH = 0: zero page)
; --------------------------------------------------------------
OPERND  LDX     #$01
        JSR     SKIPSP
        CMP     #$41         ;'A'
        BNE     OPND2
        LDA     (LINPTR),Y   ;next character
        JSR     NAMCHR
        BCS     MKOPC        ;not a name: accumulator
        LDA     CHAR         ;name starting with A
OPND2   INX
        CMP     #$23         ;'#'
        BNE     OPND3
        JSR     GETVAL
        LDA     VALH         ;FIX 6: more than 8 bits?
        BEQ     MKOPC
        LDA     FWDREF       ;forward reference is fine
        BNE     MKOPC
ERRS    LDA     #$53         ;'S' operand size/syntax
        STA     ERRFLG
        BNE     MKOPC
OPND3   INX
        CMP     #$28         ;'('
        BNE     OPND6
        JSR     GETVAL
        LDA     CHAR
        CMP     #$29         ;')'
        BNE     OPND5
        JSR     GETCH
        CMP     #$2C         ;',' ?
        BNE     MKOPC        ;no: (abs)
        INX
        JSR     GETCH
        SBC     #$59         ;'Y', high byte 0
        ORA     VALH
        BNE     ERRS
        BEQ     MKOPC
OPND5   INX                  ;mode 5
        INX
        CMP     #$2C         ;',' ?
        BNE     ERRS
        JSR     GETCH
        SBC     #$58         ;'X', high byte 0 (')' not checked)
        ORA     VALH
        BNE     ERRS
        BEQ     MKOPC
OPND6   INX
        INX
        INX
        JSR     VALUE        ;value, first char in A
        LDA     CHAR
        CMP     #$2C         ;',' ?
        BNE     OPNDZA
        INX                  ;zp,X
        INX
        JSR     GETCH
        CMP     #$58         ;'X'
        BEQ     OPNDZA
        INX                  ;zp,Y
        INX
        CMP     #$59         ;'Y'
        BNE     ERRS
OPNDZA  LDA     VALH         ;page zero?
        BNE     OPNDAB
        CPX     #$0A         ;FIX 5: zp,Y exists
        BNE     MKOPC        ;for LDX and STX only,
        LDA     CLASS        ;the others use abs,Y
        SBC     #$09         ;C=1: class 9 LDX,
        CMP     #$02         ;class $0A STX
        BCC     MKOPC
OPNDAB  INX                  ;absolute form

;  MKOPC   opcode = base + MODOFS(mode) (+1 for modes 8-11),
;  check the mode bit in MODOK for this class, else 'O'
MKOPC   LDA     CLASS
        ASL     A            ;Y = 2*class
        TAY
        CPX     #$08         ;indexed modes
        BCC     MKOPC1
        INY                  ;second permission byte
MKOPC1  LDA     MODOFS,X     ;offset for the mode
        ADC     OPCODE       ;C=1 adds 1 for modes 8-11
        STA     OPCODE
        TXA                  ;save mode
        PHA
        AND     #$07         ;mode AND 7
        TAX
        LDA     MODOK-2,Y
MODBIT  ROL     A            ;shift mode bit into C
        DEX
        BPL     MODBIT
        BCS     FIXOPC       ;allowed
        LDA     #$4F         ;'O' improper operand
        STA     ERRFLG

;  FIXOPC  the computed opcode is wrong for CPX/CPY/LDX/LDY #
;  and LDX abs,Y: replace it. Pair 6 ($E0 -> $BD) is only met
;  by an operand that already got 'O'.
FIXOPC  LDA     OPCODE
        LDX     #$06
FIXOP1  CMP     BADOPC-1,X
        BEQ     FIXOP2
        DEX
        BNE     FIXOP1
        BEQ     STOPC        ;not found
BADOPC  .BYTE   $E8          ;$E8 -> $E0 CPX #
        .BYTE   $C8          ;$C8 -> $C0 CPY #
        .BYTE   $AA          ;$AA -> $A2 LDX #
        .BYTE   $BA          ;$BA -> $BE LDX abs,Y
        .BYTE   $A8          ;$A8 -> $A0 LDY #
GOODOP  .BYTE   $E0,$C0,$A2,$BE,$A0 ;new 1-5; $E0 is also bad 6, new 6 = $BD
FIXOP2  LDA     GOODOP-1,X   ;replacement opcode

;  STOPC   store and list the opcode, then 0, 1 or 2 operand
;  bytes
STOPC   JSR     STOBYT
        JSR     SPACE
        PLA                  ;mode
        CMP     #$01         ;accumulator?
        BEQ     PADLIN       ;no operand bytes
        CMP     #$05         ;(zp,X)?
        BNE     STOPC1
        LDA     #$00         ;one byte
STOPC1  LDX     #$01
        AND     #$01         ;odd mode: 2 bytes
        PHA
        JSR     OPBYTS       ;store lo (or placeholder)
        PLA
        BEQ     PADLIN       ;one byte only
        LDA     VALH         ;high byte
STOLST  JSR     STOBYT

;  PADLIN  pad to the error column (2*BYTCNT+1 blanks), next line
PADLIN  LDA     BYTCNT
        BPL     PADLN1
        LDA     #$00
PADLN1  ASL     A
        ADC     #$01
        TAX
        JMP     SPACES

; --------------------------------------------------------------
;  SKIPSP  next non blank character; Z=1 if ';' or CR
;  ISEOL   Z=1 if A is ';' or CR
;  GETCH   next character from the line buffer (read downward)
;          into A and CHAR, Z=1 if blank
; --------------------------------------------------------------
SKIPSP  JSR     GETCH
        BEQ     SKIPSP
ISEOL   CMP     #$3B         ;';'
        BEQ     ISEOL1
        CMP     #$0D         ;CR
ISEOL1  RTS
GETCH   LDY     #$00
        LDA     (LINPTR),Y   ;buffer $01FF downward
        DEC     LINPTR
        STA     CHAR
        CMP     #$20
        RTS

; --------------------------------------------------------------
;  INSBYT  insert A at TBLPTR, move the rest of the table down
;          until $FF,$FF; TBLPTR moves to the next lower byte
; --------------------------------------------------------------
INSBYT  TAX
        JSR     SAVTBL
        TXA
INSB1   TAX
        LDA     (TBLPTR),Y
        PHA
        TXA
        STA     (TBLPTR),Y
        JSR     DECPTR
        PLA
        CPX     #$FF         ;end: $FF,$FF moved?
        BNE     INSB1
        CMP     #$FF
        BNE     INSB1
        STA     (TBLPTR),Y
        JSR     RESTBL

; --------------------------------------------------------------
;  DECPTR  TBLPTR = TBLPTR-1, A = (TBLPTR)   (Y = 0)
; --------------------------------------------------------------
DECPTR  LDA     TBLPTR
        BNE     DECPT1
        DEC     TBLPTR+1
DECPT1  DEC     TBLPTR
        LDA     (TBLPTR),Y
        RTS

;  SKPREF  A = type; bit 0 set: skip address pairs up to 0,0
SKPREF  AND     #$01
        BEQ     SKPRF2
SKPRF1  JSR     DECPTR
        STA     TEMP
        JSR     DECPTR
        ORA     TEMP
        BNE     SKPRF1
SKPRF2  RTS

; --------------------------------------------------------------
;  PSVEC   handlers for class $17-$1E
; --------------------------------------------------------------
PSVEC   .WORD   PSEND,PSWORD,PSBYTE,PSBRAN ;.END .WORD .BYTE branch
        .WORD   PSEQU,PSORG,PSRES,PSIMPL ;(=) .ORG .RES implied

;  MODOK   allowed addressing modes, 2 bytes per class $01-$0C,
;  bit 7 of the first byte = mode 0 (read as MODOK-2+2*class)
MODOK   .BYTE   $2F,$D0      ;$01 ALU   # (z),Y (z,X) z a z,X a,X a,Y
        .BYTE   $43,$C0      ;$02 shift A z a z,X a,X
        .BYTE   $03,$00      ;$03 BIT   z a
        .BYTE   $23,$C0      ;$04 LDY   # z a z,X a,X
        .BYTE   $23,$00      ;$05 CPX/Y # z a
        .BYTE   $03,$C0      ;$06 DEC   z a z,X a,X
        .BYTE   $11,$00      ;$07 JMP   (a) a
        .BYTE   $01,$00      ;$08 JSR   a
        .BYTE   $23,$30      ;$09 LDX   # z a z,Y a,Y
        .BYTE   $03,$20      ;$0A STX   z a z,Y
        .BYTE   $0F,$D0      ;$0B STA   (z),Y (z,X) z a z,X a,X a,Y
        .BYTE   $03,$80      ;$0C STY   z a z,X

;  MODOFS  offset added to the base opcode per mode
MODOFS  .BYTE   $00          ;mode 0  not used
        .BYTE   $08          ;mode 1  A
        .BYTE   $08          ;mode 2  #
        .BYTE   $2C          ;mode 3  (abs)
        .BYTE   $10          ;mode 4  (zp),Y
        .BYTE   $00          ;mode 5  (zp,X)
        .BYTE   $04          ;mode 6  zp
        .BYTE   $0C          ;mode 7  abs
        .BYTE   $13          ;mode 8  zp,X  +1
        .BYTE   $1B          ;mode 9  abs,X +1
        .BYTE   $13          ;mode 10 zp,Y  +1
        .BYTE   $17          ;mode 11 abs,Y +1

; --------------------------------------------------------------
;  PSEQU   LABEL = value. FIX 3: define the label now, with
;          PC = value, so its forward references get the value.
;          No label (or 'M'): ignored.
; --------------------------------------------------------------
PSEQU   LDA     LABPTR+1     ;label on this line?
        BEQ     PSDONE
        JSR     GETDEF
        LDA     PCL          ;save PC
        PHA
        LDA     PCH
        PHA
        LDA     VALL         ;PC = value
        STA     PCL
        LDA     VALH
        STA     PCH
        LDA     LABPTR       ;TBLPTR -> label entry
        STA     TBLPTR
        LDA     LABPTR+1
        STA     TBLPTR+1
        JSR     DEFRES       ;define and resolve
        PLA                  ;restore PC
        STA     PCH
        PLA
        STA     PCL
        JMP     PSDONE

;  PSRES   .RES n: PC = PC + n  (FIX 1: low byte first)
PSRES   JSR     GETDEF
        CLC
        LDA     PCL
        ADC     VALL
        STA     PCL
        LDA     PCH
        ADC     VALH
        STA     PCH
        JMP     PSDONE

;  PSORG   .ORG value: PC = value
PSORG   JSR     GETDEF
        LDA     ERRFLG       ;KIM: not defined: PC stays
        CMP     #$4F
        BEQ     PSDONE
        LDA     VALL
        STA     PCL
        LDA     VALH
        STA     PCH
        JMP     PSDONE

;  PSWORD  .WORD value,value,...  (low byte first)
PSWORD  JSR     GETVAL
        LDA     #$02         ;size 2
        JSR     STOVAL       ;store lo or placeholder
        LDA     VALH
        JSR     STOBYT
        LDA     CHAR
        CMP     #$2C         ;',' : more
        BEQ     PSWORD
PSDONE  JSR     SPACE        ;end of a pseudo op line: blank,
        JMP     PADLIN       ;pad, next line

;  PSBYTE  .BYTE value,'string',...
;  PSIMPL  implied: store the base opcode
PSBYTE  JSR     SKIPSP
        CMP     #$27         ;string?
        BEQ     PSSTR1
        JSR     VALUE
        LDA     #$01         ;size 1
        BNE     PSBYT1       ;always
PSIMPL  LDA     #$00         ;KIM: no forward reference left
        STA     FWDREF       ;from the line before
        LDA     VALH         ;opcode
        STA     VALL
PSBYT1  JSR     STOVAL       ;store
        LDA     CHAR
        BNE     PSBYT2       ;always
PSSTR   JSR     STOBYT       ;store string character
PSSTR1  JSR     GETCH        ;next character
        CMP     #$0D         ;KIM: no closing quote: 'S'
        BEQ     PSSTR2
        CMP     #$27         ;closing quote?
        BNE     PSSTR
        JSR     GETCH        ;FIX 10: character behind it, was
PSBYT2  CMP     #$2C         ;missing. ',': next item
        BEQ     PSBYTE
        BNE     PSDONE
PSSTR2  LDA     #$53
        STA     ERRFLG
        BNE     PSDONE       ;always

; --------------------------------------------------------------
;  STOBYT  store A at PC, PC = PC+1, list it if still room
;          MEM: not in RAP, the editor and the text
; --------------------------------------------------------------
STOBYT  LDX     PCH
        CPX     #RAPORG/256
        BCC     STOB1        ;below RAP
        CPX     TXTE+1
        BCS     STOB1        ;above the text
        STX     MEMF         ;<>0
        BCC     STOB2        ;always
STOB1   LDX     #$00
        STA     (PCL,X)
STOB2   JSR     INCTMP
        DEC     BYTCNT
        BMI     RTS1
        JMP     WROB

; --------------------------------------------------------------
;  PSBRAN  branch: opcode, then the offset to a label
;  A = $A0 after GETVAL means forward reference
;  FIX 4: target from VALL/VALH, so numbers work too
; --------------------------------------------------------------
PSBRAN  LDA     VALH         ;base opcode
        JSR     STOBYT
        JSR     SPACE
        JSR     GETVAL
        SEC
        SBC     #$A0         ;Z=1: forward reference
        JMP     BRANCH

;  ADDREF  forward reference: add PC to the reference list of
;  the symbol just inserted/found, set FWDREF, VALH = PCH
ADDREF  INC     TBLPTR       ;TBLPTR -> byte after the type
        BNE     ADDRF2
        BEQ     ADDRF1

;  STOLOC  store PC (PCH, PCL) at TBLPTR+1/TBLPTR
STOLOC  LDY     #$01
STOLC1  LDA     PCL,Y
        STA     (TBLPTR),Y
        DEY
        BEQ     STOLC1
        INY
        RTS
ADDRF1  INC     TBLPTR+1
ADDRF2  LDA     PCH          ;placeholder high byte
        STA     VALH
        JSR     INSBYT       ;insert PCH
        LDA     PCL
        JSR     INSBYT       ;insert PCL
        JSR     RESTBL

        LDA     #$A0         ;FWDREF = $A0, also returned
        STA     FWDREF       ;in A (PSBRAN tests it)
RTS1    RTS                  ;(was self modifying code)

; --------------------------------------------------------------
;  GETVAL  skip blanks, then VALUE
;  GETDEF  KIM: the same for = .ORG and .RES: a symbol must be
;          defined, else 'O' and the value is 0. Returns Y = 0
;  VALUE   A = first character. $hex, 'c, decimal or a symbol.
;          Result in VALL/VALH; X is preserved.
;          Undefined symbol: ADDREF, FWDREF <> 0
; --------------------------------------------------------------
GETDEF  JSR     SKIPSP
        STA     NOINS        ;<>0
        JSR     VALUE
        STY     NOINS        ;Y = 0
        RTS
GETVAL  JSR     SKIPSP
VALUE   STX     XSAV
        CMP     #$24         ;'$' hex
        BEQ     HEXVAL
        CMP     #$27         ;''' character
        BEQ     QUOTE
        JSR     ISDIG0       ;clears FWDREF
        BCS     DECVAL       ;decimal
        ADC     #$30         ;back to the character
        JSR     SYMLUK       ;symbol
        CMP     #$0F         ;undefined?
        BNE     VALEND
        LDA     NOINS        ;KIM: must it be defined?
        BNE     VALUND
        JSR     ADDREF
VALEND  LDX     XSAV
        RTS
VALUND  LDA     #$4F         ;KIM: 'O', value 0
        STA     ERRFLG
        STY     VALL
        STY     VALH
        BNE     VALEND       ;always
QUOTE   JSR     GETCH        ;character value
DECVAL  STA     VALL
        STY     VALH
DECLP   JSR     GETCH
        JSR     ISDIG0       ;digit?
        BCC     VALEND
        LDY     #$09         ;value*10 + digit
        JSR     MULADD
        BPL     DECLP
HEXVAL  STY     VALL         ;Y = 0
        STY     VALH
HEXLP   JSR     GETCH
        JSR     ISDIG0
        BCS     HEXDIG       ;0-9
        SBC     #$10         ;'A'-'F' -> 0-5
        BCC     VALEND
        CMP     #$06
        BCS     VALEND
        ADC     #$0A         ;10-15
HEXDIG  LDY     #$0F
        JSR     MULADD       ;value*16 + digit
        BPL     HEXLP

;  ISDIG0  clear FWDREF, then ISDIG
;  ISDIG   A = A-'0', C=1 if it was '0'-'9'
ISDIG0  LDX     #$00
        STX     FWDREF
ISDIG   SEC
        SBC     #$30
        BCC     ISDIG1
        CMP     #$0A
        BCS     ISDIG1
        SEC
        RTS
ISDIG1  CLC
        RTS

;  MULADD  VALL/VALH = VALL/VALH * (Y+1) + A
MULADD  PHA
        STY     STKSAV
        LDX     VALL
        LDY     VALH
MULAD1  CLC
        TXA
        ADC     VALL
        STA     VALL
        TYA
        ADC     VALH
        STA     VALH
        DEC     STKSAV
        BNE     MULAD1
        PLA
        JMP     CADD

; --------------------------------------------------------------
;  TOSYM   TBLPTR = SYMTOP*256 (top of symbol table), A = SYMTOP,
;          Y = 0
;  SYMLUK  look up / insert the name at the line pointer in the
;          symbol table, then LOOKUP
; --------------------------------------------------------------
TOSYM   LDY     #$00
        STY     TBLPTR
        LDA     SYMTOP
        STA     TBLPTR+1
        RTS
SYMLUK  JSR     TOSYM

; --------------------------------------------------------------
;  LOOKUP  search the name at CHAR/the line pointer in the table
;          that ends below TBLPTR (symbols or OPTAB). Not found:
;          insert it as undefined ($EF,0,0) at its sorted place.
;          KIM: not when NOINS is set, only A = $0F.
;  out:    A = type AND $1F ($0E defined, $0F new/undefined,
;          class for OPTAB), VALH/VALL = value, TBLPTR -> value.
;          Not a name: A = $1E.
;  The stack holds the depths of the branch points passed;
;  X = characters matched, DEPTH = depth of the table byte.
; --------------------------------------------------------------
LOOKUP  LDA     CHAR
        JSR     NAMCHR
        BCC     LOOK1
        LDA     #$1E         ;not a name character
        RTS
LOOK1   TSX                  ;save S
        STX     STKSAV
        LDA     #$00
        PHA                  ;depth 0 marker
        STA     DEPTH
        STA     FLAGS
        STA     RMARK
        LDX     #$01         ;X = matched + 1
        JSR     DECPTR
LOOKLP  INC     DEPTH
        LDA     (TBLPTR),Y
        ROL     A            ;bit 7 -> C, bit 6 -> N
        BPL     LOOK2
        PLA                  ;bit 6: back to the depth
        STA     DEPTH        ;of the last branch point
LOOK2   BCC     LOOK3
        LDA     DEPTH        ;bit 7: push this depth
        PHA
LOOK3   CPX     DEPTH        ;compare with characters matched
        BCC     LOOKNX       ;table deeper: skip
        BNE     INSAFT       ;table above the match: insert
        JSR     SAVTBL
        LDA     (TBLPTR),Y
        AND     #$3F
        CMP     CHR6         ;compare 6 bit characters
        BCC     LOOKNX       ;table smaller: go on
        BNE     INSBEF       ;table greater: insert before
        JSR     NXTNAM       ;next name character
        BCS     LOOKEN       ;name ends
        LDA     #$00
        STA     SAVPTR
        STA     SAVPTR+1
LOOKNX  JSR     DECPTR
        ASL     A
        ASL     A            ;bit 6 -> C, bit 5 -> N
        BCC     LOOKLP       ;name character: go on
        BPL     LOOKSK       ;OPTAB type: skip 1 byte
        JMP     SKPSYM       ;symbol type: skip value
LOOKSK  JSR     DECPTR
LOOKS1  JSR     DECPTR
        BNE     LOOKLP
LOOKEN  JSR     DECPTR
        ASL     A            ;type byte follows?
        BPL     INSPRE       ;no: name is a prefix, insert
        BMI     FOUND        ;yes: found
INSPRE  LDA     NOINS        ;KIM
        BNE     NOTFND
        BEQ     INSTYP
INSBEF  LDA     NOINS        ;KIM
        BNE     NOTFND
        JSR     SAVTBL       ;insert before this character
        LDA     #$40
        STA     RMARK
        ASL     A
        BNE     INSFLG
INSAFT  LDA     NOINS        ;KIM
        BNE     NOTFND
        LDA     SAVPTR       ;insert after the subtree
        ORA     SAVPTR+1
        BEQ     INSNAM
        LDA     #$80
        STA     RMARK
        LSR     A
INSFLG  ORA     (SAVPTR),Y
        AND     #$C0
        STA     FLAGS
        LDA     (SAVPTR),Y
        ORA     RMARK        ;mark the old character
        STA     (SAVPTR),Y
INSNAM  LDA     CHR6         ;flags on the first new character
        ORA     FLAGS
        STA     CHR6
INSNM1  JSR     INSBYT       ;insert the rest of the name
        JSR     NXTNAM
        BCC     INSNM1
INSTYP  LDA     #$EF         ;type: undefined
        JSR     INSBYT
        LDA     #$00         ;empty reference list
        JSR     INSBYT
        LDA     #$00
        JSR     INSBYT
        JSR     RESTBL       ;TBLPTR -> new entry
NOTFND  LDA     #$00         ;KIM: also for an unknown opcode
        STA     VALH
        LDX     #$0F         ;A = $0F
        BNE     LOOKRT
FOUND   LDA     (TBLPTR),Y   ;type
        TAX
        JSR     DECPTR
        STA     VALH         ;value hi (OPTAB: base)
        JSR     DECPTR
LOOKRT  STA     VALL         ;value lo
        TXA
        AND     #$1F         ;A = type AND $1F
        LDX     STKSAV
        TXS                  ;restore S
        RTS

;  NXTNAM  X+1, next character, then NAMCHR
;  NAMCHR  C=0 if A is a name character (@, A-Z, . / 0-9 : ; < = >),
;          CHR6 = A AND $3F
NXTNAM  INX
        JSR     GETCH
NAMCHR  CMP     #$20
        BCC     NAMCH2
        AND     #$3F
        STA     CHR6
        CMP     #$1B
        BCC     NAMCH1
        CMP     #$2E
        BCC     NAMCH2
        CMP     #$3F
NAMCH1  RTS
NAMCH2  SEC
        RTS

;  SAVTBL  SAVPTR = TBLPTR
;  RESTBL  TBLPTR = SAVPTR
SAVTBL  LDA     TBLPTR
        STA     SAVPTR
        LDA     TBLPTR+1
        STA     SAVPTR+1
        RTS
RESTBL  LDA     SAVPTR
        STA     TBLPTR
        LDA     SAVPTR+1
        STA     TBLPTR+1
        RTS

; --------------------------------------------------------------
;  PREND   (PRSYM) end of the table: CRLF and return
;  PRSYM   print the symbol table: value and name. Undefined
;          symbols are not indented and show the address of the
;          last reference. The name is rebuilt at $0100 (NAMPTR)
;          and ended with $FF. PC is overwritten.
; --------------------------------------------------------------
PREND   JMP     CRLF         ;end of the table
PRSYM   JSR     TOSYM
        STY     NAMPTR
PRSYM1  LDA     QUIET        ;MEM
        STA     MUTE
        JSR     CRLF
        LDY     #$00
        JSR     DECPTR
PRSYM2  LDA     (TBLPTR),Y
        CMP     #$7F         ;end of table?
        BEQ     PREND
        CMP     #$3F         ;FIX 7: empty table?
        BEQ     PREND
PRSYM3  AND     #$40         ;bit 6: back up to the last
        BEQ     PRSYM5
PRSYM4  DEC     NAMPTR       ;branch point (bit 7)
        LDA     (NAMPTR),Y
        ASL     A
        BCC     PRSYM4
PRSYM5  LDA     (TBLPTR),Y
        STA     (NAMPTR),Y
        INC     NAMPTR
        LDA     #$FF
        STA     (NAMPTR),Y   ;end of name
        JSR     DECPTR
        ASL     A            ;more name characters?
        BPL     PRSYM2
        LDA     (TBLPTR),Y
        CMP     #$EF         ;undefined: no indent
        BNE     PRSYMD
        JSR     ERRINC       ;MEM: is an error, always print it
        LDA     QUIET
        BEQ     PRSYM6
        STY     MUTE         ;Y = 0
        LDY     #TUNDEF-TEXTS
        JSR     PRTXT
        LDY     #$00
        BEQ     PRSYM6       ;always
PRSYMD  JSR     SPAC2
PRSYM6  JSR     DECPTR
        STA     PCH
        JSR     DECPTR
        STA     PCL
        JSR     WROA         ;value
PRSYM7  LDY     #$02
        LDA     (TBLPTR),Y
        LDY     #$00
        JSR     SKPREF
        JSR     SPAC2

;  PRNAME  print the name at $0100 (6 bit -> ASCII)
PRNAME  STY     NAMPTR
PRNAM1  LDA     (NAMPTR),Y
        CMP     #$FF
        BEQ     PRSYM1
        AND     #$3F
        CMP     #$1B
        BCS     PRNAM2
        ADC     #$40         ;letters
PRNAM2  JSR     WRT
        INC     NAMPTR
        BNE     PRNAM1       ;always

;  PSEND   .END or end of the text: print the symbol table and the
;          number of errors, back to the menu
PSEND   JSR     PRSYM
        LDX     #$00
        STX     MUTE
        JSR     CRLF
        LDA     ERRCNT
        JSR     PRDEC
        LDY     #TERRS-TEXTS
        JSR     PRTXT
        JMP     MENU

; --------------------------------------------------------------
;  BRAOFS  A/X = target lo/hi; A = target - (PC+1), 'R' when the
;          offset does not fit in a signed byte
; --------------------------------------------------------------
BRAOFS  CLC
        SBC     PCL
        STA     CLASS
        TXA
        SBC     PCH
BRAOF1  TAX
        BIT     CLASS
        BPL     BRAOF2
        INX
BRAOF2  TXA
        BEQ     BRAOF3
        LDX     #$52
        STX     ERRFLG
BRAOF3  LDA     CLASS
        LDY     #$00
        RTS

;  BRANCH  defined: offset to the target, forward: placeholder 0
BRANCH  BEQ     BRANC1
        LDX     VALH         ;FIX 4: target
        LDA     VALL
        JSR     BRAOFS
BRANC1  JMP     STOLST

; --------------------------------------------------------------
;  OPBYTS  A = size (1, or 2 if Z=0)
;  STOVAL  store VALL, or for a forward reference store PC in
;          the reference list and a placeholder byte = size
; --------------------------------------------------------------
OPBYTS  BEQ     OPBYT1
        INX
OPBYT1  TXA
STOVAL  PHA
        LDA     FWDREF
        BNE     STOVL1
        LDA     VALL
        JSR     STOBYT
        PLA
        RTS
STOVL1  JSR     STOLOC       ;reference address = here
        PLA
        JMP     STOBYT       ;placeholder

; --------------------------------------------------------------
;  DEFRES  define the label at TBLPTR: type $EE, then RESOLV
;  RESOLV  label defined: patch every address in its list.
;          The placeholder byte there gives the kind:
;          0 branch offset, 1 byte, 2 word. The list ends with
;          0,0; then PC becomes the value of the label.
;          (FIX 3: a subroutine now, was JMP OPFLD; it uses
;          LABPTR as patch pointer, was XSAV/CHAR)
; --------------------------------------------------------------
DEFRES  LDY     #$02
        LDA     #$EE         ;type = defined
        STA     (TBLPTR),Y
RESOLV  DEY
RESLP   LDA     (TBLPTR),Y   ;reference address hi
        STA     LABPTR+1
        DEY
        LDA     (TBLPTR),Y   ;reference address lo
        STA     LABPTR
        ORA     LABPTR+1
        BEQ     RESEND       ;end of list
        LDA     (LABPTR),Y   ;placeholder
        CMP     #$01
        BEQ     RESBYT       ;byte
        BCS     RESWRD       ;word
        LDA     PCL          ;branch: PC-(ref+1)
        SBC     (TBLPTR),Y
        STA     CLASS
        LDA     PCH
        INY
        SBC     (TBLPTR),Y
        JSR     BRAOF1       ;range check
        BEQ     RESSTO       ;always (Y = 0)
RESWRD  INY
        LDA     PCH
        STA     (LABPTR),Y
        DEY
RESBYT  LDA     PCL
RESSTO  STA     (LABPTR),Y
        JSR     DELREF       ;drop this reference
        BNE     RESLP        ;always (Y = 1)
RESEND  JMP     STOLOC       ;value = PC

; --------------------------------------------------------------
;  LINEND  end of listing line, then check the memory: stop when
;          STOBYT could not store, or when there are less than $17
;          bytes between the symbol table and the editor
; --------------------------------------------------------------
LINEND  JSR     WRT
        LDX     #$20         ;clear error flag
        STX     ERRFLG
        JSR     TOSYM        ;from the top of RAM
FNDEND  TAX                  ;find $FF,$FF
        JSR     DECPTR
        CMP     #$FF
        BNE     FNDEND
        CPX     #$FF
        BNE     FNDEND
        LDA     TBLPTR       ;MEM: bottom - end of the editor
        SBC     #EDLAST&$FF  ;C = 1
        TAY
        LDA     TBLPTR+1
        SBC     #EDLAST/256
        BCC     MEMFUL
        BNE     LINE1
        CPY     #$17
        BCC     MEMFUL
LINE1   LDA     MEMF         ;MEM: PC in RAP, editor or text?
        BNE     MEMFUL
        JMP     RDLINE
MEMFUL  LDA     #'*'
        STA     ERRFLG
        JSR     ERRINC
        JSR     ERRPRT
        LDY     #$00
        STY     MUTE
        LDY     #TMEM-TEXTS
        JSR     PRTXT
        JMP     PSEND

; --------------------------------------------------------------
;  ERRLIN  MEM: count an error. In QUIET mode print the line
;  ERRPRT  print line number, ERRFLG and the source line
; --------------------------------------------------------------
ERRLIN  JSR     ERRINC
        LDA     QUIET
        BEQ     ERRP3
ERRPRT  LDX     #$00
        STX     MUTE
        JSR     CRLF
        LDA     LINENO
        LDX     LINENO+1
        JSR     PRDEC
        JSR     SPACE
        LDA     ERRFLG
        JSR     WRT
        JSR     SPACE
        LDY     #$00
ERRP1   LDA     (SRCLIN),Y
        BEQ     ERRP2
        CMP     #$0D
        BEQ     ERRP2
        JSR     WRT
        INY
        BNE     ERRP1
ERRP2   LDA     QUIET
        STA     MUTE
ERRP3   RTS
;
ERRINC  INC     ERRCNT
        BNE     ERRI1
        DEC     ERRCNT       ;255 is the most
ERRI1   RTS

;  PRDEC   print A (low), X (high) as 4 decimal digits
PRDEC   STA     DECV
        STX     DECV+1
        LDX     #$06
PRDEC1  LDY     #'0'
PRDEC2  SEC
        LDA     DECV
        SBC     DECTAB,X
        PHA
        LDA     DECV+1
        SBC     DECTAB+1,X
        BCC     PRDEC3
        STA     DECV+1
        PLA
        STA     DECV
        INY
        BNE     PRDEC2       ;always
PRDEC3  PLA
        TYA
        JSR     WRT
        DEX
        DEX
        BPL     PRDEC1
        RTS
DECTAB  .WORD   1,10,100,1000

;  PRTXT   print the text at TEXTS+Y, up to a $00
PRTXT   LDA     TEXTS,Y
        BEQ     ERRI1
        JSR     WRT
        INY
        BNE     PRTXT        ;always
TEXTS
TMENU   .BYTE   $0D,$0A
        .TEXT   "E Edit  A Assemble  L List  Q Quit ? "
        .BYTE   $00
TERRS   .TEXT   " errors"
        .BYTE   $0D,$0A,$00
TUNDEF  .BYTE   $0D,$0A
        .TEXT   "Undefined, used at "
        .BYTE   $00
TMEM    .BYTE   $0D,$0A
        .TEXT   "No memory"
        .BYTE   $00

; --------------------------------------------------------------
;  RDLINE  MEM: read a source line from memory into the stack
;          page and print it. Control characters become a space,
;          LF is ignored. The rest of a line above 200 characters
;          is ignored
; --------------------------------------------------------------
RDLINE  LDX     #$FF         ;clear stack = line buffer
        TXS
        STX     LINPTR       ;line pointer $01FF
        INC     LINENO
        BNE     RDL1
        INC     LINENO+1
RDL1    LDA     SRCPTR
        STA     SRCLIN
        LDA     SRCPTR+1
        STA     SRCLIN+1
        LDY     #$00
        STY     QUOT
RDCHR   LDA     (SRCPTR),Y
        BNE     RDL2
        TSX                  ;end of the text
        INX
        BNE     RDL9         ;last line without CR
        JMP     PSEND
RDL2    INC     SRCPTR
        BNE     RDL3
        INC     SRCPTR+1
RDL3    CMP     #$0D
        BEQ     RDL9
        CMP     #$0A
        BEQ     RDCHR
        JSR     WRT
        CMP     #$20
        BCS     RDL4
        LDA     #$20
RDL4    CMP     #$27         ;quote
        BNE     RDL5
        LDA     QUOT
        EOR     #$01
        STA     QUOT
        LDA     #$27
RDL5    CMP     #'a'         ;lower case to upper case
        BCC     PUTCH
        CMP     #'z'+1
        BCS     PUTCH
        LDX     QUOT
        BNE     PUTCH
        AND     #$DF
PUTCH   TSX                  ;room?
        CPX     #$38
        BCC     RDCHR
        PHA                  ;store character
        BCS     RDCHR        ;always
RDL9    LDA     #$0D
        PHA                  ;store CR
        JSR     WRT
        JMP     DOLINE       ;assemble it
;
CRPAD   LDA     #$0D         ;CR, then NEWLIN
        JSR     WRT
        JMP     NEWLIN

; --------------------------------------------------------------
;  KIM: the routines that were in DEMON and Tiny BASIC. X and Y
;  are saved. Only WRT and CADD keep A.
;
;  RDT     read a character, the hardware does the echo
;  WRT     print A. MEM: not if MUTE is <>0
; --------------------------------------------------------------
RDT     TXA                  ;save X and Y
        PHA
        TYA
        PHA
        JSR     KIMGET
        AND     #$7F
        STA     RIOSAV
        JMP     RIORET
WRT     STA     RIOSAV
        LDA     MUTE
        BNE     IORET1
        TXA                  ;save X and Y
        PHA
        TYA
        PHA
        LDA     RIOSAV
        JSR     KIMPUT
RIORET  PLA                  ;restore X and Y
        TAY
        PLA
        TAX
IORET1  LDA     RIOSAV
        RTS

;  CRLF    CR and LF
;  SPAC2   2 spaces
;  SPACE   1 space
CRLF    LDA     #$0D
        JSR     WRT
        LDA     #$0A
        BNE     SPACE1       ;always
SPAC2   JSR     SPACE
SPACE   LDA     #$20
SPACE1  JMP     WRT

;  WROA    print PC as 4 hex digits
;  WROB    print A as 2 hex digits
WROA    LDA     PCH
        JSR     WROB
        LDA     PCL
WROB    PHA
        LSR     A
        LSR     A
        LSR     A
        LSR     A
        JSR     WRNIB
        PLA
        AND     #$0F
WRNIB   CMP     #$0A
        BCC     WRNIB1
        ADC     #$06         ;C = 1: A-F
WRNIB1  ADC     #$30
        JMP     WRT

;  INCTMP  PC = PC + 1
INCTMP  INC     PCL
        BNE     INCT1
        INC     PCH
INCT1   RTS

;  CADD    VALL/VALH = VALL/VALH + A. N is from A, MULADD needs it
CADD    PHA
        CLC
        ADC     VALL
        STA     VALL
        LDA     VALH
        ADC     #$00
        STA     VALH
        PLA
        RTS

; --------------------------------------------------------------
;  OPTAB   mnemonic table, same format as the symbol table,
;          searched from OPTTOP downward. Entry: name (shared
;          prefix left out), $C0+class, base opcode; the bytes
;          of an entry are read from right to left. KIM: LOOKUP
;          does not insert unknown mnemonics here.
; --------------------------------------------------------------
OPTEND  .BYTE   $FF,$FF      ;end of table (searched downward)
        .BYTE   $00,$D8,$04,$12,$0F,$57 ;.WORD $18 pseudo op
        .BYTE   $00,$DD,$13,$05,$D2 ;.RES  $1D pseudo op
        .BYTE   $00,$DC,$07,$12,$CF ;.ORG  $1C pseudo op
        .BYTE   $00,$D7,$04,$0E,$C5 ;.END  $17 pseudo op
        .BYTE   $00,$D9,$05,$14,$19,$82,$EE ;.BYTE $19 pseudo op
        .BYTE   $98,$DE,$01,$59 ;TYA   $1E implied, $98
        .BYTE   $9A,$DE,$53  ;TXS   $1E implied, $9A
        .BYTE   $8A,$DE,$81,$D8 ;TXA   $1E implied, $8A
        .BYTE   $BA,$DE,$18,$D3 ;TSX   $1E implied, $BA
        .BYTE   $A8,$DE,$59  ;TAY   $1E implied, $A8
        .BYTE   $AA,$DE,$98,$81,$D4 ;TAX   $1E implied, $AA
        .BYTE   $80,$CC,$59  ;STY   $0C STY, $80
        .BYTE   $82,$CA,$D8  ;STX   $0A STX, $82
        .BYTE   $81,$CB,$81,$54 ;STA   $0B STA, $81
        .BYTE   $78,$DE,$49  ;SEI   $1E implied, $78
        .BYTE   $F8,$DE,$C4  ;SED   $1E implied, $F8
        .BYTE   $38,$DE,$83,$C5 ;SEC   $1E implied, $38
        .BYTE   $E1,$C1,$03,$82,$D3 ;SBC   $01 ALU group, $E1
        .BYTE   $60,$DE,$53  ;RTS   $1E implied, $60
        .BYTE   $40,$DE,$89,$54 ;RTI   $1E implied, $40
        .BYTE   $62,$C2,$52  ;ROR   $02 shift group, $62
        .BYTE   $22,$C2,$8C,$8F,$D2 ;ROL   $02 shift group, $22
        .BYTE   $28,$DE,$50  ;PLP   $1E implied, $28
        .BYTE   $68,$DE,$81,$4C ;PLA   $1E implied, $68
        .BYTE   $08,$DE,$50  ;PHP   $1E implied, $08
        .BYTE   $48,$DE,$81,$88,$D0 ;PHA   $1E implied, $48
        .BYTE   $01,$C1,$01,$12,$CF ;ORA   $01 ALU group, $01
        .BYTE   $EA,$DE,$10,$0F,$CE ;NOP   $1E implied, $EA
        .BYTE   $42,$C2,$12,$53 ;LSR   $02 shift group, $42
        .BYTE   $A0,$C4,$59  ;LDY   $04 LDY, $A0
        .BYTE   $A2,$C9,$D8  ;LDX   $09 LDX, $A2
        .BYTE   $A1,$C1,$81,$84,$CC ;LDA   $01 ALU group, $A1
        .BYTE   $14,$C8,$12,$53 ;JSR   $08 JSR, $14
        .BYTE   $40,$C7,$10,$8D,$CA ;JMP   $07 JMP, $40
        .BYTE   $C8,$DE,$59  ;INY   $1E implied, $C8
        .BYTE   $E8,$DE,$D8  ;INX   $1E implied, $E8
        .BYTE   $E2,$C6,$83,$0E,$C9 ;INC   $06 DEC/INC, $E2
        .BYTE   $41,$C1,$12,$0F,$C5 ;EOR   $01 ALU group, $41
        .BYTE   $88,$DE,$59  ;DEY   $1E implied, $88
        .BYTE   $CA,$DE,$D8  ;DEX   $1E implied, $CA
        .BYTE   $C2,$C6,$83,$05,$C4 ;DEC   $06 DEC/INC, $C2
        .BYTE   $C0,$C5,$59  ;CPY   $05 CPX/CPY, $C0
        .BYTE   $E0,$C5,$98,$50 ;CPX   $05 CPX/CPY, $E0
        .BYTE   $C1,$C1,$10,$CD ;CMP   $01 ALU group, $C1
        .BYTE   $B8,$DE,$56  ;CLV   $1E implied, $B8
        .BYTE   $58,$DE,$C9  ;CLI   $1E implied, $58
        .BYTE   $D8,$DE,$C4  ;CLD   $1E implied, $D8
        .BYTE   $18,$DE,$83,$8C,$C3 ;CLC   $1E implied, $18
        .BYTE   $70,$DA,$53  ;BVS   $1A branch, $70
        .BYTE   $50,$DA,$83,$56 ;BVC   $1A branch, $50
        .BYTE   $00,$DE,$0B,$D2 ;BRK   $1E implied, $00
        .BYTE   $10,$DA,$0C,$D0 ;BPL   $1A branch, $10
        .BYTE   $D0,$DA,$05,$CE ;BNE   $1A branch, $D0
        .BYTE   $30,$DA,$09,$CD ;BMI   $1A branch, $30
        .BYTE   $20,$C3,$14,$C9 ;BIT   $03 BIT, $20
        .BYTE   $F0,$DA,$11,$C5 ;BEQ   $1A branch, $F0
        .BYTE   $B0,$DA,$53  ;BCS   $1A branch, $B0
        .BYTE   $90,$DA,$83,$83,$C2 ;BCC   $1A branch, $90
        .BYTE   $02,$C2,$0C,$53 ;ASL   $02 shift group, $02
        .BYTE   $21,$C1,$04,$CE ;AND   $01 ALU group, $21
        .BYTE   $61,$C1,$03,$84,$81 ;ADC   $01 ALU group, $61
OPTTOP                       ;KIM: LOOKUP starts here
;
;*****************************************************************
;
;  KIMEDIT - full screen text editor, VT100, 80 x 24
;
;  The same as KIMEDIT.ASM, which can also be used in other programs,
;  except ^W: that one saves to another address.
;  EDITS is called from the menu with A = 1.
;
;  The text: ASCII, each line ends with CR ($0D), after the last
;  character there is a $00. It starts at TXTB. While editing the
;  text has a gap at the cursor, after ^Q it is in one piece.
;
;  Keys (change them in KEYTAB)
;    arrows  ^E ^X ^S ^D   up, down, left, right
;    Home End      ^A ^Z   begin, end of line
;    PgUp PgDn     ^U ^P   page up, down
;    Ctrl-Home Ctrl-End ^T ^Y   begin, end of the text
;    Backspace     ^H      delete before the cursor
;    Del                   delete under the cursor
;    Ins           ^J      insert or overwrite, INS or OVR is on the
;                          last row. Return, Tab and paste always insert
;    Tab                   spaces up to the next multiple of 8
;    ^B            mark: start selecting with the cursor keys, again:
;                  stop. Shift with a cursor key also selects
;    ^C ^K ^V      copy, cut, paste
;    ^F ^G ^R      find, find next, replace
;    ^N            new text
;    ^W            save: store the text in the text area, no question
;    ^O            load (open) a text from another place in memory
;    ^L            go to a line, asks for the number. Only Return: draw
;                  the screen
;    ^Q            quit
;  The cursor keys may send VT100 codes (ESC [ A) or the WordStar
;  codes ^E ^X ^S ^D, like the console of the KIM-1 Simulator.
;  Lines can be 240 characters, the screen moves sideways.
;  In a question Return is ready, ^C stops.
;
;*****************************************************************
;
;  Page zero
;
GAPLO   .EQU    EDZP         ;cursor: first free byte of the gap
GAPHI   .EQU    EDZP+2       ;first character after the gap
PTR     .EQU    EDZP+4       ;address of a character
LPTR    .EQU    EDZP+6       ;its address as if the gap is not there
SELLO   .EQU    EDZP+8       ;selection, as LPTR
SELHI   .EQU    EDZP+10      ;selection end + 1
TMP     .EQU    EDZP+12
CNT     .EQU    EDZP+14
DST     .EQU    EDZP+16
ZPLEN   .EQU    18
;
TXROWS  .EQU    23           ;lines of text on the screen
WIDTH   .EQU    79           ;columns used
MAXCOL  .EQU    240          ;longest line that can be typed
INMAX   .EQU    30           ;longest answer to a question
;
;  Key codes of GETKEY, above ASCII
;
KUP     .EQU    $80
KDOWN   .EQU    $81
KRIGHT  .EQU    $82
KLEFT   .EQU    $83
KHOME   .EQU    $84
KEND    .EQU    $85
KPGUP   .EQU    $86
KPGDN   .EQU    $87
KDEL    .EQU    $88
KTOP    .EQU    $89
KBOT    .EQU    $8A
KINS    .EQU    $8B
;
EDORG   .EQU    $            ;start of the editor
;
        JMP     EDNEW        ;new text
        JMP     EDOLD        ;text in memory
        JMP     EDITS        ;subroutine
;
;  The areas. The first 6 words are also the table of CHKADR
;
CHKTAB  .WORD   RAPORG,TXTLIM ;the whole program
TXTB    .WORD   TXTBEG       ;text area
TXTE    .WORD   TXTLIM
CLPB    .WORD   CLPBEG       ;cut and paste area
CLPE    .WORD   CLPLIM
TXTEN   .WORD   TXTBEG       ;out: address of the $00 after the text
KGET    JMP     KIMIN        ;read a character, no echo, keeps X, Y
KPUT    JMP     KIMOUT       ;print a character, keeps A, X, Y
;
; --------------------------------------------------------------
;  Started from the monitor
; --------------------------------------------------------------
EDNEW   LDA     #$00
        BEQ     EDST1
EDOLD   LDA     #$01
EDST1   LDX     #$FF
        TXS
        JSR     EDITS
        LDA     #MTEXT&$FF   ;print where the text is
        LDX     #MTEXT/256
        JSR     PRSTR
        JMP     KIMMON
;
; --------------------------------------------------------------
;  KIMIN   read a character in A without echo
;  KIMOUT  print A
;  The routines of the KIM change Y
; --------------------------------------------------------------
KIMIN   TYA
        PHA
        TXA
        PHA
        LDA     SBD          ;echo off
        AND     #$FE
        STA     SBD
        JSR     KIMGET
        AND     #$7F
        STA     IOSAV
        LDA     SBD          ;echo on
        ORA     #$01
        STA     SBD
        JMP     IORET
KIMOUT  STA     IOSAV
        TYA
        PHA
        TXA
        PHA
        LDA     IOSAV
        JSR     KIMPUT
IORET   PLA
        TAX
        PLA
        TAY
        LDA     IOSAV
        RTS
;
; --------------------------------------------------------------
;  EDITS   the editor. A = 0: new text, else the text in memory
; --------------------------------------------------------------
EDITS   CLD
        PHA
        LDX     #ZPLEN-1     ;save page zero
EDSAV   LDA     EDZP,X
        STA     ZPSAV,X
        DEX
        BPL     EDSAV
        LDA     #$00         ;clear the variables
        LDX     #VAREND-VARS-1
EDCLR   STA     VARS,X
        DEX
        BPL     EDCLR
        JSR     CLEAR        ;empty text
        JSR     SCRINI
        PLA
        BEQ     EDMAIN
        JSR     OPNOLD       ;text in memory
        BCC     EDMAIN
        LDA     #MNONE&$FF
        LDX     #MNONE/256
        JSR     MSGOUT
EDMAIN  JSR     UPDATE       ;screen up to date
        LDA     KEY
        STA     LASTK
        JSR     GETKEY
        STA     KEY
        LDA     MSGF         ;a message is replaced after a key
        BEQ     EDM1
        LDA     #$02
        STA     MSGF
EDM1    LDA     ROW
        STA     OLDROW
        LDA     ROW+1
        STA     OLDROW+1
        JSR     DOKEY
        LDA     QUITF
        BEQ     EDMAIN
;
        JSR     TOBOT        ;close the gap
        LDY     #$00
        TYA
        STA     (GAPLO),Y
        LDA     GAPLO
        STA     TXTEN
        LDA     GAPLO+1
        STA     TXTEN+1
        LDA     #SEXIT&$FF   ;normal screen
        LDX     #SEXIT/256
        JSR     PRSTR
        LDX     #ZPLEN-1     ;restore page zero
EDRES   LDA     ZPSAV,X
        STA     EDZP,X
        DEX
        BPL     EDRES
        RTS
;
; --------------------------------------------------------------
;  DOKEY   execute KEY
; --------------------------------------------------------------
DOKEY   LDA     KEY
        BMI     DOK1
        CMP     #$7F
        BEQ     DOK1
        CMP     #$20
        BCC     DOK1
        JMP     INSCH        ;a character
DOK1    LDX     #$00
DOK2    LDY     KEYTAB,X
        BEQ     DOK4         ;end of the table
        TYA
        CMP     KEY
        BEQ     DOK3
        INX
        INX
        INX
        BNE     DOK2
DOK3    LDA     KEYTAB+1,X
        STA     TMP
        LDA     KEYTAB+2,X
        STA     TMP+1
        JMP     (TMP)
DOK4    RTS
;
;  key, routine
;
KEYTAB  .BYTE   KUP
        .WORD   CUP
        .BYTE   $05          ;^E
        .WORD   CUP
        .BYTE   KDOWN
        .WORD   CDOWN
        .BYTE   $18          ;^X
        .WORD   CDOWN
        .BYTE   KLEFT
        .WORD   CLEFT
        .BYTE   $13          ;^S
        .WORD   CLEFT
        .BYTE   KRIGHT
        .WORD   CRIGHT
        .BYTE   $04          ;^D
        .WORD   CRIGHT
        .BYTE   KHOME
        .WORD   CHOME
        .BYTE   $01          ;^A
        .WORD   CHOME
        .BYTE   KEND
        .WORD   CEND
        .BYTE   $1A          ;^Z
        .WORD   CEND
        .BYTE   KPGUP
        .WORD   CPGUP
        .BYTE   $15          ;^U
        .WORD   CPGUP
        .BYTE   KPGDN
        .WORD   CPGDN
        .BYTE   $10          ;^P
        .WORD   CPGDN
        .BYTE   KTOP
        .WORD   CTOP
        .BYTE   $14          ;^T
        .WORD   CTOP
        .BYTE   KBOT
        .WORD   CBOT
        .BYTE   $19          ;^Y
        .WORD   CBOT
        .BYTE   $08          ;^H
        .WORD   CBS
        .BYTE   $7F          ;Backspace on many terminals
        .WORD   CBS
        .BYTE   KDEL
        .WORD   CDEL
        .BYTE   KINS
        .WORD   COVER
        .BYTE   $0A          ;^J
        .WORD   COVER
        .BYTE   $0D          ;Return
        .WORD   CENTER
        .BYTE   $09          ;Tab
        .WORD   CTAB
        .BYTE   $02          ;^B
        .WORD   CMARK
        .BYTE   $03          ;^C
        .WORD   CCOPY
        .BYTE   $0B          ;^K
        .WORD   CCUT
        .BYTE   $16          ;^V
        .WORD   CPASTE
        .BYTE   $06          ;^F
        .WORD   CFIND
        .BYTE   $07          ;^G
        .WORD   CNEXT
        .BYTE   $12          ;^R
        .WORD   CREPL
        .BYTE   $0E          ;^N
        .WORD   CNEW
        .BYTE   $17          ;^W
        .WORD   CSAVE
        .BYTE   $0F          ;^O
        .WORD   CLOAD
        .BYTE   $0C          ;^L
        .WORD   CLINE
        .BYTE   $11          ;^Q
        .WORD   CQUIT
        .BYTE   $00          ;end, room for 85 keys
;
; --------------------------------------------------------------
;  GETKEY  read a key in A. Cursor keys are ESC [ or ESC O, up to
;          two numbers and a letter or ~. SHIFT <> 0 with Shift
; --------------------------------------------------------------
GETKEY  LDA     #$00
        STA     SHIFT
        STA     PAR1
        STA     PAR2
        JSR     KGET
        CMP     #$1B
        BEQ     GETK0
        RTS
GETK0   JSR     KGET
        CMP     #'['
        BEQ     GETK1
        CMP     #'O'
        BNE     GETKEY       ;unknown, ignore
GETK1   JSR     KGET
        CMP     #$3B         ;second number
        BNE     GETK2
        LDA     PAR2
        STA     PAR1
        LDA     #$00
        STA     PAR2
        INC     SHIFT        ;two numbers
        BNE     GETK1
GETK2   CMP     #'0'
        BCC     GETKEY
        CMP     #':'
        BCS     GETK3
        AND     #$0F
        LDX     PAR2
        BEQ     GETKD
        LDA     #$09         ;two digits: function keys, not used
GETKD   STA     PAR2
        BPL     GETK1
GETK3   STA     KEY
        LDX     SHIFT        ;one number: PAR2 to PAR1
        BNE     GETK4
        LDA     PAR2
        STA     PAR1
        STX     PAR2
GETK4   LDA     PAR2         ;2 = Shift, 5 = Ctrl, 6 = both
        LDY     #$00
        CMP     #$02
        BEQ     GETK5
        CMP     #$06
        BNE     GETK6
GETK5   INY
GETK6   STY     SHIFT
        LDX     #GETKTE-GETKTB-2
        LDA     KEY
        CMP     #'~'
        BNE     GETK7
        LDA     PAR1         ;ESC [ number ~
GETK7   CMP     GETKTB,X
        BEQ     GETK8
        DEX
        DEX
        BPL     GETK7
        JMP     GETKEY       ;unknown, ignore
GETK8   LDA     PAR2
        CMP     #$05         ;Ctrl
        LDA     GETKTB+1,X
        BCC     GETK9
        CMP     #KHOME
        BEQ     GETKC
        CMP     #KEND
        BNE     GETK9
GETKC   CLC                  ;KHOME, KEND to KTOP, KBOT
        ADC     #KTOP-KHOME
GETK9   RTS
GETKTB  .BYTE   'A',KUP,'B',KDOWN,'C',KRIGHT,'D',KLEFT
        .BYTE   'H',KHOME,'F',KEND
        .BYTE   1,KHOME,7,KHOME,4,KEND,8,KEND
        .BYTE   2,KINS,3,KDEL,5,KPGUP,6,KPGDN
GETKTE
;
; --------------------------------------------------------------
;  Text. The cursor is at the gap, so moving the cursor moves
;  characters over the gap.
;
;  FWD     move over the next character, in A. C=1 at the end
;  BACK    move back over a character, in A. C=1 at the begin
;  Both keep X and count lines in ROW
; --------------------------------------------------------------
FWD     JSR     ATEND
        BCS     FWD3
        LDY     #$00
        LDA     (GAPHI),Y
        STA     (GAPLO),Y
        INC     GAPHI
        BNE     FWD1
        INC     GAPHI+1
FWD1    JSR     INCLO
        CMP     #$0D
        BNE     FWD2
        INC     ROW
        BNE     FWD2
        INC     ROW+1
FWD2    CLC
FWD3    RTS
;
BACK    JSR     DELLO
        BCS     BACK2
        PHA
        LDA     GAPHI
        BNE     BACK1
        DEC     GAPHI+1
BACK1   DEC     GAPHI
        PLA
        STA     (GAPHI),Y
BACK2   RTS
;
;  DELLO   delete the character before the cursor, returns it in
;          A, Y = 0. C=1 at the begin
DELLO   LDA     GAPLO
        CMP     TXTB
        BNE     DELL1
        LDA     GAPLO+1
        CMP     TXTB+1
        BEQ     DELL4        ;C=1
DELL1   LDA     GAPLO
        BNE     DELL2
        DEC     GAPLO+1
DELL2   DEC     GAPLO
        LDY     #$00
        LDA     (GAPLO),Y
        CMP     #$0D
        BNE     DELL3
        PHA
        LDA     ROW
        BNE     DELL5
        DEC     ROW+1
DELL5   DEC     ROW
        PLA
DELL3   CLC
DELL4   RTS
;
INCLO   INC     GAPLO
        BNE     INCLO1
        INC     GAPLO+1
INCLO1  RTS
;
;  PUTTXT  insert A before the cursor. C=1 if the text is full.
;          One byte stays free for the $00 at the end. Keeps X
PUTTXT  PHA
        SEC
        LDA     GAPHI
        SBC     GAPLO
        TAY
        LDA     GAPHI+1
        SBC     GAPLO+1
        BNE     PUTT1
        CPY     #$02
        BCS     PUTT1
        PLA
        SEC
        RTS
PUTT1   PLA
        LDY     #$00
        STA     (GAPLO),Y
        JSR     INCLO
        CMP     #$0D
        BNE     PUTT2
        INC     ROW
        BNE     PUTT2
        INC     ROW+1
PUTT2   CLC
        RTS
;
;  ATEND   C=1 if the cursor is at the end of the text
;  ATEOL   C=1 if it is at the end of a line. Both keep X
ATEND   LDA     GAPHI
        CMP     TXTE
        BNE     ATEND1
        LDA     GAPHI+1
        CMP     TXTE+1
        BEQ     ATEND2       ;C=1
ATEND1  CLC
ATEND2  RTS
ATEOL   JSR     ATEND
        BCS     ATEOL1
        LDY     #$00
        LDA     (GAPHI),Y
        CMP     #$0D
        BEQ     ATEOL1       ;C=1
        CLC
ATEOL1  RTS
;
;  TOTOP, TOBOT, TOPOS  move the cursor to the begin, to the end or
;          to position SAVPOS (as LPTR). Faster than FWD and BACK
TOPOS   LDA     GAPLO
        CMP     SAVPOS
        LDA     GAPLO+1
        SBC     SAVPOS+1
        BCC     TOPOS1       ;forward
        LDA     SAVPOS
        LDX     SAVPOS+1
        JMP     MOVBCK
TOPOS1  LDA     SAVPOS       ;add the gap
        ADC     GAPHI        ;C = 0
        TAY
        LDA     SAVPOS+1
        ADC     GAPHI+1
        TAX
        TYA
        SEC
        SBC     GAPLO
        TAY
        TXA
        SBC     GAPLO+1
        TAX
        TYA
        JMP     MOVFWD
TOBOT   LDA     TXTE
        LDX     TXTE+1
;
;  MOVFWD  forward until GAPHI = A, X
MOVFWD  STA     LIMIT
        STX     LIMIT+1
        LDY     #$00
MOVF1   LDA     GAPHI
        CMP     LIMIT
        BNE     MOVF2
        LDA     GAPHI+1
        CMP     LIMIT+1
        BEQ     MOVF9
MOVF2   LDA     (GAPHI),Y
        STA     (GAPLO),Y
        CMP     #$0D
        BEQ     MOVF5
MOVF3   INC     GAPHI
        BNE     MOVF4
        INC     GAPHI+1
MOVF4   INC     GAPLO
        BNE     MOVF1
        INC     GAPLO+1
        BNE     MOVF1
MOVF5   INC     ROW
        BNE     MOVF3
        INC     ROW+1
        JMP     MOVF3
MOVF9   RTS
;
TOTOP   LDA     TXTB
        LDX     TXTB+1
;
;  MOVBCK  back until GAPLO = A, X
MOVBCK  STA     LIMIT
        STX     LIMIT+1
        LDY     #$00
MOVB1   LDA     GAPLO
        CMP     LIMIT
        BNE     MOVB2
        LDA     GAPLO+1
        CMP     LIMIT+1
        BEQ     MOVF9
        LDA     GAPLO
MOVB2   TAX                  ;low byte
        BNE     MOVB3
        DEC     GAPLO+1
MOVB3   DEC     GAPLO
        LDA     GAPHI
        BNE     MOVB4
        DEC     GAPHI+1
MOVB4   DEC     GAPHI
        LDA     (GAPLO),Y
        STA     (GAPHI),Y
        CMP     #$0D
        BNE     MOVB1
        LDA     ROW
        BNE     MOVB5
        DEC     ROW+1
MOVB5   DEC     ROW
        JMP     MOVB1
;
;  CLEAR   make the text empty
CLEAR   LDA     TXTB
        STA     GAPLO
        LDA     TXTB+1
        STA     GAPLO+1
        LDA     TXTE
        STA     GAPHI
        LDA     TXTE+1
        STA     GAPHI+1
        LDA     #$00
        STA     ROW
        STA     ROW+1
        STA     MARKON
        LDA     #$01
        STA     FULL
        RTS
;
;  OPNOLD  find the $00 after the text in the text area, cursor
;          to the begin. C=1 and an empty text if there is none
OPNOLD  LDA     TXTB
        STA     PTR
        LDA     TXTB+1
        STA     PTR+1
        LDY     #$00
OPN1    LDA     PTR
        CMP     TXTE
        BNE     OPN2
        LDA     PTR+1
        CMP     TXTE+1
        BEQ     OPN4         ;C=1
OPN2    LDA     (PTR),Y
        BEQ     OPN3
        JSR     INCPTR
        JMP     OPN1
OPN3    LDA     PTR
        STA     GAPLO
        LDA     PTR+1
        STA     GAPLO+1
        JSR     TOTOP
        LDA     #$00
        STA     ROW
        STA     ROW+1
        CLC
OPN4    RTS
;
INCPTR  INC     PTR
        BNE     INCP1
        INC     PTR+1
INCP1   RTS
;
;  GETP    next character of the text at PTR in A, skips the gap.
;          C=1 at the end of the text. Keeps X
GETP    LDA     PTR
        CMP     GAPLO
        BNE     GETP1
        LDA     PTR+1
        CMP     GAPLO+1
        BNE     GETP1
        LDA     GAPHI
        STA     PTR
        LDA     GAPHI+1
        STA     PTR+1
GETP1   LDA     PTR
        CMP     TXTE
        BNE     GETP2
        LDA     PTR+1
        CMP     TXTE+1
        BEQ     GETP3        ;C=1
GETP2   LDY     #$00
        LDA     (PTR),Y
        JSR     INCPTR
        INC     LPTR
        BNE     GETP4
        INC     LPTR+1
GETP4   CLC
GETP3   RTS
;
;  PTRCUR  PTR, LPTR = cursor
PTRCUR  LDA     GAPLO
        STA     PTR
        STA     LPTR
        LDA     GAPLO+1
        STA     PTR+1
        STA     LPTR+1
        RTS
;
;  PTRBCK  PTR, LPTR one back, before the gap only. Character in A,
;          C=1 at the begin. Keeps X
PTRBCK  LDA     PTR
        CMP     TXTB
        BNE     PTRB1
        LDA     PTR+1
        CMP     TXTB+1
        BEQ     PTRB3        ;C=1
PTRB1   LDA     PTR
        BNE     PTRB2
        DEC     PTR+1
        DEC     LPTR+1
PTRB2   DEC     PTR
        DEC     LPTR
        LDY     #$00
        LDA     (PTR),Y
        CLC
PTRB3   RTS
;
;  CALCOL  COL = column of the cursor (at most MAXCOL)
;          PTR = begin of the line. C=1 if it is the first line
CALCOL  JSR     PTRCUR
        LDX     #$00
CALC1   JSR     PTRBCK
        BCS     CALC3
        CMP     #$0D
        BEQ     CALC2
        CPX     #MAXCOL
        BEQ     CALC1
        INX
        BNE     CALC1
CALC2   JSR     INCPTR
        CLC
CALC3   STX     COL
        RTS
;
;  LINABV  A = number of lines above the cursor line, at most A
LINABV  STA     CNT
        JSR     PTRCUR
        LDX     #$00
LINA1   CPX     CNT
        BEQ     LINA2
        JSR     PTRBCK
        BCS     LINA2
        CMP     #$0D
        BNE     LINA1
        INX
        BNE     LINA1
LINA2   TXA
        RTS
;
; --------------------------------------------------------------
;  Screen
;
;  PRSTR   print the string at A (low), X (high), ended by $00
;          $01-$04 in it print an address: TXTB, TXTEN, SAVADR,
;          SAVEND
; --------------------------------------------------------------
PRSTR   STA     PRSLD+1      ;no page zero: also used after EDRES
        STX     PRSLD+2
        TYA
        PHA
        LDY     #$00
PRSLD   LDA     $FFFF,Y
        BEQ     PRS9
        CMP     #$05
        BCC     PRS2
        JSR     KPUT
PRS1    INY
        BNE     PRSLD
PRS9    PLA
        TAY
        RTS
PRS2    ASL     A            ;address
        TAX
        LDA     PRSADR-2,X
        STA     PRSHI+1
        LDA     PRSADR-1,X
        STA     PRSHI+2
        LDX     #$01
        JSR     PRSHI
        DEX
        JSR     PRSHI
        JMP     PRS1
PRSHI   LDA     $FFFF,X
PRBYT   PHA                  ;print A as two hex digits
        LSR     A
        LSR     A
        LSR     A
        LSR     A
        JSR     PRSNIB
        PLA
        AND     #$0F
PRSNIB  CMP     #$0A
        BCC     PRSN1
        ADC     #$06         ;C = 1
PRSN1   ADC     #$30
        JMP     KPUT
PRSADR  .WORD   TXTB,TXTEN,SAVADR,SAVEND
;
;  ESCAP   print ESC [
ESCAP   LDA     #$1B
        JSR     KPUT
        LDA     #'['
        JMP     KPUT
;
;  ESCK    clear up to the end of the line
ESCK    JSR     ESCAP
        LDA     #'K'
        JMP     KPUT
;
;  GOTO    cursor to row A, column X (from 0)
GOTO    PHA
        JSR     ESCAP
        PLA
        JSR     DECOUT
        LDA     #$3B
        JSR     KPUT
        TXA
        JSR     DECOUT
        LDA     #'H'
        JMP     KPUT
;
;  DECOUT  print A+1 decimal, 1-99. Keeps X
DECOUT  CLC
        ADC     #$01
        LDY     #'0'-1
        SEC
DECO1   INY
        SBC     #10
        BCS     DECO1
        ADC     #10+'0'
        CPY     #'0'
        BEQ     DECO2
        PHA
        TYA
        JSR     KPUT
        PLA
DECO2   JMP     KPUT
;
;  GOCUR   screen cursor to the text cursor
GOCUR   SEC
        LDA     COL
        SBC     LEFTC
        TAX
        LDA     ROW
        JMP     GOTO
;
;  REGION  scroll the rows A-TXROWS only. NOREG all text rows
REGION  PHA
        JSR     ESCAP
        PLA
        JSR     DECOUT
        LDA     #SREG&$FF
        LDX     #SREG/256
        JMP     PRSTR
NOREG   LDA     #$00
        BEQ     REGION
;
;  SETREV  reverse video on (A<>0) or off, if it is not already.
;          Keeps X
SETREV  CMP     REVON
        BEQ     SETR2
        STA     REVON
        JSR     ESCAP
        LDA     REVON
        BEQ     SETR1
        LDA     #'7'
        JSR     KPUT
SETR1   LDA     #'m'
        JMP     KPUT
SETR2   RTS
;
;  SCRINI  prepare the screen
SCRINI  LDA     #SINIT&$FF
        LDX     #SINIT/256
        JSR     PRSTR
        LDA     #$00
        STA     REVON
        JSR     NOREG
;
;  STATUS  help on the last row
STATUS  LDX     #$02         ;INS or OVR in the text
        LDA     OVERF
        BEQ     STAT1
        LDX     #$05
STAT1   LDY     #$02
STAT2   LDA     MINSOV,X
        STA     MHELPM,Y
        DEX
        DEY
        BPL     STAT2
        LDA     #MHELP&$FF
        LDX     #MHELP/256
        JSR     MSGOUT
        LDA     #$00
        STA     MSGF
        RTS
;
;  MSGOUT  print string A, X on the last row
MSGOUT  PHA
        TXA
        PHA
        LDA     #TXROWS
        LDX     #$00
        JSR     GOTO
        LDA     #$01
        STA     MSGF
        JSR     SETREV
        PLA
        TAX
        PLA
        JSR     PRSTR
        LDA     #$00
        STA     NOGO
        JSR     SETREV
        JMP     ESCK
;
;  SETSEL  SELLO, SELHI = selection. Nothing: both 0
SETSEL  LDA     #$00
        STA     SELLO
        STA     SELLO+1
        STA     SELHI
        STA     SELHI+1
        LDA     MARKON
        BEQ     SETS2
        LDA     MARK         ;MARK before the cursor?
        CMP     GAPLO
        LDA     MARK+1
        SBC     GAPLO+1
        BCS     SETS1
        LDA     MARK
        STA     SELLO
        LDA     MARK+1
        STA     SELLO+1
        LDA     GAPLO
        STA     SELHI
        LDA     GAPLO+1
        STA     SELHI+1
        RTS
SETS1   LDA     GAPLO
        STA     SELLO
        LDA     GAPLO+1
        STA     SELLO+1
        LDA     MARK
        STA     SELHI
        LDA     MARK+1
        STA     SELHI+1
SETS2   RTS
;
;  INSEL   A = 1 if LPTR is in the selection, else 0. Keeps X
INSEL   LDA     LPTR
        CMP     SELLO
        LDA     LPTR+1
        SBC     SELLO+1
        BCC     INSEL1       ;before it
        LDA     LPTR
        CMP     SELHI
        LDA     LPTR+1
        SBC     SELHI+1
        BCS     INSEL1       ;after it
        LDA     #$01
        RTS
INSEL1  LDA     #$00
        RTS
;
;  DRWLIN  print the line at PTR, from its begin, on the screen row
;          of the cursor
;  DRWRST  X = column of PTR: print the rest of the line. C=1 if
;          nothing was printed
DRWLIN  LDX     #$00
DRWRST  LDA     #$00
        STA     DRAWN
DRWL1   JSR     INSEL
        STA     TMP
        JSR     GETP
        BCS     DRWL8        ;end of the text
        STA     TMP+1
        CPX     #$FF         ;more than 255 columns
        BEQ     DRWL3
        TXA                  ;in the window?
        SEC
        SBC     LEFTC
        BCC     DRWL3
        CMP     #WIDTH
        BCS     DRWL3
        LDA     TMP
        JSR     SETREV
        LDA     TMP+1
        CMP     #$0D
        BEQ     DRWL4
        CMP     #$20         ;control characters as a dot
        BCC     DRWL5
        CMP     #$7F
        BCC     DRWL6
DRWL5   LDA     #'.'
DRWL6   JSR     KPUT
        STA     DRAWN
DRWL3   LDA     TMP+1
        CMP     #$0D
        BEQ     DRWL8
        CPX     #$FF
        BEQ     DRWL1
        INX
        BNE     DRWL1
DRWL4   LDA     TMP          ;selected CR: reverse space
        BEQ     DRWL8
        LDA     #' '
        JSR     KPUT
        STA     DRAWN
DRWL8   LDA     #$00
        JSR     SETREV
        JSR     ESCK
        CLC
        LDA     DRAWN
        BNE     DRWL9
        SEC
DRWL9   RTS
;
;  SEEK    PTR = begin of the line on screen row A
SEEK    STA     TMP
        JSR     PTRCUR
        LDA     ROW
        SEC
        SBC     TMP
        BCC     SEEK3        ;below the cursor
        TAX
        INX                  ;number of CRs to find
SEEK1   JSR     PTRBCK
        BCS     SEEK9
        CMP     #$0D
        BNE     SEEK1
        DEX
        BNE     SEEK1
        JSR     INCPTR
        INC     LPTR
        BNE     SEEK9
        INC     LPTR+1
SEEK9   RTS
SEEK3   EOR     #$FF         ;TMP - ROW
        TAX
        INX
SEEK4   JSR     GETP
        BCS     SEEK9
        CMP     #$0D
        BNE     SEEK4
        DEX
        BNE     SEEK4
        RTS
;
;  DRWROW  print the screen rows A up to and including X
DRWROW  STA     DROW
        STX     DLAST
        JSR     SETSEL
        LDA     DROW
        JSR     SEEK
        LDA     DROW
        LDX     #$00
        JSR     GOTO
DRWR1   JSR     DRWLIN
        LDA     DROW
        CMP     DLAST
        BCS     DRWR2
        INC     DROW
        LDA     #$0D         ;next row
        JSR     KPUT
        LDA     #$0A
        JSR     KPUT
        BNE     DRWR1
DRWR2   LDA     #$00
        STA     NOGO
        RTS
;
;  CLIP    signed row A (low), X (high) to a row on the screen in A
CLIP    CPX     #$00
        BMI     CLIP1
        BNE     CLIP2
        CMP     #TXROWS
        BCC     CLIP3
CLIP2   LDA     #TXROWS-1
CLIP3   RTS
CLIP1   LDA     #$00
        RTS
;
;  DRWRNG  print the rows between row A, X (signed) and the cursor
DRWRNG  JSR     CLIP
        PHA
        LDA     ROW
        LDX     ROW+1
        JSR     CLIP
        STA     TMP
        PLA
        CMP     TMP
        BCS     DRWN1
        LDX     TMP
        JMP     DRWROW
DRWN1   TAX
        LDA     TMP
        JMP     DRWROW
;
;  SETROW  the cursor line comes on row A: ROW, MROW and OLDROW
;          change with the screen
SETROW  SEC
        SBC     ROW
        STA     TMP
        LDA     #$00
        SBC     ROW+1
        STA     TMP+1
        LDX     #$04
SETRW1  CLC
        LDA     ROW,X
        ADC     TMP
        STA     ROW,X
        LDA     ROW+1,X
        ADC     TMP+1
        STA     ROW+1,X
        DEX
        DEX
        BPL     SETRW1
        RTS
;
; --------------------------------------------------------------
;  UPDATE  bring the screen up to date after a command
;    FULL   <>0: all rows
;    BELOW  <>0: from the cursor row to the end
;    LINEF  <>0: the cursor row
;    MARKON <>0: the rows between the old and the new cursor row
;    NOGO   <>0: the screen cursor is already right
; --------------------------------------------------------------
UPDATE  JSR     CALCOL
        LDA     COL          ;in the window?
        SEC
        SBC     LEFTC
        BCC     UPD1
        CMP     #WIDTH
        BCC     UPD3
UPD1    LDA     COL          ;no, other LEFTC
        CMP     #WIDTH
        BCS     UPD2
        LDA     #40          ;gives 0
UPD2    SEC
        SBC     #40
        STA     LEFTC
        LDA     #$01
        STA     FULL
UPD3    LDA     ROW+1        ;row on the screen?
        BMI     UPD5
        BNE     UPD6
        LDA     ROW
        CMP     #TXROWS
        BCC     UPD7
        BNE     UPD6
        LDA     FULL
        BNE     UPD6
        LDA     #TXROWS-1    ;one below: scroll up
        LDX     #$00
        JSR     GOTO
        LDA     #$0A         ;LF: the console of the KIM-1 Simulator
        JSR     KPUT         ;ignores the region in ESC D
        LDA     #TXROWS-1
UPD4    STA     TMP1
        JSR     SETROW
        LDA     TMP1
        TAX
        JSR     DRWROW
        JMP     UPD8
UPD5    AND     ROW          ;one above: scroll down
        CMP     #$FF
        BNE     UPD6
        LDA     FULL
        BNE     UPD6
        LDX     #$00
        JSR     GOTO0
        LDA     #'M'
        JSR     ESCCH
        LDA     #$00
        BEQ     UPD4
UPD6    LDA     #TXROWS/2    ;far away: cursor in the middle
        BNE     UPD6A
UPD7    LDA     FULL
        BEQ     UPD8
        LDA     ROW
UPD6A   JSR     LINABV
        JSR     SETROW
        LDA     #$00
        LDX     #TXROWS-1
        BNE     UPD10
UPD8    LDA     BELOW
        BEQ     UPD9
        LDA     ROW
        LDX     #TXROWS-1
        BNE     UPD10
UPD9    LDA     MARKON
        BEQ     UPD9A
        LDA     SELDON       ;already done by CLEFT, CRIGHT?
        BNE     UPD11
        LDA     OLDROW
        LDX     OLDROW+1
        JSR     DRWRNG
        JMP     UPD11
UPD9A   LDA     LINEF
        BEQ     UPD11
        LDA     ROW
        TAX
UPD10   JSR     DRWROW
UPD11   LDA     KEEPG        ;column for up and down
        BNE     UPD12
        LDA     COL
        STA     GOAL
UPD12   LDA     MSGF         ;help back
        CMP     #$02
        BNE     UPD13
        JSR     STATUS
UPD13   LDA     NOGO
        BNE     UPD14
        JSR     GOCUR
UPD14   LDA     #$00
        STA     FULL
        STA     BELOW
        STA     LINEF
        STA     SELDON
        STA     KEEPG
        STA     NOGO
        RTS
;
GOTO0   LDA     #$00
        JMP     GOTO
;
;  ESCCH   print ESC and A
ESCCH   PHA
        LDA     #$1B
        JSR     KPUT
        PLA
        JMP     KPUT
;
BEEP    LDA     #$07
        JMP     KPUT
;
; --------------------------------------------------------------
;  Commands that move the cursor
;
;  PREMOV  Shift starts a selection. A cursor key without Shift
;          ends a selection that was made with Shift
; --------------------------------------------------------------
PREMOV  LDA     SHIFT
        BEQ     PREM1
        LDA     MARKON
        BNE     PREM2
        LDA     #$01
        STA     SHSEL
        JMP     SETMRK
PREM1   LDA     MARKON
        BEQ     PREM2
        LDA     SHSEL
        BEQ     PREM2
        JMP     DROPSL
PREM2   RTS
;
SETMRK  LDA     GAPLO
        STA     MARK
        LDA     GAPLO+1
        STA     MARK+1
        LDA     ROW
        STA     MROW
        LDA     ROW+1
        STA     MROW+1
        LDA     #$01
        STA     MARKON
        RTS
;
;  DROPSL  end the selection, print its rows normal
DROPSL  LDA     MARKON
        BEQ     DROPS1
        LDA     #$00
        STA     MARKON
        LDA     MROW
        LDX     MROW+1
        JSR     DRWRNG
        JMP     GOCUR
DROPS1  RTS
;
CLEFT   JSR     PREMOV
        JSR     BACK
        BCS     CLEFT9
        CMP     #$0D
        BEQ     CLEFT9
        LDX     MARKON       ;selecting: print this character again
        BEQ     CLEFT9
        LDA     COL
        CMP     #MAXCOL
        BCS     CLEFT9
        CMP     LEFTC
        BEQ     CLEFT9       ;C=1 or equal: window moves
        JSR     SETSEL
        JSR     PTRCUR
        DEC     COL          ;no backspace: some terminals erase
        JSR     GOCUR
        JSR     ONECHR
        JSR     GOCUR
CLEFT8  LDA     #$01
        STA     SELDON
        STA     NOGO
CLEFT9  RTS
;
CRIGHT  LDA     COL
        STA     TMP1
        JSR     PREMOV
        JSR     FWD
        BCS     CLEFT9
        CMP     #$0D
        BEQ     CLEFT9
        LDX     MARKON
        BEQ     CLEFT9
        LDA     TMP1
        CMP     #MAXCOL-1
        BCS     CLEFT9
        SEC
        SBC     LEFTC
        CMP     #WIDTH-1
        BCS     CLEFT9       ;window moves
        JSR     SETSEL
        JSR     PTRCUR
        JSR     PTRBCK
        JSR     ONECHR
        JMP     CLEFT8
;
;  ONECHR  print the character at PTR as it is in the selection
ONECHR  JSR     INSEL
        JSR     SETREV
        JSR     GETP
        CMP     #$20
        BCC     ONEC1
        CMP     #$7F
        BCC     ONEC2
ONEC1   LDA     #'.'
ONEC2   JSR     KPUT
        LDA     #$00
        JMP     SETREV
;
CHOME   JSR     PREMOV
CHOME1  JSR     BACK
        BCS     CHOME2
        CMP     #$0D
        BNE     CHOME1
        JMP     FWD
CHOME2  RTS
;
CEND    JSR     PREMOV
CEND1   JSR     ATEOL
        BCS     CHOME2
        JSR     FWD
        JMP     CEND1
;
CTOP    JSR     PREMOV
        JMP     TOTOP
CBOT    JSR     PREMOV
        JMP     TOBOT
;
CUP     JSR     PREMOV
        INC     KEEPG
;
;  UP1     one line up. C=1 if this is the first line
UP1     JSR     CALCOL
        BCS     UP1D
UP1A    JSR     BACK
        CMP     #$0D
        BNE     UP1A
        JSR     CALCOL       ;PTR = begin of the line above
        CLC
        LDA     PTR
        ADC     GOAL
        TAY
        LDA     PTR+1
        ADC     #$00
        TAX
        TYA                  ;line shorter than GOAL?
        CMP     GAPLO
        TXA
        SBC     GAPLO+1
        BCS     UP1C
        TYA
        JSR     MOVBCK
UP1C    CLC
UP1D    RTS
;
CDOWN   JSR     PREMOV
        INC     KEEPG
;
;  DN1     one line down. C=1 if this is the last line
DN1     LDA     GAPHI
        STA     PTR
        LDA     GAPHI+1
        STA     PTR+1
DN1A    JSR     GETP1        ;is there a CR?
        BCS     DN1E
        CMP     #$0D
        BNE     DN1A
DN1B    JSR     FWD
        CMP     #$0D
        BNE     DN1B
        LDX     #$00
DN1C    CPX     GOAL
        BCS     DN1D
        JSR     ATEOL
        BCS     DN1D
        JSR     FWD
        INX
        BNE     DN1C
DN1D    CLC
DN1E    RTS
;
CPGUP   LDA     #$00
        BEQ     PAGE
CPGDN   LDA     #$01
PAGE    STA     PGDIR
        JSR     PREMOV
        INC     KEEPG
        LDA     ROW          ;the cursor stays on this row
        STA     PGROW
        LDA     #TXROWS-1
        STA     PGCNT
PAGE1   LDA     PGDIR
        BNE     PAGE2
        JSR     UP1
        JMP     PAGE3
PAGE2   JSR     DN1
PAGE3   BCS     PAGE4
        DEC     PGCNT
        BNE     PAGE1
PAGE4   LDA     PGCNT
        CMP     #TXROWS-1
        BEQ     PAGE5        ;did not move
        LDA     PGROW
        JSR     SETROW
        LDA     #$01
        STA     FULL
PAGE5   RTS
;
CDRAW   JSR     SCRINI
        LDA     #$01
        STA     FULL
        RTS
;
;  CLINE   go to a line, 1 is the first. Only Return: CDRAW
CLINE   JSR     DROPSL
        LDA     #MLINE&$FF
        LDX     #MLINE/256
        JSR     ASK
        BCS     PAGE5
        LDX     INLEN
        BEQ     CDRAW
        CPX     #$05         ;at most 4 digits
        BCS     CLIN9
        LDX     #$00
        STX     CNT
        STX     CNT+1
CLIN1   LDA     INBUF,X      ;CNT = number, BCD
        SEC
        SBC     #'0'
        CMP     #10
        BCS     CLIN9
        LDY     #$04
CLIN2   ASL     CNT
        ROL     CNT+1
        DEY
        BNE     CLIN2
        ORA     CNT
        STA     CNT
        INX
        CPX     INLEN
        BNE     CLIN1
        LDA     GAPLO
        STA     SAVPOS
        LDA     GAPLO+1
        STA     SAVPOS+1
        JSR     TOTOP
        JSR     CLIND        ;line 0 is also the first
        BCC     CLIN8
CLIN3   JSR     CLIND
        BCC     CLIN8
CLIN4   JSR     FWD          ;to the next line
        BCS     CLIN7
        CMP     #$0D
        BNE     CLIN4
        BEQ     CLIN3
CLIN7   JSR     TOPOS        ;no such line, back
CLIN9   JMP     CNEXT9
;
;  CLIND   CNT = CNT - 1, BCD. C=0 if it was 0
CLIND   SED
        SEC
        LDA     CNT
        SBC     #$01
        STA     CNT
        LDA     CNT+1
        SBC     #$00
        STA     CNT+1
        CLD
CLIN8   RTS
;
CQUIT   LDA     #$01
        STA     QUITF
        RTS
;
; --------------------------------------------------------------
;  Commands that change the text
; --------------------------------------------------------------
INSCH   JSR     DROPSL
        LDA     COL
        CMP     #MAXCOL
        BCS     INSCH8
        LDA     OVERF        ;overwrite: remove the next character
        BEQ     INSCH1
        JSR     ATEOL
        BCS     INSCH1       ;not at the end of the line
        INC     GAPHI
        BNE     INSCH1
        INC     GAPHI+1
INSCH1  LDA     KEY
        JSR     PUTTXT
        BCS     INSFUL
        SEC
        LDA     COL
        SBC     LEFTC
        INC     COL
        CMP     #WIDTH-1
        BCS     INSCH9       ;the window moves
        LDA     KEY
        JSR     KPUT
        LDA     OVERF
        BNE     INSCH7
        JSR     ATEOL
        BCS     INSCH7       ;at the end of the line
;
;  RESTLN  print the text behind the cursor again
RESTLN  LDA     COL
        CMP     #MAXCOL
        BCC     RESTL1
        JMP     JOIN2        ;column not known: the whole line
RESTL1  JSR     SETSEL
        JSR     PTRCUR
        LDX     COL
        JSR     DRWRST
        BCS     INSCH7
        JSR     GOCUR        ;back to the cursor
INSCH7  LDA     #$01
        STA     NOGO
INSCH9  RTS
INSCH8  JMP     BEEP
INSFUL  LDA     #MFULL&$FF
        LDX     #MFULL/256
ERRMSG  JSR     MSGOUT
        JMP     BEEP
;
;  COVER   insert or overwrite. A LF after a CR is ignored, that
;          comes from pasted text
COVER   LDA     KEY
        CMP     #$0A
        BNE     COVER1
        LDA     LASTK
        CMP     #$0D
        BEQ     COVER2
COVER1  LDA     OVERF
        EOR     #$01
        STA     OVERF
        JMP     STATUS
COVER2  RTS
;
CTAB    LDA     OVERF        ;always insert
        PHA
        LDA     #$00
        STA     OVERF
        JSR     CTAB0
        PLA
        STA     OVERF
        RTS
CTAB0   LDA     #' '
        STA     KEY
CTAB1   LDA     COL
        CMP     #MAXCOL
        BCS     INSCH9
        JSR     INSCH
        LDA     MSGF         ;full?
        CMP     #$01
        BEQ     INSCH9
        LDA     COL
        AND     #$07
        BNE     CTAB1
        RTS
;
CENTER  JSR     DROPSL
        LDA     #$0D
        JSR     PUTTXT
        BCS     INSFUL
        JSR     ESCK
        LDA     LEFTC
        BNE     CENT2        ;the window moves
        LDA     ROW
        CMP     #TXROWS
        BCS     CENT2        ;UPDATE scrolls
        CMP     #TXROWS-1
        BCS     CENT1        ;last row
#IF INSLIN == 0
        LDA     #$01         ;print from the cursor row
        STA     BELOW
        BNE     CENT2        ;always
#ENDIF
#IF INSLIN == 1
        LDX     #$00         ;move the rows below one down
        JSR     GOTO
        LDA     #SINSL&$FF
        LDX     #SINSL/256
        JSR     PRSTR
#ENDIF
#IF INSLIN == 2
        JSR     REGION       ;move the rows below one down
        LDA     ROW
        LDX     #$00
        JSR     GOTO
        LDA     #'M'
        JSR     ESCCH
        JSR     NOREG
#ENDIF
CENT1   LDA     #$01
        STA     LINEF
CENT2   LDA     #$00
        STA     NOGO
        RTS
;
CBS     LDA     MARKON
        BNE     DELSEL
        JSR     DELLO
        BCS     CBS9
        CMP     #$0D
        BEQ     JOIN
        LDA     COL
        CMP     #MAXCOL
        BCC     CBS1
        JMP     JOIN2        ;print the whole line
CBS1    LDA     LEFTC
        CMP     COL
        BCS     CBS8         ;the window moves
        DEC     COL
        LDA     #$08
        JSR     KPUT
        JMP     RESTLN
CBS9    JMP     BEEP
CBS8    RTS
;
CDEL    LDA     MARKON
        BNE     DELSEL
        JSR     ATEND
        BCS     CBS9
        LDY     #$00
        LDA     (GAPHI),Y
        INC     GAPHI
        BNE     CDEL1
        INC     GAPHI+1
CDEL1   CMP     #$0D
        BEQ     JOIN
        JMP     RESTLN
;
;  JOIN    two lines became one: move the rows below one up
JOIN    LDA     ROW+1
        BMI     JOIN3        ;above the screen
        LDX     ROW
        INX
        CPX     #TXROWS
        BCS     JOIN2        ;no rows below
        CPX     #TXROWS-1
        BCS     JOIN1
        TXA
        JSR     REGION
        LDA     #TXROWS-1
        LDX     #$00
        JSR     GOTO
        LDA     #$0A
        JSR     KPUT
        JSR     NOREG
JOIN1   LDA     #TXROWS-1
        TAX
        JSR     DRWROW
JOIN2   LDA     #$01
        STA     LINEF
        RTS
JOIN3   LDA     #$01
        STA     FULL
        RTS
;
;  DELSEL  delete the selection
DELSEL  JSR     SETSEL
        LDA     #$00
        STA     MARKON
        LDA     SELHI        ;cursor to the end of it
        STA     SAVPOS
        LDA     SELHI+1
        STA     SAVPOS+1
        JSR     TOPOS
DELS1   LDA     GAPLO
        CMP     SELLO
        BNE     DELS2
        LDA     GAPLO+1
        CMP     SELLO+1
        BEQ     DELS3
DELS2   JSR     DELLO
        JMP     DELS1
DELS3   LDA     #$01
        STA     BELOW
        RTS
;
CMARK   LDA     MARKON
        BNE     CMARK1
        STA     SHSEL
        JSR     SETMRK
        LDA     #MMARK&$FF
        LDX     #MMARK/256
        JMP     MSGOUT
CMARK1  JMP     DROPSL
;
;  CCOPY   copy the selection to the cut and paste area
;  CCUT    and delete it
CCOPY   JSR     COPY
        BCS     CCOP1
        JSR     DROPSL
        LDA     #MCOPY&$FF
        LDX     #MCOPY/256
        JMP     MSGOUT
CCUT    JSR     COPY
        BCC     DELSEL
CCOP1   RTS
;
;  COPY    C=1 and a message if it is not possible
COPY    LDA     #MNOSEL&$FF
        LDX     #MNOSEL/256
        LDY     MARKON
        BEQ     COPY9
        JSR     SETSEL
        SEC                  ;length
        LDA     SELHI
        SBC     SELLO
        STA     CNT
        LDA     SELHI+1
        SBC     SELLO+1
        STA     CNT+1
        SEC                  ;room
        LDA     CLPE
        SBC     CLPB
        STA     TMP
        LDA     CLPE+1
        SBC     CLPB+1
        STA     TMP+1
        LDA     TMP
        CMP     CNT
        LDA     TMP+1
        SBC     CNT+1
        BCS     COPY1
        LDA     #MLARGE&$FF
        LDX     #MLARGE/256
COPY9   JSR     ERRMSG
        SEC
        RTS
COPY1   LDA     CNT
        STA     CLPLEN
        LDA     CNT+1
        STA     CLPLEN+1
        LDA     CLPB
        STA     DST
        LDA     CLPB+1
        STA     DST+1
        JSR     PTRSEL       ;PTR = begin of the selection
COPY2   LDA     LPTR
        CMP     SELHI
        BNE     COPY3
        LDA     LPTR+1
        CMP     SELHI+1
        BEQ     COPY4
COPY3   JSR     GETP
        BCS     COPY4
        STA     (DST),Y
        INC     DST
        BNE     COPY2
        INC     DST+1
        BNE     COPY2
COPY4   CLC
        RTS
;
;  PTRSEL  PTR, LPTR = SELLO
PTRSEL  LDA     SELLO
        STA     PTR
        STA     LPTR
        LDA     SELLO+1
        STA     PTR+1
        STA     LPTR+1
        LDA     SELLO        ;behind the cursor: add the gap
        CMP     GAPLO
        LDA     SELLO+1
        SBC     GAPLO+1
        BCC     PTRS1
        CLC
        LDA     PTR
        ADC     GAPHI
        TAX
        LDA     PTR+1
        ADC     GAPHI+1
        TAY
        SEC
        TXA
        SBC     GAPLO
        STA     PTR
        TYA
        SBC     GAPLO+1
        STA     PTR+1
PTRS1   RTS
;
;  CPASTE  insert the cut and paste area at the cursor
CPASTE  JSR     DROPSL
        LDA     CLPLEN
        STA     CNT
        ORA     CLPLEN+1
        BEQ     CPAS5        ;empty
        LDA     CLPLEN+1
        STA     CNT+1
        JSR     ROOM
        BCS     CPAS6
        LDA     CLPB
        STA     DST
        LDA     CLPB+1
        STA     DST+1
        LDA     ROW          ;first changed row
        STA     PGROW
CPAS1   LDY     #$00
        LDA     (DST),Y
        JSR     PUTTXT
        INC     DST
        BNE     CPAS2
        INC     DST+1
CPAS2   LDA     CNT
        BNE     CPAS3
        DEC     CNT+1
CPAS3   DEC     CNT
        LDA     CNT
        ORA     CNT+1
        BNE     CPAS1
        LDA     ROW+1        ;still on the screen?
        BNE     CPAS4
        LDA     ROW
        CMP     #TXROWS
        BCS     CPAS4
        LDA     PGROW        ;print from the first changed row
        LDX     #TXROWS-1
        JMP     DRWROW
CPAS4   LDA     #$01
        STA     FULL
        RTS
CPAS5   JMP     BEEP
CPAS6   JMP     INSFUL
;
;  ROOM    C=1 if there is no room for CNT characters and the $00
ROOM    SEC
        LDA     GAPHI
        SBC     GAPLO
        STA     TMP
        LDA     GAPHI+1
        SBC     GAPLO+1
        STA     TMP+1
        LDA     CNT
        CMP     TMP
        LDA     CNT+1
        SBC     TMP+1
        RTS
;
CNEW    LDA     #MNEW&$FF
        LDX     #MNEW/256
        JSR     MSGOUT
        JSR     GETKEY
        LDX     #$02
        STX     MSGF
        AND     #$DF
        CMP     #'Y'
        BNE     CNEW1
        JMP     CLEAR
CNEW1   RTS
;
; --------------------------------------------------------------
;  Find and replace
; --------------------------------------------------------------
CFIND   JSR     DROPSL
        JSR     ASKFND
        BCS     CNEW1
        LDX     #$00         ;something new: from the cursor
        LDA     INLEN
        BNE     CNEXT1
CNEXT   JSR     DROPSL       ;the same as before:
        LDX     #$01         ;from the next character
CNEXT1  LDA     FNDLEN
        BEQ     CNEXT9
        LDA     GAPLO
        STA     SAVPOS
        LDA     GAPLO+1
        STA     SAVPOS+1
        JSR     SEARCH
        BCC     CNEW1
        JSR     TOTOP        ;not found: again from the begin
        LDX     #$00
        JSR     SEARCH
        BCC     CNEW1
        JSR     TOPOS        ;not found, back
CNEXT9  LDA     #MNOFND&$FF
        LDX     #MNOFND/256
        JMP     ERRMSG
;
;  ASKFND  ask what to find. Return only: the same as before
ASKFND  LDA     #MFIND&$FF
        LDX     #MFIND/256
        JSR     ASK
        BCS     ASKF2
        LDX     INLEN
        BEQ     ASKF2        ;C=0
        STX     FNDLEN
ASKF1   LDA     INBUF-1,X
        STA     FNDBUF-1,X
        DEX
        BNE     ASKF1
        CLC
ASKF2   RTS
;
;  SEARCH  search from X characters after the cursor to the end of
;          the text. C=0: found, the cursor is there
SEARCH  TXA
        CLC
        ADC     GAPHI
        STA     PTR
        LDA     #$00
        ADC     GAPHI+1
        STA     PTR+1
        SEC                  ;last possible place
        LDA     TXTE
        SBC     FNDLEN
        STA     TMP
        LDA     TXTE+1
        SBC     #$00
        STA     TMP+1
SEAR1   LDA     TMP
        CMP     PTR
        LDA     TMP+1
        SBC     PTR+1
        BCC     SEAR5        ;not found
        LDY     #$00
SEAR2   LDA     (PTR),Y
        CMP     FNDBUF,Y
        BNE     SEAR3
        INY
        CPY     FNDLEN
        BNE     SEAR2
        LDA     PTR          ;found, move the cursor
        LDX     PTR+1
        JSR     MOVFWD
        CLC
        RTS
SEAR3   JSR     INCPTR
        JMP     SEAR1
SEAR5   SEC
        RTS
;
;  CREPL   replace from the cursor to the end of the text
CREPL   JSR     DROPSL
        JSR     ASKFND
        BCS     ASKF2
        LDA     FNDLEN
        BNE     CREP0
        JMP     CNEXT9
CREP0   LDA     #MREPL&$FF
        LDX     #MREPL/256
        JSR     ASK
        BCS     ASKF2
        LDA     #$00
        STA     RALL
CREP1   LDX     #$00
CREP2   JSR     SEARCH
        BCS     CREP9        ;no more
        LDA     RALL
        BNE     CREP4
        STA     MSGF         ;A = 0
        JSR     UPDATE       ;show it
        LDA     #MASK&$FF
        LDX     #MASK/256
        JSR     MSGOUT
        JSR     GOCUR
        JSR     GETKEY
        AND     #$DF
        CMP     #'N'
        BNE     CREP3
        LDX     #$01
        BNE     CREP2
CREP3   CMP     #'Y'
        BEQ     CREP4
        CMP     #'A'
        BNE     CREP9
        STA     RALL
CREP4   LDA     INLEN        ;room?
        STA     CNT
        LDA     #$00
        STA     CNT+1
        JSR     ROOM
        BCS     CREP8
        LDA     FNDLEN       ;remove the old text
        CLC
        ADC     GAPHI
        STA     GAPHI
        BCC     CREP5
        INC     GAPHI+1
CREP5   LDX     #$00         ;insert the new text
CREP6   CPX     INLEN
        BEQ     CREP7
        LDA     INBUF,X
        JSR     PUTTXT
        INX
        BNE     CREP6
CREP7   LDA     #$01
        LDX     RALL
        BEQ     CREP7A
        STA     FULL
        BNE     CREP1
CREP7A  LDA     ROW          ;print this line
        TAX
        JSR     DRWROW
        JMP     CREP1
CREP8   JMP     INSFUL
CREP9   LDA     #MDONE&$FF
        LDX     #MDONE/256
        JMP     MSGOUT
;
; --------------------------------------------------------------
;  ASK     print question A, X and read the answer in INBUF, INLEN.
;          C=1 if ^C was typed
; --------------------------------------------------------------
ASK     JSR     MSGOUT
        LDA     #$00
        STA     INLEN
        JSR     ASKPOS
ASK1    JSR     GETKEY
        LDX     #$02
        STX     MSGF
        LDX     INLEN
        CMP     #$0D
        BEQ     ASK8         ;ready
        CMP     #$03
        BEQ     ASK9         ;C=1
        CMP     #$08
        BEQ     ASK3
        CMP     #$7F
        BEQ     ASK3
        BCS     ASK1         ;cursor keys
        CMP     #$20
        BCC     ASK1
        CPX     #INMAX
        BCS     ASK2
        STA     INBUF,X
        INC     INLEN
        JSR     KPUT
        JMP     ASK1
ASK2    JSR     BEEP
        JMP     ASK1
ASK3    TXA                  ;backspace
        BEQ     ASK2
        DEC     INLEN
        LDA     #SBSP&$FF
        LDX     #SBSP/256
        JSR     PRSTR
        JMP     ASK1
ASK8    CLC
ASK9    RTS
;
;  ASKPOS  the answer starts in column 45
ASKPOS  LDA     #TXROWS
        LDX     #44
        JMP     GOTO
;
; --------------------------------------------------------------
;  Save: store the text in the text area. Load from memory
; --------------------------------------------------------------
CSAVE   JSR     DROPSL
        LDA     GAPLO        ;remember the cursor
        STA     SAVPOS
        LDA     GAPLO+1
        STA     SAVPOS+1
        JSR     TOBOT        ;close the gap: the text is in one piece
        LDY     #$00
        TYA
        STA     (GAPLO),Y
        LDA     GAPLO
        STA     SAVEND
        LDA     GAPLO+1
        STA     SAVEND+1
        SEC                  ;length of the text after the cursor
        SBC     SAVPOS+1
        TAX
        LDA     GAPLO
        SEC
        SBC     SAVPOS
        STA     CNT
        BCS     CSAV1
        DEX
CSAV1   STX     CNT+1
        JSR     ROOM         ;does it fit in the gap?
        BCS     CSAV2        ;no: the cursor stays at the end
        JSR     TOPOS        ;back, the stored text is not changed
CSAV2   LDA     #MSAVED&$FF
        LDX     #MSAVED/256
        JMP     MSGOUT
CSAV8   LDA     #MBADAD&$FF
        LDX     #MBADAD/256
        JMP     ERRMSG
CSAV9   RTS
;
;  CHKADR  C=1 if SAVADR up to SAVEND is in page 0 or 1, or is used
;          by the editor
CHKADR  LDA     SAVADR+1
        CMP     #$02
        BCC     CHKA9
        LDX     #$08         ;editor, text, cut and paste
CHKA1   LDA     SAVEND       ;ends before it?
        CMP     CHKTAB,X
        LDA     SAVEND+1
        SBC     CHKTAB+1,X
        BCC     CHKA2
        LDA     SAVADR       ;begins after it?
        CMP     CHKTAB+2,X
        LDA     SAVADR+1
        SBC     CHKTAB+3,X
        BCC     CHKA9
CHKA2   TXA
        SEC
        SBC     #$04
        TAX
        BPL     CHKA1
        LDA     SAVADR
        STA     DST
        LDA     SAVADR+1
        STA     DST+1
        CLC
        RTS
CHKA9   SEC
        RTS
;
CLOAD   JSR     DROPSL
        LDA     #MLOAD&$FF
        LDX     #MLOAD/256
        JSR     ASKADR
        BCS     CSAV9
        LDA     SAVADR       ;search the $00
        STA     PTR
        LDA     SAVADR+1
        STA     PTR+1
        SEC                  ;largest length
        LDA     TXTE
        SBC     TXTB
        STA     CNT
        LDA     TXTE+1
        SBC     TXTB+1
        STA     CNT+1
CLOA1   LDY     #$00
        LDA     (PTR),Y
        BEQ     CLOA3
        JSR     INCPTR
        LDA     CNT
        BNE     CLOA2
        DEC     CNT+1
CLOA2   DEC     CNT
        LDA     CNT
        ORA     CNT+1
        BNE     CLOA1
        LDA     #MNOTXT&$FF  ;no $00, or too large
        LDX     #MNOTXT/256
        JMP     ERRMSG
CLOA3   LDA     PTR
        STA     SAVEND
        LDA     PTR+1
        STA     SAVEND+1
        JSR     CHKADR
        BCC     CLOA7
        JMP     CSAV8
CLOA7   JSR     CLEAR
CLOA4   LDY     #$00
        LDA     (DST),Y
        BEQ     CLOA6
        CMP     #$0A         ;no line feeds
        BEQ     CLOA5
        JSR     PUTTXT
CLOA5   INC     DST
        BNE     CLOA4
        INC     DST+1
        BNE     CLOA4
CLOA6   JSR     TOTOP
        LDA     #MLOADD&$FF
        LDX     #MLOADD/256
        JMP     MSGOUT
;
;  ASKADR  print question A, X and read a hex address in SAVADR.
;          Return only: the same as before. C=1: stop
ASKADR  JSR     ASK
        BCS     ASKA9
        LDX     #$00
        LDA     INLEN
        BEQ     ASKA8        ;the same address
        STX     DST
        STX     DST+1
ASKA1   LDA     INBUF,X
        CMP     #'$'         ;$ is allowed
        BEQ     ASKA4
        CMP     #'a'
        BCC     ASKA2
        AND     #$DF
ASKA2   SEC
        SBC     #'0'
        CMP     #10
        BCC     ASKA3
        SBC     #7
        CMP     #10
        BCC     ASKA7
        CMP     #16
        BCS     ASKA7
ASKA3   LDY     #$04
ASKA5   ASL     DST
        ROL     DST+1
        DEY
        BNE     ASKA5
        ORA     DST
        STA     DST
ASKA4   INX
        CPX     INLEN
        BNE     ASKA1
        LDA     DST
        STA     SAVADR
        LDA     DST+1
        STA     SAVADR+1
ASKA8   LDA     SAVADR+1     ;none given yet
        BEQ     ASKA7
        CLC
        RTS
ASKA7   LDA     #MBADAD&$FF
        LDX     #MBADAD/256
        JSR     ERRMSG
        SEC
ASKA9   RTS
;
; --------------------------------------------------------------
;  Strings
; --------------------------------------------------------------
SINIT   .BYTE   $1B,'[','m',$1B,'[','2','J',$00
SEXIT   .BYTE   $1B,'[','r',$1B,'[','2','4',$3B,'1','H',$0D,$0A,$00
SREG    .BYTE   $3B,'2','3','r',$00
SINSL   .BYTE   $1B,'[','1','L',$00
SBSP    .BYTE   $08,' ',$08,$00
MTEXT   .TEXT   "Text "
        .BYTE   $01,'-',$02,$0D,$0A,$00
MHELP   .TEXT   "^W Save ^O Load ^F Find ^R Repl ^B Mark ^C Copy "
        .TEXT   "^K Cut ^V Paste ^Q Quit "
MHELPM  .TEXT   "INS"
        .BYTE   $00
MINSOV  .TEXT   "INSOVR"
MNONE   .TEXT   "No text found, this is a new text"
        .BYTE   $00
MFULL   .TEXT   "Memory full"
        .BYTE   $00
MMARK   .TEXT   "Mark set, select with the cursor keys"
        .BYTE   $00
MCOPY   .TEXT   "Copied"
        .BYTE   $00
MNOSEL  .TEXT   "Nothing selected, use ^B"
        .BYTE   $00
MLARGE  .TEXT   "Selection too large"
        .BYTE   $00
MNEW    .TEXT   "Delete the text? Y/N"
        .BYTE   $00
MNOFND  .TEXT   "Not found"
        .BYTE   $00
MFIND   .TEXT   "Find (Return = same as before):"
        .BYTE   $00
MLINE   .TEXT   "Go to line (Return = draw the screen):"
        .BYTE   $00
MREPL   .TEXT   "Replace by:"
        .BYTE   $00
MASK    .TEXT   "Replace? Y = yes  N = no  A = all  Q = stop"
        .BYTE   $00
MDONE   .TEXT   "Ready"
        .BYTE   $00
MLOAD   .TEXT   "Load from address (Return = "
        .BYTE   $03
        .TEXT   "):"
        .BYTE   $00
MSAVED  .TEXT   "Saved "
        .BYTE   $01,'-',$04,$00
MLOADD  .TEXT   "Loaded "
        .BYTE   $03,'-',$04,$00
MBADAD  .TEXT   "This address is not possible"
        .BYTE   $00
MNOTXT  .TEXT   "No text there, or too large"
        .BYTE   $00
;
; --------------------------------------------------------------
;  Variables
; --------------------------------------------------------------
SAVADR  .WORD   $0000        ;last address of load
;
VARS                         ;cleared at the start
ROW     .BLOCK  2            ;screen row of the cursor, signed
MROW    .BLOCK  2            ;row of the mark    (in this order,
OLDROW  .BLOCK  2            ;row before the key  see SETROW)
COL     .BLOCK  1            ;column of the cursor in the line
LEFTC   .BLOCK  1            ;first column on the screen
GOAL    .BLOCK  1            ;column for up and down
KEEPG   .BLOCK  1            ;<>0: keep GOAL
FULL    .BLOCK  1            ;see UPDATE
BELOW   .BLOCK  1
LINEF   .BLOCK  1
NOGO    .BLOCK  1
SELDON  .BLOCK  1
MARKON  .BLOCK  1            ;<>0: there is a selection
SHSEL   .BLOCK  1            ;<>0: made with Shift
MARK    .BLOCK  2            ;the other end of it, as LPTR
MSGF    .BLOCK  1            ;1 message on the last row, 2 remove it
QUITF   .BLOCK  1
REVON   .BLOCK  1            ;<>0: screen is in reverse video
KEY     .BLOCK  1            ;the key
LASTK   .BLOCK  1            ;the key before it
OVERF   .BLOCK  1            ;1: overwrite
SHIFT   .BLOCK  1            ;<>0: with Shift
PAR1    .BLOCK  1            ;numbers in a cursor key
PAR2    .BLOCK  1
DRAWN   .BLOCK  1
DROW    .BLOCK  1
DLAST   .BLOCK  1
PGROW   .BLOCK  1
PGCNT   .BLOCK  1
PGDIR   .BLOCK  1
TMP1    .BLOCK  1
RALL    .BLOCK  1            ;<>0: replace all
FNDLEN  .BLOCK  1            ;length of FNDBUF
INLEN   .BLOCK  1            ;length of INBUF
CLPLEN  .BLOCK  2            ;length of the cut text
SAVPOS  .BLOCK  2            ;a position, as LPTR
LIMIT   .BLOCK  2            ;MOVFWD, MOVBCK
SAVEND  .BLOCK  2
VAREND
IOSAV   .BLOCK  1
ZPSAV   .BLOCK  ZPLEN
FNDBUF  .BLOCK  INMAX
INBUF   .BLOCK  INMAX
EDLAST                       ;end of the editor + 1
        .END
