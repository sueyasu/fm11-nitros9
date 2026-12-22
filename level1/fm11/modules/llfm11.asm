********************************************************************
* llfm11 - FM-11 low-level floppy driver for RBSuper
*
* PD.DRV 0,1,8,9 = MD0..3; 2,3,10,11 = ND0..3.
* Normalize to physical indices 0..3 (2D), 4..7 (2HD).
*
* 2D geometry:  40 cylinders x 2 sides x 16 x 256-byte sectors.
* 2HD geometry: 77 cylinders x 2 sides x 26 x 256-byte sectors for
*               RBF-visible tracks.  Track 0 is boot-only and hidden by
*               descriptor IT.SOFF=52; its side-0 128-byte special format
*               is therefore never accessed through RBSuper.
********************************************************************

                    nam       llfm11
                    ttl       FM-11 RBSuper low-level floppy driver

                    ifp1
                    use       defsfile
                    use       rbsuper.d
                    endc

D2SectorsPerSide    equ       16
D2SectorsPerCyl     equ       32
D2TotalSectors      equ       40*D2SectorsPerCyl

HD2SectorsPerSide   equ       26
HD2SectorsPerCyl    equ       52
HD2TotalSectors     equ       77*HD2SectorsPerCyl

* FORMAT builds its Write Track image from LSN0 through u297E.
* The fixed buffer length is 10471 ($28E7) bytes.  The FM-11 emulator
* additionally caps the 2D controller at 6400 bytes per revolution.
FormatTrackBytes    equ       $28E7

rev                 set       $01
edition             set       6
tylg                set       Sbrtn+Objct
atrv                set       ReEnt+rev

                    mod       eom,name,tylg,atrv,start,0

* Low-level private storage.  Keep all shared RBSuper variables intact.
                    org       V.LLMem
V.LocalSect         rmb       3
V.LocalCnt          rmb       1
V.LocalBuf          rmb       2
V.RunCount          rmb       1
V.CylPos            rmb       8                   physical cylinders; $FF unknown
V.IRQRegistered     rmb       1
V.IRQFallback       rmb       1
V.IRQActive         rmb       1       ; low byte of active FDC base, zero if idle
V.IRQWait           rmb       1       ; process ID (zero = no waiter)
V.IRQDone           rmb       1
V.IRQStatus         rmb       1

name                fcs       /llfm11/
                    fcb       edition

* RBSuper expects six entry points spaced exactly three bytes apart:
* init, read, write, getstat, setstat, term.
start               lbra      ll_init
                    lbra      ll_read
                    lbra      ll_write
                    lbra      ll_getstat
                    lbra      ll_setstat
                    lbra      ll_term

ll_init             ldd       #$FFFF
                    std       V.CylPos,u
                    std       V.CylPos+2,u
                    std       V.CylPos+4,u
                    std       V.CylPos+6,u
                    clr       V.IRQRegistered,u
                    clr       V.IRQFallback,u
                    clr       V.IRQActive,u
                    clr       V.IRQWait,u
                    clr       V.IRQDone,u
                    clrb
                    andcc     #^Carry
                    rts

ll_term             lbra      FdcIRQTerm

********************************************************************
* SetupCHS
*
* Convert V.LocalSect to controller CHS according to PD.DRV.
* Normalized units 0..3 use MiniFDC; 4..7 use standard FDC.
********************************************************************
SetupCHS            lbsr      FloppyUnitA
                    cmpa      #4
                    lblo      Setup2D
                    cmpa      #8
                    lblo       Setup2HD
                    lbra       BadUnit

Setup2D             tst       V.LocalSect,u
                    lbne       BadSector
                    ldx       V.LocalSect+1,u
                    cmpx      #D2TotalSectors
                    lbhs       BadSector

                    clra
S2_Cyl              cmpx      #D2SectorsPerCyl
                    blo       S2_GotCyl
                    leax      -D2SectorsPerCyl,x
                    inca
                    bra       S2_Cyl
S2_GotCyl           lbsr      SeekCylinder
                    lbcs      SeekError
                    cmpx      #D2SectorsPerSide
                    blo       S2_Side0
                    leax      -D2SectorsPerSide,x
                    ldb       #1
                    bra       S2_GotSide
S2_Side0            clrb
S2_GotSide          stb       >FM11_MFDC_SIDE
                    tfr       x,d
                    incb
                    stb       >FM11_MFDC_SECTOR
                    lbsr      FloppyUnitA
                    ora       #FM11_MFDC_MOTOR
                    sta       >FM11_MFDC_DRIVE
                    clrb
                    andcc     #^Carry
                    rts

