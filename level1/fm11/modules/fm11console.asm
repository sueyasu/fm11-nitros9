********************************************************************
* fm11console - Fujitsu FM-11 local-screen SCF Driver
*
* v30 local console with provisional ANSI/VT100 SGR translation.
*
* Output is sent to the FM-11 Display Sub System through the shared
* command area at $FC80.  ANSI CSI sequences are translated to the
* native FM-11 cursor/clear controls before reaching CHARACTER OUT.
*
* Supported output sequences:
*   ESC [ n A/B/C/D       cursor relative motion
*   ESC [ row ; col H/f   cursor position
*   ESC [ n G             absolute column
*   ESC [ n d             absolute row
*   ESC [ n J             erase display (0/1/2; 2 is native clear)
*   ESC [ n K             erase line (0/1/2)
*   ESC [ n X             erase n characters
*   ESC [ ... m           SGR -> FM-11 native video attribute (provisional)
*   ESC [ s / ESC [ u     save/restore cursor
*   ESC 7 / ESC 8         save/restore cursor (VT100)
*   ESC c                 terminal reset (clear + home)
*   ESC [ ? 25 h/l        cursor show/hide accepted as no-op
*
* Screen size is reported as 80x25.  Cursor positioning is implemented
* with the already-proven FM-11 HOME/UP/DOWN/LEFT/RIGHT controls, so no
* new Display Sub System command assumptions are introduced.
*
* Keyboard input normally uses flag 12 ATTENTION events; INKEY 2 is fallback. ASCII/control keys are returned
* directly. Confirmed FM-11 DEL and four cursor keys are normalized to
* conventional terminal input ($7F and ANSI ESC[A/B/C/D respectively).
* Other extended/special keys remain ignored for now.
********************************************************************

                    nam       fm11console
                    ttl       Fujitsu FM-11 ANSI Local Console SCF Driver

                    ifp1
                    use       defsfile
                    endc

FM11_SUB_SHARED     equ       $FC80
SUB_CHAR_OUT        equ       $12
SUB_STRING_OUT      equ       $03
SUB_INKEY2          equ       $2D
SUB_WAIT_TICKS      equ       1200      0.5 s at PTM T3 2400 Hz
ANSI_ESC            equ       $1B
ANSI_NORMAL         equ       0
ANSI_ESCSTATE       equ       1
ANSI_CSI            equ       2
SCR_COLS            equ       80
SCR_ROWS            equ       25

                    org       V.SCF
V.KbdValid          rmb       1
V.KbdChar           rmb       1
V.KbdSeqCount       rmb       1
V.KbdSeq1           rmb       1
V.KbdSeq2           rmb       1
V.AnsiState         rmb       1
V.AnsiParam         rmb       1
V.AnsiPrivate       rmb       1
V.AnsiP1            rmb       1
V.AnsiP2            rmb       1
V.CurRow            rmb       1
V.CurCol            rmb       1
V.SaveRow           rmb       1
V.SaveCol           rmb       1
V.TmpRow            rmb       1
V.TmpCol            rmb       1
V.WorkRow           rmb       1
V.WorkCol           rmb       1
V.LineRow           rmb       1
V.LineCol           rmb       1
V.NativeAttr        rmb       1
V.KbdIRQ            rmb       1
V.KbdWait           rmb       1
V.KbdHead           rmb       1
V.KbdTail           rmb       1
V.KbdFIFO           rmb       64
MemSize             equ       .

rev                 set       0
edition             set       15

                    mod       ModSize,ModName,Drivr+Objct,ReEnt+rev,ModEntry,MemSize

                    fcb       UPDAT.

ModName             fcs       /fm11console/
                    fcb       edition

********************************************************************
* Driver jump table
********************************************************************
ModEntry            lbra      Init
                    lbra      Read
                    lbra      Write
                    lbra      GStt
                    lbra      SStt
                    lbra      Term
* FM-11 private SCF block-write extension, after the six standard entries.
                    lbra      WriteBlock
                    fcc       /FM11B1/

********************************************************************
* Init
********************************************************************
Init                clr       V.KbdValid,u
                    clr       V.KbdChar,u
                    clr       V.KbdSeqCount,u
                    clr       V.KbdSeq1,u
                    clr       V.KbdSeq2,u
                    clr       V.AnsiState,u
                    clr       V.AnsiParam,u
                    clr       V.AnsiPrivate,u
                    clr       V.AnsiP1,u
                    clr       V.AnsiP2,u
                    clr       V.TmpRow,u
                    clr       V.TmpCol,u
                    clr       V.WorkRow,u
                    clr       V.WorkCol,u
                    clr       V.LineRow,u
                    clr       V.LineCol,u
                    lda       #$07
                    sta       V.NativeAttr,u
                    lda       #1
                    sta       V.CurRow,u
                    sta       V.CurCol,u
                    sta       V.SaveRow,u
                    sta       V.SaveCol,u
                    lda       #C$Clsall
                    lbsr      ScreenPutC
                    lda       #C$HOME
                    lbsr      ScreenPutC
                    clr       V.KbdIRQ,u
                    clr       V.KbdWait,u
                    clr       V.KbdHead,u
                    clr       V.KbdTail,u
                    lbsr      KeyIRQInit
                    clrb
                    andcc     #^Carry
                    rts

********************************************************************
* Term
********************************************************************
Term                tst       V.KbdIRQ,u
                    beq       TermOK
                    lda       #$0E
                    lbsr      KeyMode
                    bcs       TermFailed
                    lbsr      KeyIRQRemove
TermOK              clrb
                    andcc     #^Carry
                    rts
TermFailed          ldb       #E$NotRdy
                    orcc      #Carry
                    rts

********************************************************************
* Read
********************************************************************
Read                pshs      cc
ReadPoll            orcc      #IntMasks
                    lbsr      KeyboardPoll
                    tstb
                    bne       ReadReady
                    tst       V.KbdIRQ,u
                    beq       ReadLegacyWait
* Publish waiter before enabling interrupts. S$Wake sent before
* F$Sleep is consumed by the kernel instead of losing the wakeup.
                    ldx       >D.Proc
                    lda       P$ID,x
                    sta       V.KbdWait,u
                    ldx       #0
                    bra       ReadSleep
ReadLegacyWait      ldx       #2
ReadSleep           andcc     #^IntMasks
                    os9       F$Sleep
                    orcc      #IntMasks
                    clr       V.KbdWait,u
                    ldx       >D.Proc
                    lda       P$State,x
                    bita      #Condem
                    bne       ReadAbort
                    ldb       P$Signal,x
                    cmpb      #S$Wake
                    bls       ReadPoll
                    cmpb      #S$Intrpt
                    bhi       ReadPoll
                    bra       ReadError
ReadAbort           ldb       #E$PrcAbt
ReadError           puls      cc
                    orcc      #Carry
                    rts
ReadReady           lda       V.KbdChar,u
                    clr       V.KbdValid,u
                    puls      cc
                    clrb
                    andcc     #^Carry
                    rts

********************************************************************
* Write
*
* A = byte from SCF. ANSI/VT100 escapes are consumed here and translated
* to the FM-11 native character-screen controls. Ordinary bytes retain
* the v20 behavior.
********************************************************************
Write               lbsr      AnsiPutC
                    clrb
                    andcc     #^Carry
                    rts

* SCF private fast path: X=system buffer, B=available bytes (1..64),
* U=device statics. Return B=consumed bytes; zero means use byte path.
* No caller buffer or ANSI state is changed by declining a run.
WriteBlock          tst       V.AnsiState,u
                    bne       WBDecline
                    pshs      b
                    clrb
WBScan              cmpb      ,s
                    beq       WBScanned
                    lda       b,x
                    cmpa      #$20
                    blo       WBScanned
                    cmpa      #$7E
                    bhi       WBScanned
                    incb
                    bra       WBScan
WBScanned           leas      1,s
                    cmpb      #2
                    blo       WBDecline
                    lbsr      ScreenPutString
                    bcs       WBError
* Match the existing byte-at-a-time printable cursor tracking.
* A run is at most 64 bytes, so it can wrap at most once on 80 columns.
                    pshs      b
                    addb      V.CurCol,u
                    cmpb      #SCR_COLS
                    bls       WBCol
                    subb      #SCR_COLS
                    lda       V.CurRow,u
                    cmpa      #SCR_ROWS
                    bhs       WBCol
                    inc       V.CurRow,u
WBCol               stb       V.CurCol,u
                    puls      b
                    andcc     #^Carry
                    rts
WBDecline           clrb
                    rts
WBError             ldb       #E$Write
                    orcc      #Carry
                    rts


********************************************************************
* GetStat
********************************************************************
GStt                pshs      dp
                    pshs      a
                    tfr       u,d
                    tfr       a,dp
                    puls      a

                    cmpa      #SS.EOF
                    beq       GSOk
                    cmpa      #SS.Ready
                    beq       GSReady
                    cmpa      #SS.ScSiz
                    beq       GSScSiz

                    ldb       #E$UnkSvc
                    orcc      #Carry
                    puls      dp,pc

GSReady             lbsr      KeyboardPoll
                    bcs       GSNotReady
                    tstb
                    beq       GSNotReady
                    ldx       PD.RGS,y
                    ldb       #1
                    stb       R$B,x
                    bra       GSOk

GSNotReady          ldb       #E$NotRdy
                    orcc      #Carry
                    puls      dp,pc

GSScSiz             ldx       PD.RGS,y
                    ldd       #80
                    std       R$X,x
                    ldd       #25
                    std       R$Y,x

GSOk                clrb
                    andcc     #^Carry
                    puls      dp,pc

********************************************************************
* SetStat
********************************************************************
SStt                cmpa      #SS.Open
                    beq       SSOk
                    cmpa      #SS.Close
                    beq       SSOk
                    cmpa      #SS.ComSt
                    beq       SSOk
                    cmpa      #SS.HngUp
                    beq       SSOk
                    cmpa      #SS.Break
                    beq       SSOk

                    ldb       #E$UnkSvc
                    orcc      #Carry
                    rts

SSOk                clrb
                    andcc     #^Carry
                    rts

********************************************************************
* ANSI/VT100 output parser
********************************************************************
AnsiPutC            ldb       V.AnsiState,u
                    beq       APNormal
                    cmpb      #ANSI_ESCSTATE
                    beq       APEsc
                    lbra      APCsi

APNormal            cmpa      #ANSI_ESC
                    bne       APOrdinary
                    lda       #ANSI_ESCSTATE
                    sta       V.AnsiState,u
                    andcc     #^Carry
                    rts

APOrdinary          lbsr      RawPutCTracked
                    rts

* One byte after ESC.
APEscapeReset       clr       V.AnsiState,u
                    andcc     #^Carry
                    rts

APEsc               cmpa      #'[
                    beq       APStartCsi
                    cmpa      #'7
                    beq       APSave
                    cmpa      #'8
                    beq       APRestore
                    cmpa      #'c
                    beq       APResetTerm
                    cmpa      #'D
                    beq       APIndex
                    cmpa      #'M
                    beq       APReverseIndex
                    cmpa      #'E
                    beq       APNextLine
* FM-11 native erase controls are also accepted directly.  ANSI K/J/X use
* the same validated controls internally where their semantics match.
                    cmpa      #'T
                    beq       APNativeEsc
                    cmpa      #'Y
                    beq       APNativeEsc
                    cmpa      #'*
                    beq       APNativeEsc
* Unknown ESC sequence: consume it rather than emitting garbage.
                    bra       APEscapeReset

APNativeEsc         pshs      a
                    lda       #ANSI_ESC
                    lbsr      ScreenPutC
                    puls      a
                    lbsr      ScreenPutC
                    clr       V.AnsiState,u
                    andcc     #^Carry
                    rts

APStartCsi          lda       #ANSI_CSI
                    sta       V.AnsiState,u
                    clr       V.AnsiParam,u
                    clr       V.AnsiPrivate,u
                    clr       V.AnsiP1,u
                    clr       V.AnsiP2,u
                    andcc     #^Carry
                    rts

APSave              lda       V.CurRow,u
                    sta       V.SaveRow,u
                    lda       V.CurCol,u
                    sta       V.SaveCol,u
                    bra       APEscapeReset

APRestore           lda       V.SaveRow,u
                    ldb       V.SaveCol,u
                    lbsr      AnsiGoto
                    clr       V.AnsiState,u
                    rts

APResetTerm         lbsr      AnsiClearHome
                    clr       V.AnsiState,u
                    rts

APIndex             lda       #C$DWN
                    lbsr      RawPutCTracked
                    clr       V.AnsiState,u
                    rts

APReverseIndex      lda       #C$UP
                    lbsr      RawPutCTracked
                    clr       V.AnsiState,u
                    rts

APNextLine          lda       #C$DWN
                    lbsr      RawPutCTracked
                    lda       #C$CR
                    lbsr      RawPutCTracked
                    clr       V.AnsiState,u
                    rts

* CSI parser.  Two numeric parameters are sufficient for the supported set.
APCsi               cmpa      #'0
                    blo       APCsiNotDigit
                    cmpa      #'9
                    bhi       APCsiNotDigit
                    suba      #'0
                    pshs      a
                    tst       V.AnsiParam,u
                    bne       APCsiDigit2
                    lda       #10
                    ldb       V.AnsiP1,u
                    mul
                    addb      ,s+
                    stb       V.AnsiP1,u
                    andcc     #^Carry
                    rts
APCsiDigit2         lda       #10
                    ldb       V.AnsiP2,u
                    mul
                    addb      ,s+
                    stb       V.AnsiP2,u
                    andcc     #^Carry
                    rts

APCsiNotDigit       cmpa      #';
                    bne       APCsiPrivate
                    lda       #1
                    sta       V.AnsiParam,u
                    andcc     #^Carry
                    rts

APCsiPrivate        cmpa      #'?
                    bne       APCsiFinal
                    lda       #1
                    sta       V.AnsiPrivate,u
                    andcc     #^Carry
                    rts

APCsiFinal          pshs      a
                    clr       V.AnsiState,u
                    puls      a
                    cmpa      #'A
                    lbeq      APCursorUp
                    cmpa      #'B
                    lbeq      APCursorDown
                    cmpa      #'C
                    lbeq      APCursorRight
                    cmpa      #'D
                    lbeq      APCursorLeft
                    cmpa      #'E
                    lbeq      APCursorNextLine
                    cmpa      #'F
                    lbeq      APCursorPrevLine
                    cmpa      #'H
                    lbeq      APCursorPos
                    cmpa      #'f
                    lbeq      APCursorPos
                    cmpa      #'G
                    lbeq      APAbsCol
                    cmpa      #'d
                    lbeq      APAbsRow
                    cmpa      #'J
                    lbeq      APEraseDisplay
                    cmpa      #'K
                    lbeq      APEraseLine
                    cmpa      #'X
                    lbeq      APEraseChars
                    cmpa      #'m
                    lbeq      APSgr
                    cmpa      #'s
                    lbeq      APCsiSave
                    cmpa      #'u
                    lbeq      APCsiRestore
                    cmpa      #'h
                    lbeq      APCsiMode
                    cmpa      #'l
                    lbeq      APCsiMode
* Unsupported final byte is deliberately ignored.
                    andcc     #^Carry
                    rts

* Return B=P1 with ANSI default 1.
APGetCount          ldb       V.AnsiP1,u
                    bne       APCountOk
                    ldb       #1
APCountOk           rts

APCursorUp          lbsr      APGetCount
APCUlp              cmpb      #0
                    beq       APCUDone
                    lda       #C$UP
                    lbsr      RawPutCTracked
                    decb
                    bra       APCUlp
APCUDone            andcc     #^Carry
                    rts

APCursorDown        lbsr      APGetCount
APCDlp              cmpb      #0
                    beq       APCUDone
                    lda       #C$DWN
                    lbsr      RawPutCTracked
                    decb
                    bra       APCDlp

APCursorRight       lbsr      APGetCount
APCRlp              cmpb      #0
                    beq       APCUDone
                    lda       #C$RGT
                    lbsr      RawPutCTracked
                    decb
                    bra       APCRlp

APCursorLeft        lbsr      APGetCount
APCLlp              cmpb      #0
                    beq       APCUDone
                    lda       #C$LFT
                    lbsr      RawPutCTracked
                    decb
                    bra       APCLlp


APCursorNextLine    lbsr      APGetCount
APCNLoop            cmpb      #0
                    beq       APCNCR
                    lda       #C$DWN
                    lbsr      RawPutCTracked
                    decb
                    bra       APCNLoop
APCNCR              lda       #C$CR
                    lbsr      RawPutCTracked
                    rts

APCursorPrevLine    lbsr      APGetCount
APCPLoop            cmpb      #0
                    beq       APCPCR
                    lda       #C$UP
                    lbsr      RawPutCTracked
                    decb
                    bra       APCPLoop
APCPCR              lda       #C$CR
                    lbsr      RawPutCTracked
                    rts

APCursorPos         lda       V.AnsiP1,u
                    bne       APCPRowOk
                    lda       #1
APCPRowOk           ldb       V.AnsiP2,u
                    bne       APCPColOk
                    ldb       #1
APCPColOk           lbsr      AnsiGoto
                    rts

APAbsCol            lda       V.CurRow,u
                    ldb       V.AnsiP1,u
                    bne       APACOk
                    ldb       #1
APACOk              lbsr      AnsiGoto
                    rts

APAbsRow            lda       V.AnsiP1,u
                    bne       APAROk
                    lda       #1
APAROk              ldb       V.CurCol,u
                    lbsr      AnsiGoto
                    rts

APEraseDisplay      ldb       V.AnsiP1,u
                    cmpb      #2
                    beq       APEDAll
                    cmpb      #1
                    beq       APEDStart
* CSI 0 J: native erase from cursor through end of screen.
                    lbsr      AnsiEraseToEnd
                    rts
APEDStart           lbsr      AnsiEraseFromStart
                    rts
* CSI 2 J: native full-screen erase homes the hardware cursor, so restore the
* ANSI cursor position afterwards.  ANSI ED 2 does not move the cursor.
APEDAll             lda       V.CurRow,u
                    sta       V.WorkRow,u
                    lda       V.CurCol,u
                    sta       V.WorkCol,u
                    lbsr      NativeEraseAll
                    lda       V.WorkRow,u
                    ldb       V.WorkCol,u
                    lbsr      AnsiGoto
                    rts

APEraseLine         ldb       V.AnsiP1,u
                    lbsr      AnsiEraseLine
                    rts

APEraseChars        lbsr      APGetCount
                    lbsr      AnsiEraseChars
                    rts

* ANSI SGR -> FM-11 native video attribute.
*
* Emulator-confirmed character attribute byte:
*   bits 0..2 = color, bit 3 = reverse, bit 4 = blink, bit 5 = bold/intensity.
*
* The FM-11/CP-M console documentation identifies ESC G as Video Attribute.
* v30 provisionally passes the complete native attribute byte as the byte
* following ESC G.  contest is provided specifically to validate this path.
*
* Supported SGR parameters in v30:
*   0 reset, 1 bold/intensity, 5 blink, 7 reverse
*   22/25/27 corresponding off controls
*   30..37 foreground colors, 39 default white
*   90..97 bright foreground colors
* Background SGR is intentionally ignored: the emulator character-cell
* renderer has no independent background-color field.
APSgr               lda       V.AnsiP1,u
                    lbsr      ApplySgrParam
                    tst       V.AnsiParam,u
                    beq       APSgrApply
                    lda       V.AnsiP2,u
                    lbsr      ApplySgrParam
APSgrApply           lbsr      ApplyNativeAttr
                    andcc     #^Carry
                    rts

ApplySgrParam       cmpa      #0
                    beq       ASPReset
                    cmpa      #1
                    beq       ASPBold
                    cmpa      #5
                    beq       ASPBlink
                    cmpa      #7
                    beq       ASPReverse
                    cmpa      #22
                    beq       ASPBoldOff
                    cmpa      #25
                    beq       ASPBlinkOff
                    cmpa      #27
                    beq       ASPReverseOff
                    cmpa      #39
                    beq       ASPDefaultColor
                    cmpa      #30
                    blo       ASPBrightCheck
                    cmpa      #37
                    bhi       ASPBrightCheck
                    suba      #30
                    lbsr      ASPSetColor
                    rts
ASPBrightCheck      cmpa      #90
                    blo       ASPDone
                    cmpa      #97
                    bhi       ASPDone
                    suba      #90
                    lbsr      ASPSetColor
                    ldb       V.NativeAttr,u
                    orb       #$20
                    stb       V.NativeAttr,u
ASPDone             rts

ASPReset            lda       #$07
                    sta       V.NativeAttr,u
                    rts
ASPBold             ldb       V.NativeAttr,u
                    orb       #$20
                    stb       V.NativeAttr,u
                    rts
ASPBlink            ldb       V.NativeAttr,u
                    orb       #$10
                    stb       V.NativeAttr,u
                    rts
ASPReverse          ldb       V.NativeAttr,u
                    orb       #$08
                    stb       V.NativeAttr,u
                    rts
ASPBoldOff          ldb       V.NativeAttr,u
                    andb      #$DF
                    stb       V.NativeAttr,u
                    rts
ASPBlinkOff         ldb       V.NativeAttr,u
                    andb      #$EF
                    stb       V.NativeAttr,u
                    rts
ASPReverseOff       ldb       V.NativeAttr,u
                    andb      #$F7
                    stb       V.NativeAttr,u
                    rts
ASPDefaultColor     lda       #7
                    lbsr      ASPSetColor
                    rts

* A = ANSI color index 0..7. Convert ANSI RGB ordering to FM-11 B/R/G bit order:
* black,red,green,yellow,blue,magenta,cyan,white -> 0,2,4,6,1,3,5,7.
ASPSetColor         leax      AnsiColorMap,pcr
                    lda       a,x
                    pshs      a
                    ldb       V.NativeAttr,u
                    andb      #$F8
                    orb       ,s+
                    stb       V.NativeAttr,u
                    rts

ApplyNativeAttr     pshs      b,x
                    leas      -3,s
                    ldd       #$1B47
                    std       ,s
                    lda       V.NativeAttr,u
                    sta       2,s
                    tfr       s,x
                    ldb       #3
                    lbsr      ScreenPutString
                    leas      3,s
                    puls      b,x,pc

AnsiColorMap        fcb       0,2,4,6,1,3,5,7

APCsiSave           lda       V.CurRow,u
                    sta       V.SaveRow,u
                    lda       V.CurCol,u
                    sta       V.SaveCol,u
                    andcc     #^Carry
                    rts

APCsiRestore        lda       V.SaveRow,u
                    ldb       V.SaveCol,u
                    lbsr      AnsiGoto
                    rts

* DEC private modes (notably ?25h/?25l cursor visibility) are accepted.
* Cursor shape/visibility is owned by the FM-11 display subsystem and is
* deliberately left unchanged until that interface is confirmed.
APCsiMode           andcc     #^Carry
                    rts

********************************************************************
* AnsiGoto
*   A=row (1..25), B=column (1..80)
*
* The FM-11 character console natively accepts the three-byte cursor-address
* order $12,X,Y where X=0..79 and Y=0..24.  Translate ANSI 1-based row/column
* directly to that native order.
********************************************************************
AnsiGoto            cmpa      #1
                    bhs       AGRowLowOk
                    lda       #1
AGRowLowOk          cmpa      #SCR_ROWS
                    bls       AGRowOk
                    lda       #SCR_ROWS
AGRowOk             cmpb      #1
                    bhs       AGColLowOk
                    ldb       #1
AGColLowOk          cmpb      #SCR_COLS
                    bls       AGColOk
                    ldb       #SCR_COLS
AGColOk             sta       V.TmpRow,u
                    stb       V.TmpCol,u

                    pshs      x,b
                    leas      -3,s
                    lda       #$12
                    sta       ,s
                    lda       V.TmpCol,u
                    deca
                    sta       1,s
                    lda       V.TmpRow,u
                    deca
                    sta       2,s
                    tfr       s,x
                    ldb       #3
                    lbsr      ScreenPutString
                    leas      3,s
                    puls      x,b

                    lda       V.TmpRow,u
                    sta       V.CurRow,u
                    lda       V.TmpCol,u
                    sta       V.CurCol,u
                    andcc     #^Carry
                    rts

AnsiClearHome       lda       #C$Clsall
                    lbsr      ScreenPutC
                    lda       #C$HOME
                    lbsr      ScreenPutC
                    lda       #1
                    sta       V.CurRow,u
                    sta       V.CurCol,u
                    andcc     #^Carry
                    rts

********************************************************************
* Erase helpers
********************************************************************
* Native FM-11 erase controls validated by ConTest:
*   ESC T  cursor through end of line, cursor unchanged
*   ESC Y  cursor through end of screen, cursor unchanged
*   ESC *  whole screen, native cursor homed
*
* B=mode: 0 cursor->EOL, 1 BOL->cursor, 2 whole line.
AnsiEraseLine
        cmpb    #1
        beq     RectPrefix
        cmpb    #2
        bne     AnsiEraseToLineEnd
        ldb     #SCR_COLS
        bra     RectLine
RectPrefix
        ldb     V.CurCol,u
RectLine
        lda     #1
        bra     RectCurrentRow
AnsiEraseToLineEnd
        lbra    NativeEraseEOL

* B=count, clip before adding to avoid 8-bit overflow.
AnsiEraseChars
        lda     #SCR_COLS+1
        suba    V.CurCol,u
        pshs    a
        cmpb    ,s
        blo     RectCountOK
        ldb     ,s
RectCountOK
        leas    1,s
        addb    V.CurCol,u
        decb
        lda     V.CurCol,u
RectCurrentRow
* A/B=first/last column, both 1-based. X holds first/last row.
        pshs    x,d
        lda     V.CurRow,u
        tfr     a,b
        tfr     d,x
        puls    d
        lbsr    ScreenPutRect
        puls    x,pc

AnsiEraseToEnd
        lbra    NativeEraseEOS

* Erase preceding complete rows as one rectangle, then current prefix.
AnsiEraseFromStart
        lda     V.CurRow,u
        cmpa    #1
        beq     RectPrefix
        pshs    x
        deca
        tfr     a,b
        lda     #1
        tfr     d,x
        lda     #1
        ldb     #SCR_COLS
        lbsr    ScreenPutRect
        puls    x
        bcs     RectReturn
        bra     RectPrefix
RectReturn
        rts

NativeEraseEOL      lda       #'T
                    lbra      ScreenPutEscape

NativeEraseEOS      lda       #'Y
                    lbra      ScreenPutEscape

NativeEraseAll      lda       #'*
                    lbra      ScreenPutEscape

********************************************************************
* RawPutCTracked
* A = native FM-11 output/control byte.
********************************************************************
RawPutCTracked      pshs      a
                    lbsr      ScreenPutC
                    puls      a
                    cmpa      #C$CR
                    beq       RPCR
                    cmpa      #C$LF
                    beq       RPLF
                    cmpa      #C$BSP
                    beq       RPLeft
                    cmpa      #C$LFT
                    beq       RPLeft
                    cmpa      #C$RGT
                    beq       RPRight
                    cmpa      #C$UP
                    beq       RPUp
                    cmpa      #C$DWN
                    beq       RPDown
                    cmpa      #C$HOME
                    beq       RPHome
                    cmpa      #C$Clsall
                    beq       RPHome
                    cmpa      #C$FORM
                    beq       RPHome
                    cmpa      #C$SPAC
                    blo       RPDone
* Printable character.
                    lda       V.CurCol,u
                    cmpa      #SCR_COLS
                    blo       RPIncCol
                    lda       #1
                    sta       V.CurCol,u
                    lda       V.CurRow,u
                    cmpa      #SCR_ROWS
                    bhs       RPDone
                    inca
                    sta       V.CurRow,u
                    bra       RPDone
RPIncCol            inca
                    sta       V.CurCol,u
                    bra       RPDone
RPCR                lda       #1
                    sta       V.CurCol,u
                    bra       RPDone
RPLF                lda       V.CurRow,u
                    cmpa      #SCR_ROWS
                    bhs       RPDone
                    inca
                    sta       V.CurRow,u
                    bra       RPDone
RPLeft              lda       V.CurCol,u
                    cmpa      #1
                    bls       RPDone
                    deca
                    sta       V.CurCol,u
                    bra       RPDone
RPRight             lda       V.CurCol,u
                    cmpa      #SCR_COLS
                    bhs       RPDone
                    inca
                    sta       V.CurCol,u
                    bra       RPDone
RPUp                 lda       V.CurRow,u
                    cmpa      #1
                    bls       RPDone
                    deca
                    sta       V.CurRow,u
                    bra       RPDone
RPDown              lda       V.CurRow,u
                    cmpa      #SCR_ROWS
                    bhs       RPDone
                    inca
                    sta       V.CurRow,u
                    bra       RPDone
RPHome              lda       #1
                    sta       V.CurRow,u
                    sta       V.CurCol,u
RPDone              andcc     #^Carry
                    rts

********************************************************************
* KeyboardPoll
********************************************************************
* Foreground only: dequeue under both interrupt masks. Legacy
* polling remains a fallback if firmware rejects flag 12 or F$IRQ fails.
KeyboardPoll        tst       V.KbdIRQ,u
                    lbeq      KeyboardLegacy
                    pshs      cc,x
                    orcc      #IntMasks
                    tst       V.KbdValid,u
                    bne       KIRQReady
KIRQNext            ldb       V.KbdHead,u
                    cmpb      V.KbdTail,u
                    beq       KIRQEmpty
                    leax      V.KbdFIFO,u
                    lda       b,x
                    incb
                    andb      #$3F
                    stb       V.KbdHead,u
* Native cooked console cursor codes. Raw/echo-off paths retain the
* established editor codes; echo-on paths ignore cursor movement.
                    cmpa      #$1E
                    beq       KIRQUp
                    cmpa      #$1F
                    beq       KIRQDown
                    cmpa      #$1D
                    beq       KIRQLeft
                    cmpa      #$1C
                    bne       KIRQSave
                    lda       #$83
                    bra       KIRQCursor
KIRQUp              lda       #$80
                    bra       KIRQCursor
KIRQDown            lda       #$81
                    bra       KIRQCursor
KIRQLeft            lda       #$82
KIRQCursor          tst       PD.EKO,y
                    bne       KIRQNext
KIRQSave            sta       V.KbdChar,u
                    lda       #1
                    sta       V.KbdValid,u
KIRQReady           puls      cc,x
                    ldb       #1
                    andcc     #^Carry
                    rts
KIRQEmpty           puls      cc,x
                    clrb
                    andcc     #^Carry
                    rts

KeyIRQPacket        fcb       0,1,$80

KeyIRQInit          pshs      cc,y
                    orcc      #IntMasks
                    clr       >FM11_EVENT_PENDING
                    ldd       #FM11_EVENT_PENDING
                    leax      KeyIRQPacket,pcr
                    leay      KeyIRQService,pcr
                    os9       F$IRQ
                    bcs       KeyIRQInitDone
                    orcc      #IntMasks
                    lda       #1
                    sta       >FM11_EVENT_ENABLED
                    sta       V.KbdIRQ,u
                    lda       #$0F
                    lbsr      KeyMode
                    bcc       KeyIRQInitDone
* Unsupported console flag: restore polling mode and remove handler.
                    lda       #$0E
                    lbsr      KeyMode
                    lbsr      KeyIRQRemove
KeyIRQInitDone      puls      cc,y,pc

KeyIRQRemove        pshs      cc,y
                    orcc      #IntMasks
                    clr       >FM11_EVENT_ENABLED
                    clr       >FM11_EVENT_PENDING
                    clr       V.KbdIRQ,u
                    clr       V.KbdWait,u
                    lda       >FM11_EVENT
                    bita      #1
                    beq       KeyIRQUnlink
                    sta       >FM11_EVENT
KeyIRQUnlink        ldd       #FM11_EVENT_PENDING
                    ldx       #0
                    os9       F$IRQ
                    puls      cc,y,pc

* Poll dispatch enters with U=device statics, DP=kernel. No mailbox
* commands or blocking operations here. FD04 was claimed by FIRQ.
KeyIRQService       clr       >FM11_EVENT_PENDING
                    lda       >FM11_EVENT_TYPE
                    bita      #8
                    beq       KeyIRQAck
                    lda       >FM11_EVENT_DATA
                    ldb       >FM11_EVENT_FLAGS
                    bitb      #1
                    bne       KeyIRQAck
                    ldb       V.KbdTail,u
                    pshs      b
                    incb
                    andb      #$3F
                    cmpb      V.KbdHead,u
                    beq       KeyIRQFull
                    stb       V.KbdTail,u
                    puls      b
                    leax      V.KbdFIFO,u
                    sta       b,x
                    lda       V.KbdWait,u
                    beq       KeyIRQAck
                    clr       V.KbdWait,u
                    ldb       #S$Wake
                    os9       F$Send
                    bra       KeyIRQAck
KeyIRQFull          leas      1,s
KeyIRQAck           sta       >FM11_EVENT
                    clrb
                    andcc     #^Carry
                    rts

* Set/clear just flag 12, preserving the other console flags.
KeyMode             pshs      a,b,x,y
                    ldb       #12
                    lbsr      KeyModeCall
                    bcs       KeyModeExit
                    tst       >FM11_SUB_SHARED
                    beq       KeyModeExit
                    orcc      #Carry
KeyModeExit         puls      a,b,x,y,pc
KeyModeCall         pshs      a,b,x,y
                    lbra      SPCStart

KeyboardLegacy      tst       V.KbdValid,u
                    beq       KPQueued
                    ldb       #1
                    andcc     #^Carry
                    rts

* No multi-byte input escape queue is used.  Extended cursor keys are
* normalized to one-byte raw key codes for echo-off applications.
KPQueued            bra       KPFetch

KPFetch             pshs      y
                    ldy       V.PORT,u
                    clrb
                    lbsr      SubWait
                    lbcs      KPFail

KPHalt              lda       #$80
                    sta       ,y
                    ldb       #$80
                    lbsr      SubWait
                    bcc       KPInstall
                    clr       ,y
                    lbra      KPFail

KPInstall           clr       >FM11_SUB_SHARED
                    clr       >FM11_SUB_SHARED+1
                    lda       #SUB_INKEY2
                    sta       >FM11_SUB_SHARED+2
                    clr       >FM11_SUB_SHARED+3
                    clr       >FM11_SUB_SHARED+4

                    clr       ,y
                    clrb
                    lbsr      SubWait
                    lbcs      KPFail

KPResult            lda       >FM11_SUB_SHARED+3
                    beq       KPAscii
* Confirmed FM-11 extended keys:
*   $0114 DEL   -> $7F
*   $0116 UP    -> $80
*   $0117 DOWN  -> $81
*   $0118 LEFT  -> $82
*   $0119 RIGHT -> $83
*
* Cursor keys are returned only on echo-off paths (screen editors/raw input).
* Cooked/echo-on SCF input such as the Shell prompt ignores them; classic SCF
* has no ANSI input-sequence parser, so returning ESC [ A/B/C/D would merely
* echo "[A" etc. as ordinary text.  DEL remains available in either mode.
                    cmpa      #$01
                    beq       KPExtended
* $02xx special keys, including FM-11 BREAK/Pause ($0201), are ignored.
* BREAK proved unsafe for old applications with asynchronous signal-stack
* handling; Ctrl-C remains the normal OS-9 interrupt key.
                    bra       KPExtIgnored

KPExtended          lda       >FM11_SUB_SHARED+4
                    cmpa      #$14
                    beq       KPDelete
                    cmpa      #$16
                    beq       KPUp
                    cmpa      #$17
                    beq       KPDown
                    cmpa      #$18
                    beq       KPLeft
                    cmpa      #$19
                    beq       KPRight
                    bra       KPExtIgnored

KPDelete            lda       #$7F
                    bra       KPOneByte

* Y currently addresses the FM-11 port.  The caller's original path
* descriptor was saved by "pshs y" at KPFetch and is still at ,s.
* Only raw/echo-off paths receive editor cursor-key codes.
KPUp                lda       #$80
                    bra       KPCursor
KPDown              lda       #$81
                    bra       KPCursor
KPLeft              lda       #$82
                    bra       KPCursor
KPRight             lda       #$83
KPCursor            ldx       ,s
                    tst       PD.EKO,x
                    bne       KPExtIgnored
KPOneByte           sta       V.KbdChar,u
                    lda       #1
                    sta       V.KbdValid,u
                    ldb       #1
                    andcc     #^Carry
                    puls      y,pc

KPExtIgnored        ldb       #0
                    andcc     #^Carry
                    puls      y,pc

KPAscii             lda       >FM11_SUB_SHARED+4
                    sta       V.KbdChar,u
                    lda       #1
                    sta       V.KbdValid,u
                    ldb       #1
                    andcc     #^Carry
                    puls      y,pc

KPFail              ldb       #0
                    orcc      #Carry
                    puls      y,pc

********************************************************************
* ScreenPutC
********************************************************************
* A=second byte of an ESC pair. Preserve B/X/Y.
ScreenPutEscape     pshs      b,x
                    pshs      a
                    lda       #ANSI_ESC
                    pshs      a
                    tfr       s,x
                    ldb       #2
                    lbsr      ScreenPutString
                    leas      2,s
                    puls      b,x,pc

* B=count (1..124), X=source, or zero for repeated spaces.
* A/B=first/last column, X=first/last row (all 1-based).
* 20h CHARACTER LINE filled rectangle, attribute + Kanji erase.
ScreenPutRect
        pshs    d,x,y
        leas    -11,s
        lda     V.NativeAttr,u
        sta     ,s
        lda     #$20
        sta     1,s
        clr     2,s
        lda     11,s
        deca
        sta     3,s
        clr     4,s
        lda     13,s
        deca
        sta     5,s
        clr     6,s
        lda     12,s
        deca
        sta     7,s
        clr     8,s
        lda     14,s
        deca
        sta     9,s
        lda     #$0E
        sta     10,s
        tfr     s,x
        lbsr    ScreenPutRectCommand
        leas    11,s
        puls    d,x,y,pc
ScreenPutRectCommand
        pshs    a,b,x,y
        lda     #$20
        ldb     #11
        lbra    SPCStart

ScreenPutString     pshs      a,b,x,y
                    lda       #SUB_STRING_OUT
                    bra       SPCStart
ScreenPutC          pshs      a,b,x,y
                    tfr       a,b
                    lda       #SUB_CHAR_OUT
SPCStart            pshs      a,b,x
                    ldy       V.PORT,u

                    clrb
                    lbsr      SubWait
                    lbcs      SPCFail

SPCHalt             lda       #$80
                    sta       ,y
                    ldb       #$80
                    lbsr      SubWait
                    bcc       SPCInstall
                    clr       ,y
                    lbra      SPCFail

SPCInstall          clr       >FM11_SUB_SHARED
                    clr       >FM11_SUB_SHARED+1
                    ldd       ,s
                    sta       >FM11_SUB_SHARED+2
                    stb       >FM11_SUB_SHARED+3
                    cmpa      #$20
                    beq       SPCRectPayload
                    cmpa      #SUB_STRING_OUT
                    bne       SPCRelease
                    ldx       2,s
                    pshs      y
                    ldy       #FM11_SUB_SHARED+4
                    cmpx      #0
                    beq       SPCSpaces
SPCCopy             lda       ,x+
                    sta       ,y+
                    decb
                    bne       SPCCopy
                    bra       SPCFilled
SPCSpaces           lda       #C$SPAC
SPCFill             sta       ,y+
                    decb
                    bne       SPCFill
SPCFilled           puls      y
                    bra       SPCRelease
SPCRectPayload      ldx       2,s
                    pshs      y
                    ldy       #FM11_SUB_SHARED+3
                    bra       SPCCopy
SPCRelease          clr       ,y
                    clrb
                    lbsr      SubWait
                    lbcs      SPCFail

SPCDone             leas      4,s
                    andcc     #^Carry
                    puls      a,b,x,y,pc

SPCFail             leas      4,s
                    orcc      #Carry
                    puls      a,b,x,y,pc

* Y=FD05, B=expected bit 7. Carry indicates timeout.
* T3 is a free-running 16-bit down-counter at 2400 Hz, configured
* by IPL/clock. Do NOT reload: disk requests may hold timestamps too.
* The PTM read latch is shared with T2 clock IRQ, so mask both interrupts
* for each paired MSB/LSB read. Modular subtraction handles counter wrap.
SubWait             pshs      b
                    lda       ,y
                    eora      ,s
                    bpl       SubWaitOK
                    pshs      cc
                    orcc      #IntMasks
                    ldx       >$FD3E
                    puls      cc
SubWaitPoll         lda       ,y
                    eora      ,s
                    bpl       SubWaitOK
                    pshs      cc
                    orcc      #IntMasks
                    ldd       >$FD3E
                    puls      cc
                    pshs      d
                    tfr       x,d
                    subd      ,s++
                    cmpd      #SUB_WAIT_TICKS
                    blo       SubWaitPoll
                    orcc      #Carry
                    puls      b,pc
SubWaitOK           andcc     #^Carry
                    puls      b,pc

                    emod
ModSize             equ       *
                    end
