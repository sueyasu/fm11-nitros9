********************************************************************
* FM-11 Level 2 system logical memory diagnostic.
* Read-only snapshot of the kernel's 256-byte system page map and
* eight-word system DAT image. No privileged writes or kernel hooks.
********************************************************************
                    nam       SMap
                    ttl       System logical memory map
                    ifp1
                    use       defsfile
                    endc
                    mod       EndMod,Name,Prgrm+Objct,ReEnt,Entry,DataSize
Name                fcs       /SMap/
                    fcb       1

MapPtr              rmb       2
DatPtr              rmb       2
FreePages           rmb       2
UsedPages           rmb       2
ReservedPages       rmb       2
RunPages            rmb       2
Largest             rmb       2
Row                 rmb       1
Col                 rmb       1
MapBuf              rmb       256
DatBuf              rmb       16
LineBuf             rmb       80
                    rmb       200
DataSize            equ       .

* F$CpyMem takes a pointer to a complete DAT image, not a task number.
* Both the globals and the page map live in system logical block 0,
* which is mapped to physical block 0 on FM-11.
ZeroDAT             fdb       0,0,0,0,0,0,0,0
Entry               leax      ZeroDAT,pcr
                    tfr       x,d
                    ldx       #D.SysMem
                    leay      MapPtr,u
                    pshs      u
                    tfr       y,u
                    ldy       #2
                    os9       F$CpyMem
                    puls      u
                    lbcs      Error
                    leax      ZeroDAT,pcr
                    tfr       x,d
                    ldx       #D.SysDAT
                    leay      DatPtr,u
                    pshs      u
                    tfr       y,u
                    ldy       #2
                    os9       F$CpyMem
                    puls      u
                    lbcs      Error
                    leax      ZeroDAT,pcr
                    tfr       x,d
                    ldx       MapPtr,u
                    leay      MapBuf,u
                    pshs      u
                    tfr       y,u
                    ldy       #256
                    os9       F$CpyMem
                    puls      u
                    lbcs      Error
                    leax      ZeroDAT,pcr
                    tfr       x,d
                    ldx       DatPtr,u
                    leay      DatBuf,u
                    pshs      u
                    tfr       y,u
                    ldy       #16
                    os9       F$CpyMem
                    puls      u
                    lbcs      Error

                    ldd       #0
                    std       FreePages,u
                    std       UsedPages,u
                    std       ReservedPages,u
                    std       RunPages,u
                    std       Largest,u
                    clr       Row,u
                    leax      Header,pcr
                    lbsr      WriteLine

* Each row represents 4 KiB, each character one 256-byte page.
* Count free runs continuously across row boundaries.
NextRow             leax      LineBuf,u
                    lda       Row,u
                    lbsr      HexDigit
                    lda       #'0
                    sta       ,x+
                    sta       ,x+
                    sta       ,x+
                    lda       #C$SPAC
                    sta       ,x+
                    lda       Row,u
                    lsla
                    lsla
                    lsla
                    lsla
                    tfr       a,b
                    clra
                    leay      MapBuf,u
                    leay      d,y
                    lda       #16
                    sta       Col,u
NextPage            lda       ,y+
                    beq       FreePage
                    bmi       Reserved
                    ldd       UsedPages,u
                    addd      #1
                    std       UsedPages,u
                    lda       #'U
                    bra       NonFree
Reserved            ldd       ReservedPages,u
                    addd      #1
                    std       ReservedPages,u
                    lda       #'.
NonFree             clr       RunPages,u
                    clr       RunPages+1,u
                    bra       PutPage
FreePage            ldd       FreePages,u
                    addd      #1
                    std       FreePages,u
                    ldd       RunPages,u
                    addd      #1
                    std       RunPages,u
                    cmpd      Largest,u
                    bls       FreeMark
                    std       Largest,u
FreeMark            lda       #'_
PutPage             sta       ,x+
                    lda       #C$SPAC
                    sta       ,x+
                    dec       Col,u
                    bne       NextPage
                    lbsr      FinishLine
                    inc       Row,u
                    lda       Row,u
                    cmpa      #16
                    lblo      NextRow

                    leax      FreeMsg,pcr
                    ldd       FreePages,u
                    lbsr      Summary
                    leax      UsedMsg,pcr
                    ldd       UsedPages,u
                    lbsr      Summary
                    leax      ReservedMsg,pcr
                    ldd       ReservedPages,u
                    lbsr      Summary
                    leax      LargestMsg,pcr
                    ldd       Largest,u
                    lbsr      Summary

* Print raw 16-bit DAT entries in logical slot order.
                    leax      DatMsg,pcr
                    lbsr      WriteLine
                    leax      LineBuf,u
                    leay      DatBuf,u
                    lda       #8
                    sta       Col,u
NextDAT             lda       ,y+
                    lbsr      HexByte
                    lda       ,y+
                    lbsr      HexByte
                    lda       #C$SPAC
                    sta       ,x+
                    dec       Col,u
                    bne       NextDAT
                    lbsr      FinishLine
                    clrb
Error               os9       F$Exit

* D = page count (0..256), X = zero-terminated label.
* Print decimal pages followed by exact hexadecimal byte count.
Summary             pshs      d
                    leay      LineBuf,u
CopyLabel           lda       ,x+
                    beq       LabelDone
                    sta       ,y+
                    bra       CopyLabel
LabelDone           tfr       y,x
                    ldd       ,s
                    ldy       #100
                    bsr       DecDigit
                    ldy       #10
                    bsr       DecDigit
                    tfr       b,a
                    adda      #'0
                    sta       ,x+
                    lda       #C$SPAC
                    sta       ,x+
                    lda       #'$
                    sta       ,x+
                    puls      d
                    bsr       HexDigit
                    tfr       b,a
                    bsr       HexByte
                    lda       #'0
                    sta       ,x+
                    sta       ,x+
                    bra       FinishLine

* D = remaining value, Y = divisor, X = output.
DecDigit            pshs      y
                    clr       ,-s
DecLoop             subd      1,s
                    bcs       DecDone
                    inc       ,s
                    bra       DecLoop
DecDone             addd      1,s
                    pshs      d
                    lda       2,s
                    adda      #'0
                    sta       ,x+
                    puls      d
                    leas      3,s
                    rts
HexByte             pshs      a
                    lsra
                    lsra
                    lsra
                    lsra
                    bsr       HexDigit
                    puls      a
HexDigit            anda      #$0F
                    cmpa      #10
                    blo       HexASCII
                    adda      #7
HexASCII            adda      #'0
                    sta       ,x+
                    rts
FinishLine          lda       #C$CR
                    sta       ,x
                    leax      LineBuf,u
WriteLine           lda       #1
                    ldy       #80
                    os9       I$WritLn
                    lbcs      Error
                    rts

Header              fcc       /Addr 0 1 2 3 4 5 6 7 8 9 A B C D E F/
                    fcb       C$CR
FreeMsg             fcc       /Free pages:     /
                    fcb       0
UsedMsg             fcc       /Used pages:     /
                    fcb       0
ReservedMsg         fcc       /Not RAM pages:  /
                    fcb       0
LargestMsg          fcc       /Largest run:    /
                    fcb       0
DatMsg              fcc       /System DAT (slots 0-7, raw hex):/
                    fcb       C$CR
                    emod
EndMod              equ       *
                    end