Setup2HD            tst       V.LocalSect,u
                    lbne       BadSector
                    ldx       V.LocalSect+1,u
                    cmpx      #HD2TotalSectors
                    lbhs       BadSector

                    clra
SH_Cyl              cmpx      #HD2SectorsPerCyl
                    blo       SH_GotCyl
                    leax      -HD2SectorsPerCyl,x
                    inca
                    bra       SH_Cyl
SH_GotCyl           lbsr      SeekCylinder
                    lbcs      SeekError
                    cmpx      #HD2SectorsPerSide
                    blo       SH_Side0
                    leax      -HD2SectorsPerSide,x
                    ldb       #1
                    bra       SH_GotSide
SH_Side0            clrb
SH_GotSide          tsta
                    bne       SHMFM
                    tstb
                    beq       SHSetDensity
SHMFM               orb       #FM11_FDC_MFM
SHSetDensity        stb       >FM11_FDC_SIDE
                    tfr       x,d
                    incb
                    stb       >FM11_FDC_SECTOR
                    lbsr      FloppyUnitA
                    suba      #4
                    sta       >FM11_FDC_DRIVE
                    clrb
                    andcc     #^Carry
                    rts

BadUnit             orcc      #Carry
                    ldb       #E$Unit
                    rts

BadSector           orcc      #Carry
                    ldb       #E$Sect
                    rts

* Advance local physical sector and buffer by one 256-byte sector.
Advance             inc       V.LocalSect+2,u
                    bne       LL_ADVBUF
                    inc       V.LocalSect+1,u
                    bne       LL_ADVBUF
                    inc       V.LocalSect,u
LL_ADVBUF           inc       V.LocalBuf,u        +$0100
                    rts

* Count is computed before issuing the command. Use the initial sector
* register, not its value after the multiple-record command.
* Bounded to one side-track and one DMA mapping page (L2).
ChunkCount          lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       ChunkHD
                    lda       #D2SectorsPerSide+1
                    suba      >FM11_MFDC_SECTOR
                    bra       ChunkLimit
ChunkHD             lda       #HD2SectorsPerSide+1
                    suba      >FM11_FDC_SECTOR
* Cylinder 0/head 0 may contain 128-byte boot sectors.
                    ldx       V.LocalSect+1,u
                    cmpx      #HD2SectorsPerSide
                    bhs       ChunkLimit
                    lda       #1
ChunkLimit          cmpa      V.LocalCnt,u
                    bls       ChunkMemory
                    lda       V.LocalCnt,u
ChunkMemory         pshs      a
                    lda       V.LocalBuf,u
                    nega
                    bne       ChunkNonzero
                    lda       #26
ChunkNonzero
                    tst       V.LocalBuf+1,u
                    beq       ChunkAligned
                    deca
                    bne       ChunkAligned
                    lda       #1
ChunkAligned        cmpa      ,s
                    blo       ChunkDone
                    lda       ,s
ChunkDone           leas      1,s
                    rts

* A=single-record command; B=count. Preserve count on stack at caller.
MultiCommand        cmpb      #1
                    bls       MultiDone
                    ora       #$10
MultiDone           rts

AdvanceChunk        lda       V.RunCount,u
AdvanceRun          lbsr      Advance
                    dec       V.LocalCnt,u
                    deca
                    bne       AdvanceRun
                    rts

********************************************************************
* Read one physical 256-byte sector through the controller selected by
* PD.DRV.  SetupCHS must already have been called.
********************************************************************
ReadSector          lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       Read2HD

Read2D              ldx       V.LocalBuf,u
                    clr       >FM11_DMA0_ADDR_H
                    stx       >FM11_DMA0_ADDR_M
                    lda       V.RunCount,u
                    sta       >FM11_DMA0_COUNT_H
                    clr       >FM11_DMA0_COUNT_L
                    lda       #FM11_DMA_ENABLE
                    sta       >FM11_DMA0_MODE

                    lda       #FM11_MFDC_READSEC
                    ldb       V.RunCount,u
                    lbsr      MultiCommand
                    ldx       #FM11_MFDC_CMD
                    ldb       #E$Read
                    lbsr      FdcStartWait
                    lbcs      SectorError
                    lbsr      WaitDMA0
                    lbcs      ReadError
                    lbsr      WaitMiniFDC
                    lbcs      ReadError
                    bita      #FM11_MFDC_ERRMASK
                    lbne      ReadError
                    clrb
                    andcc     #^Carry
                    rts

Read2HD             ldx       V.LocalBuf,u
                    clr       >FM11_DMA1_ADDR_H
                    stx       >FM11_DMA1_ADDR_M
                    lda       V.RunCount,u
                    sta       >FM11_DMA1_COUNT_H
                    clr       >FM11_DMA1_COUNT_L
                    lda       #FM11_DMA_ENABLE
                    sta       >FM11_DMA1_MODE

                    lda       #FM11_FDC_READSEC
                    ldb       V.RunCount,u
                    lbsr      MultiCommand
                    ldx       #FM11_FDC_CMD
                    ldb       #E$Read
                    lbsr      FdcStartWait
                    lbcs      SectorError
                    lbsr      WaitDMA1
                    lbcs      ReadError
                    lbsr      WaitStdFDC
                    lbcs      ReadError
                    bita      #FM11_FDC_ERRMASK
                    lbne      ReadError
                    clrb
                    andcc     #^Carry
                    rts

ReadError           ldb       #E$Read
                    lbra      SectorError

********************************************************************
* Write one physical 256-byte sector through the selected controller.
********************************************************************
WriteSector         lbsr      CheckWriteProtect
                    lbcs      SectorErrAbort
                    lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       Write2HD

Write2D             ldx       V.LocalBuf,u
                    clr       >FM11_DMA0_ADDR_H
                    stx       >FM11_DMA0_ADDR_M
                    lda       V.RunCount,u
                    sta       >FM11_DMA0_COUNT_H
                    clr       >FM11_DMA0_COUNT_L
                    lda       #FM11_DMA_ENABLE+FM11_DMA_DIR_WRITE
                    sta       >FM11_DMA0_MODE

                    lda       #FM11_MFDC_WRITESEC
                    ldb       V.RunCount,u
                    lbsr      MultiCommand
                    ldx       #FM11_MFDC_CMD
                    ldb       #E$Write
                    lbsr      FdcStartWait
                    lbcs      SectorError
                    lbsr      WaitDMA0
                    lbcs      WriteError
                    lbsr      WaitMiniFDC
                    lbcs      WriteError
                    bita      #FM11_FDC_WRITEERR
                    lbne      WriteError
                    clrb
                    andcc     #^Carry
                    rts

Write2HD            ldx       V.LocalBuf,u
                    clr       >FM11_DMA1_ADDR_H
                    stx       >FM11_DMA1_ADDR_M
                    lda       V.RunCount,u
                    sta       >FM11_DMA1_COUNT_H
                    clr       >FM11_DMA1_COUNT_L
                    lda       #FM11_DMA_ENABLE+FM11_DMA_DIR_WRITE
                    sta       >FM11_DMA1_MODE

                    lda       #FM11_FDC_WRITESEC
                    ldb       V.RunCount,u
                    lbsr      MultiCommand
                    ldx       #FM11_FDC_CMD
                    ldb       #E$Write
                    lbsr      FdcStartWait
                    lbcs      SectorError
                    lbsr      WaitDMA1
                    lbcs      WriteError
                    lbsr      WaitStdFDC
                    lbcs      WriteError
                    bita      #FM11_FDC_WRITEERR
                    lbne      WriteError
                    clrb
                    andcc     #^Carry
                    rts


********************************************************************
* Write2D256Diag - diagnostic 256-byte MiniFDC sector write for IPL.
* Returns B=$01 DMA error, $02 DMA incomplete, or raw MiniFDC status.
********************************************************************
Write2D256Diag      ldx       V.LocalBuf,u
                    clr       >FM11_DMA0_ADDR_H
                    stx       >FM11_DMA0_ADDR_M
                    lda       #4
                    sta       >FM11_DMA0_COUNT_H
                    clr       >FM11_DMA0_COUNT_L
                    lda       #FM11_DMA_ENABLE+FM11_DMA_DIR_WRITE
                    sta       >FM11_DMA0_MODE
                    lda       #FM11_MFDC_WRITESEC+$10
                    sta       >FM11_MFDC_CMD
                    lbsr      WaitDMA0
                    lbcs      W2D_DMANotDone
                    lbsr      WaitMiniFDC
                    lbcs      W2D_FDCErr
                    bita      #FM11_FDC_WRITEERR
                    bne       W2D_FDCErr
                    clrb
                    andcc     #^Carry
                    rts
W2D_DMAErr          lbsr      AbortTransfer
                    ldb       #$01
                    orcc      #Carry
                    rts
W2D_DMANotDone      lbsr      AbortTransfer
                    ldb       #$02
                    orcc      #Carry
                    rts
W2D_FDCErr          pshs      a
                    lbsr      AbortTransfer
                    puls      b
                    orcc      #Carry
                    rts
Write2HD128         ldx       V.LocalBuf,u
                    clr       >FM11_DMA1_ADDR_H
                    stx       >FM11_DMA1_ADDR_M
                    lda       #2
                    sta       >FM11_DMA1_COUNT_H
                    clr       >FM11_DMA1_COUNT_L
                    lda       #FM11_DMA_ENABLE+FM11_DMA_DIR_WRITE
                    sta       >FM11_DMA1_MODE
                    lda       #FM11_FDC_WRITESEC+$10
                    sta       >FM11_FDC_CMD
                    lbsr      WaitDMA1
                    lbcs      W128_DMANotDone
                    lbsr      WaitStdFDC
                    lbcs      W128_FDCErr
                    bita      #FM11_FDC_WRITEERR
                    bne       W128_FDCErr
                    clrb
                    andcc     #^Carry
                    rts
W128_DMAErr         lbsr      AbortTransfer
                    ldb       #$01                diagnostic: DMA error
                    orcc      #Carry
                    rts
W128_DMANotDone     lbsr      AbortTransfer
                    ldb       #$02                diagnostic: DMA did not complete
                    orcc      #Carry
                    rts
W128_FDCErr         pshs      a
                    lbsr      AbortTransfer
                    puls      b                 return raw FDC status to Cobbler
                    orcc      #Carry
                    rts

WriteError          ldb       #E$Write
                    lbra      SectorError

********************************************************************
* ll_read / ll_write
********************************************************************
ll_read             lda       V.PhysSect,u
                    ldx       V.PhysSect+1,u
                    sta       V.LocalSect,u
                    stx       V.LocalSect+1,u
                    lda       V.SectCnt,u
                    sta       V.LocalCnt,u
                    ldx       V.CchPSpot,u
                    stx       V.LocalBuf,u

LL_RDLOOP           leax      ReadSector,pcr
                    lbsr      RetryChunk
                    lbcs      LL_RDEXIT
                    lbsr      AdvanceChunk
                    tst       V.LocalCnt,u
                    bne       LL_RDLOOP
                    clrb
                    andcc     #^Carry
LL_RDEXIT           rts

ll_write            lda       V.PhysSect,u
                    ldx       V.PhysSect+1,u
                    sta       V.LocalSect,u
                    stx       V.LocalSect+1,u
                    lda       V.SectCnt,u
                    sta       V.LocalCnt,u
                    ldx       V.CchPSpot,u
                    stx       V.LocalBuf,u

LL_WRLOOP           leax      WriteSector,pcr
                    lbsr      RetryChunk
                    lbcs      LL_WREXIT
                    lbsr      AdvanceChunk
                    tst       V.LocalCnt,u
                    bne       LL_WRLOOP
                    clrb
                    andcc     #^Carry
LL_WREXIT           rts

********************************************************************
* CheckWriteProtect - refresh Type I status with FORCE INTERRUPT and
* reject write-protected / not-ready media before any write transfer
* starts, so FORMAT and cache flushes fail immediately with the
* correct error instead of a generic write error mid-transfer.
* Exit: C clear if writable; C set, B=E$WP/E$NotRdy/E$Unit.
********************************************************************
CheckWriteProtect   lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       CWP_Std
                    lda       #$D0
                    sta       >FM11_MFDC_CMD
                    ldb       #16
CWP_MiniDelay       decb
                    bne       CWP_MiniDelay
                    lda       >FM11_MFDC_STATUS
                    bra       CWP_Test
CWP_Std             cmpa      #8
                    bhs       CWP_BadUnit
                    lda       #$D0
                    sta       >FM11_FDC_CMD
                    ldb       #16
CWP_StdDelay        decb
                    bne       CWP_StdDelay
                    lda       >FM11_FDC_CMD
CWP_Test            bita      #$80
                    bne       CWP_NotRdy
                    bita      #$40
                    bne       CWP_WP
                    clrb
                    andcc     #^Carry
                    rts
CWP_NotRdy          ldb       #E$NotRdy
                    orcc      #Carry
                    rts
CWP_WP              ldb       #E$WP
                    orcc      #Carry
                    rts
CWP_BadUnit         ldb       #E$Unit
                    orcc      #Carry
                    rts

* Classify only useful hardware errors; generic read/write errors remain
* sufficient for timeout, lost data and incomplete DMA.
SectorError         cmpb      #E$PrcAbt
                    beq       SectorErrAbort
                    pshs      b
                    lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       SectorErrHD
                    lda       >FM11_MFDC_STATUS
                    bra       SectorErrStatus
SectorErrHD         lda       >FM11_FDC_CMD
SectorErrStatus     puls      b
                    cmpb      #E$Write
                    bne       SectorErrReady
                    bita      #$40
                    beq       SectorErrReady
                    ldb       #E$WP
                    bra       SectorErrAbort
SectorErrReady      bita      #$80
                    beq       SectorErrCRC
                    ldb       #E$NotRdy
                    bra       SectorErrAbort
SectorErrCRC        bita      #$08
                    beq       SectorErrAbort
                    ldb       #E$CRC
SectorErrAbort      pshs      b
                    lbsr      AbortTransfer
                    puls      b
                    orcc      #Carry
                    rts


* Three attempts per sector/run. Rebuild CHS and DMA from unchanged
* request fields; only the caller advances the successful request.
RetryChunk          pshs      x
                    lda       #3
                    pshs      a
RetryChunkLoop      lbsr      SetupCHS
                    bcs       RetrySetupError
                    lbsr      ChunkCount
                    sta       V.RunCount,u
                    jsr       [1,s]
                    bcc       RetryChunkDone
                    cmpb      #E$WP
                    beq       RetryChunkFail
                    cmpb      #E$PrcAbt
                    beq       RetryChunkFail
                    bra       RetryAgain
RetrySetupError     cmpb      #E$Unit
                    beq       RetryChunkFail
                    cmpb      #E$Sect
                    beq       RetryChunkFail
                    pshs      b
                    lbsr      AbortTransfer
                    puls      b
RetryAgain          dec       ,s
                    bne       RetryChunkLoop
RetryChunkFail      orcc      #Carry
RetryChunkDone      leas      3,s
                    rts


* Shared Level 1/2 interrupt-driven sector wait.
                    use       fm11fdcirq.asm


********************************************************************
* GetStat / SetStat
********************************************************************
ll_getstat          ldx       PD.RGS,y
                    lda       R$B,x
                    cmpa      #SS.DSize
                    bne       gs_unknown
* B=0 selects LBA-style return: A=sector size in 256-byte units,
* X:Y=32-bit physical-sector count.
                    lda       #1
                    sta       R$A,x
                    clr       R$B,x
                    clra
                    clrb
                    std       R$X,x
                    lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       gs_2hd
                    ldd       #D2TotalSectors
                    bra       gs_size

gs_2hd              cmpa      #8
                    lbhs      BadUnit
                    ldd       #HD2TotalSectors
gs_size             std       R$Y,x
                    clrb
                    andcc     #^Carry
                    rts

gs_unknown          orcc      #Carry
                    ldb       #E$UnkSvc
                    rts

ll_setstat          ldx       PD.RGS,y
                    lda       R$B,x
                    cmpa      #SS.SQD
                    lbeq      ss_ok
                    cmpa      #SS.Reset
                    lbeq      ll_reset
                    cmpa      #SS.WTrk
                    lbeq      ll_writetrack
                    cmpa      #SS.FM11Boot
                    lbeq      ll_boottrack
                    cmpa      #SS.FM11IPL
                    lbeq      ll_ipl
                    orcc      #Carry
                    ldb       #E$UnkSvc
                    rts

********************************************************************
* SS.Reset - restore the selected floppy controller to track zero.
********************************************************************
ll_reset            lbsr      InvalidateCylinder
                    clra
                    lbsr      SeekCylinder
                    lbcs      SeekWriteError
                    lbra      ss_ok

********************************************************************
* SS.FM11IPL - write the reserved ROM IPL slots at physical T0/H0.
*
* Boot-ROM analysis shows different native layouts:
*   2D:  ROM reads S1-S2 as 2 x 256 bytes.  The established NitrOS-9 layout
*        also reserves S3-S4, so this routine intentionally writes four
*        256-byte slots and keeps the boottrack start at S5.
*   2HD: ROM reads S1-S4 as 4 x 128 bytes.
* FORMAT first creates the sector IDs with SS.WTrk; this routine then writes
* the corresponding reserved slots without changing the existing layout.
********************************************************************
ll_ipl              ldx       PD.RGS,y
                    ldx       R$X,x
                    stx       V.LocalBuf,u
                    lda       #4
                    sta       V.LocalCnt,u
                    lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       LIPL_2HD

LIPL_2D             ora       #FM11_MFDC_MOTOR
                    sta       >FM11_MFDC_DRIVE
                    clra
                    lbsr      SeekCylinder
                    lbcs      SeekWriteError
                    clr       >FM11_MFDC_SIDE
                    lda       #1
                    sta       >FM11_MFDC_SECTOR
                    lda       #4
                    sta       V.RunCount,u
                    lbsr      Write2D256Diag
                    lbcs      LIPL_Exit
                    lbra      ss_ok

LIPL_2HD            cmpa      #8
                    lbhs      BadUnit
                    suba      #4
                    sta       >FM11_FDC_DRIVE
                    clra
                    lbsr      SeekCylinder
                    lbcs      SeekWriteError
                    clr       >FM11_FDC_SIDE
                    lda       #1
                    sta       >FM11_FDC_SECTOR
                    lbsr      Write2HD128
                    lbcs      LIPL_Exit
                    lbra      ss_ok
LIPL_Exit           rts

********************************************************************
* SS.FM11Boot - rewrite only the reserved NitrOS-9 boottrack sectors.
*
* The reserved IPL area is deliberately left untouched.  On 2D the ROM
* itself reads S1-S2 but S1-S4 remain reserved by the current layout; on
* 2HD the ROM reads S1-S4 as 128-byte sectors.  Cobbler passes the
* target-specific 17-sector boottrack image
* in R$X, so the target media profile is independent of the booted system.
* For 2D this crosses from H0/S16 to H1/S1; native 2HD uses H1/S1-S17.
********************************************************************
ll_boottrack        ldx       PD.RGS,y
                    ldx       R$X,x              target-specific boottrack buffer
                    stx       V.LocalBuf,u
                    lda       #17
                    sta       V.LocalCnt,u
                    lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       LBT_2HD

LBT_2D              ora       #FM11_MFDC_MOTOR
                    sta       >FM11_MFDC_DRIVE
                    clra
                    lbsr      SeekCylinder
                    lbcs      SeekWriteError
                    clr       >FM11_MFDC_SIDE
                    lda       #5
                    sta       >FM11_MFDC_SECTOR
                    lda       #12
                    sta       V.RunCount,u
                    lbsr      Write2D
                    lbcs      LBT_Exit
                    lda       #1
                    sta       >FM11_MFDC_SIDE
                    sta       >FM11_MFDC_SECTOR
                    lda       V.LocalBuf,u
                    adda      #12
                    sta       V.LocalBuf,u
                    lda       #5
                    sta       V.RunCount,u
                    lbsr      Write2D
                    lbcs      LBT_Exit
                    lbra      ss_ok

LBT_2HD             cmpa      #8
                    lbhs      BadUnit
                    suba      #4
                    sta       >FM11_FDC_DRIVE
                    clra
                    lbsr      SeekCylinder
                    lbcs      SeekWriteError
                    lda       #FM11_FDC_MFM+1
                    sta       >FM11_FDC_SIDE
                    lda       #1
                    sta       >FM11_FDC_SECTOR
                    lda       #17
                    sta       V.RunCount,u
                    lbsr      Write2HD
                    lbcs      LBT_Exit
                    lbra      ss_ok

LBT_Exit             rts

********************************************************************
* SS.WTrk - write one complete format track image.
*
* FORMAT register convention:
*   R$X = address of Write Track image
*   R$U = physical track number
*   R$Y low byte bit 0 = side (other bits are density/TPI hints)
*
* FM-11 Format reserves physical cylinder 0 and passes cylinder 1 onward.
********************************************************************
ll_writetrack       lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       LWT_2HD

LWT_2D              ldx       PD.RGS,y
                    lda       R$U+1,x
                    lbsr      SeekCylinder
                    lbcs      LWT_Error
                    lda       R$Y+1,x
                    anda      #$01
                    sta       >FM11_MFDC_SIDE
                    lbsr      FloppyUnitA
                    ora       #FM11_MFDC_MOTOR
                    sta       >FM11_MFDC_DRIVE
                    lbsr      CheckWriteProtect
                    lbcs      LWT_ErrorKeep
                    ldx       R$X,x
                    clr       >FM11_DMA0_ADDR_H
                    stx       >FM11_DMA0_ADDR_M
                    lda       #$19                6400 bytes = $1900
                    sta       >FM11_DMA0_COUNT_H
                    clr       >FM11_DMA0_COUNT_L
                    lda       #FM11_DMA_ENABLE+FM11_DMA_DIR_WRITE
                    sta       >FM11_DMA0_MODE
                    lda       #FM11_MFDC_WRITETRK
                    sta       >FM11_MFDC_CMD
                    ldb       #16
LWTMiniDelay        decb
                    bne       LWTMiniDelay
                    lbsr      WaitMiniFDC
                    lbcs      LWT_Error
                    bita      #FM11_FDC_TRACKERR+FM11_FDC_DRQ
                    lbne      LWT_Error
                    lda       >FM11_DMA0_MODE
                    clr       >FM11_DMA0_MODE
                    ldd       >FM11_DMA0_COUNT_H
* 128-byte index field + 338 bytes/sector, excluding the final gap.
                    cmpd      #6400-(128+16*338-22)
                    lbhi      LWT_Error
                    lbra      ss_ok

LWT_2HD             cmpa      #8
                    lbhs      BadUnit
                    ldx       PD.RGS,y
                    lda       R$U+1,x
                    lbsr      SeekCylinder
                    lbcs      LWT_Error
                    ldb       R$Y+1,x
                    andb      #$01
                    tst       R$U+1,x
                    bne       LWTMFM
                    tstb
                    beq       LWTSetDensity
LWTMFM              orb       #FM11_FDC_MFM
LWTSetDensity       stb       >FM11_FDC_SIDE
                    lbsr      FloppyUnitA
                    suba      #4
                    sta       >FM11_FDC_DRIVE
                    lbsr      CheckWriteProtect
                    lbcs      LWT_ErrorKeep
                    ldx       R$X,x
                    clr       >FM11_DMA1_ADDR_H
                    stx       >FM11_DMA1_ADDR_M
                    lda       #$2A                10900 bytes = $2A94
                    sta       >FM11_DMA1_COUNT_H
                    lda       #$94
                    sta       >FM11_DMA1_COUNT_L
                    lda       #FM11_DMA_ENABLE+FM11_DMA_DIR_WRITE
                    sta       >FM11_DMA1_MODE
                    lda       #FM11_FDC_WRITETRK
                    sta       >FM11_FDC_CMD
* WRITE TRACK ends at INDEX, not DMA terminal count.  Supply the full
* 10900-byte padded buffer for compatibility; native FM uses fewer bytes.
                    ldb       #16
LWTCommandDelay     decb
                    bne       LWTCommandDelay
                    lbsr      WaitStdFDC
                    lbcs      LWT_Error
                    bita      #FM11_FDC_TRACKERR+FM11_FDC_DRQ
                    lbne      LWT_Error
                    lda       >FM11_DMA1_MODE    acknowledge DEND if set
                    clr       >FM11_DMA1_MODE    stop residual DMA at INDEX
* Require at least the FM boot stream through its last CRC token,
* or the MFM stream through its last CRC token. Do not require the gap
* padding to be consumed; its length differs with rotational timing.
                    lda       >FM11_FDC_SIDE
                    bita      #FM11_FDC_MFM
                    bne       LWTCheckMFM
                    ldd       >FM11_DMA1_COUNT_H
                    cmpd      #10900-4418
                    bra       LWTCheckCount
LWTCheckMFM         ldd       >FM11_DMA1_COUNT_H
                    cmpd      #10900-(128+26*338-22)
LWTCheckCount       lbhi      LWT_Error
                    lbra      ss_ok

LWT_ErrorKeep       pshs      b
                    lbsr      AbortTransfer
                    puls      b
                    orcc      #Carry
                    rts
LWT_Error           lbsr      AbortTransfer
                    orcc      #Carry
                    ldb       #E$Write
                    rts

ss_ok               clrb
                    andcc     #^Carry
                    rts

********************************************************************
* SeekCylinder - A=target cylinder, U=private statics, Y=path.
* Preserve A/X/Y; B=OS-9 error on failure. Select drive before
* restoring its saved TRACK value. No verify on unformatted media.
********************************************************************
SeekCylinder        pshs      a,x,y
                    lbsr      FloppyUnitB
                    cmpb      #8
                    lbhs       SeekBadUnit
                    leax      V.CylPos,u
                    leax      b,x
                    cmpb      #4
                    bhs       SeekStd
                    ldy       #FM11_MFDC_CMD
                    clr       >FM11_DMA0_MODE
                    orb       #FM11_MFDC_MOTOR
                    bra       SeekSelect
SeekStd             ldy       #FM11_FDC_CMD
                    clr       >FM11_DMA1_MODE
                    subb      #4
SeekSelect          stb       5,y
                    lbsr      WaitFDC
                    bcs       SeekFail
                    lda       ,x
                    bpl       SeekKnown
                    lda       #FM11_FDC_RESTORE_NOVERIFY
                    lbsr       Type1Command
                    bcs       SeekFail
                    clra
                    sta       ,x
SeekKnown           sta       1,y
                    cmpa      ,s
                    beq       SeekDone
                    lda       ,s
                    sta       3,y
                    lda       #FM11_FDC_SEEK
                    bsr       Type1Command
                    bcs       SeekFail
                    lda       ,s
                    sta       ,x
SeekDone            clrb
                    andcc     #^Carry
                    puls      a,x,y,pc
SeekFail            lda       #$D0
                    sta       ,y
                    lda       ,y
                    lda       #$FF
                    sta       ,x
                    ldb       #E$Seek
                    orcc      #Carry
                    puls      a,x,y
                    rts
SeekBadUnit         ldb       #E$Unit
                    orcc      #Carry
                    puls      a,x,y,pc

SeekError           orcc      #Carry
                    rts
SeekWriteError      orcc      #Carry
                    rts

* Wait for command completion with DMA disabled for Type I.
Type1Command        sta       ,y
                    ldb       #16
Type1Delay          decb
                    bne       Type1Delay
                    bsr       WaitFDC
                    bcs       Type1Done
                    bita      #FM11_FDC_TYPE1ERR
                    beq       Type1Done
                    orcc      #Carry
Type1Done           rts

WaitMiniFDC         pshs      y
                    ldy       #FM11_MFDC_CMD
                    bsr       WaitFDC
                    puls      y,pc
WaitStdFDC          pshs      y
                    ldy       #FM11_FDC_CMD
                    bsr       WaitFDC
                    puls      y,pc
WaitFDC             pshs      x,b
                    ldb       #16
WaitFDCOuter        ldx       #0
WaitFDCBusy         lda       ,y
                    bita      #FM11_FDC_BUSY
                    beq       WaitFDCDone
                    leax      -1,x
                    bne       WaitFDCBusy
                    decb
                    bne       WaitFDCOuter
                    orcc      #Carry
                    puls      x,b,pc
WaitFDCDone         andcc     #^Carry
                    puls      x,b,pc

InvalidateCylinder  pshs      d,x,cc
                    lbsr      FloppyUnitB
                    cmpb      #8
                    bhs       InvDone
                    leax      V.CylPos,u
                    lda       #$FF
                    sta       b,x
InvDone             puls      d,x,cc,pc



AbortTransfer       lbsr      InvalidateCylinder
                    lbsr      FloppyUnitA
                    cmpa      #4
                    bhs       AbortHD
                    clr       >FM11_DMA0_MODE
                    lda       #$D0
                    sta       >FM11_MFDC_CMD
                    rts
AbortHD             clr       >FM11_DMA1_MODE
                    lda       #$D0
                    sta       >FM11_FDC_CMD
                    rts

* Push in one register mask, so the common PULS restores X and Y in order.
WaitDMA0            pshs      b,x,y
                    ldx       #FM11_DMA0_MODE
                    bra       WaitDMA
WaitDMA1            pshs      b,x,y
                    ldx       #FM11_DMA1_MODE
WaitDMA             ldb       #8
WaitDMAOuter        ldy       #0
WaitDMALoop         lda       ,x
                    bita      #FM11_DMA_DONE
                    bne       WaitDMADone
                    leay      -1,y
                    bne       WaitDMALoop
                    decb
                    bne       WaitDMAOuter
WaitDMAFail         orcc      #Carry
                    puls      b,y,x,pc
WaitDMADone         cmpx      #FM11_DMA0_MODE
                    bne       WaitDMA1Count
                    ldx       #FM11_DMA0_COUNT_H
                    bra       WaitDMACount
WaitDMA1Count       ldx       #FM11_DMA1_COUNT_H
WaitDMACount        lda       ,x
                    ora       1,x
                    bne       WaitDMAFail
                    andcc     #^Carry
                    puls      b,y,x,pc

* Preserve Level 2 RBSuper slot numbering, including the HDD slots.
FloppyUnitA         lda       PD.DRV,y
                    cmpa      #12
                    bhs       FloppyBad
                    pshs      x
                    leax      >FloppyUnits,pcr
                    lda       a,x
                    puls      x,pc
FloppyBad           lda       #$FF
                    rts
FloppyUnitB         pshs      a
                    lbsr      FloppyUnitA
                    tfr       a,b
                    puls      a,pc
FloppyUnits         fcb       0,1,4,5,$FF,$FF,$FF,$FF,2,3,6,7

                    emod
eom                 equ       *
                    end
