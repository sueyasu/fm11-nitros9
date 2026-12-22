********************************************************************
* llfm11hd - FM-11 MDC hard-disk low-level driver for RBSuper
*
* FM-11 MDC hard-disk low-level driver shared by all supported HDD
* descriptors.  PD.DRV=4..7 map to MDC physical drives 0..3.
*
* The MDC is used in binary-address mode, so RBF physical LSNs map
* directly to MDC sector numbers.  Data transfers use DMA channel 2.
* Geometry is supplied by the active RBF device descriptor; the driver
* itself is not tied to a particular M223x/M224x model.
* This implementation is polling-only.  Private SetStat services install the HDD IPL and Bootp1 reserved area.
********************************************************************

                    nam       llfm11hd
                    ttl       FM-11 RBSuper MDC hard-disk driver

                    ifp1
                    use       defsfile
                    use       rbsuper.d
                    endc

HDDBaseDrive        equ       4
MDCResultReady      equ       $40
MDCCommandReady     equ       $80
MDCError            equ       $80
MDCBinaryMask       equ       $70
MDCDMA2Select       equ       $20

rev                 set       $00
edition             set       1
tylg                set       Sbrtn+Objct
atrv                set       ReEnt+rev

                    mod       eom,name,tylg,atrv,start,0

                    org       V.LLMem
V.LocalSect         rmb       3
V.LocalCnt          rmb       1
V.LocalBuf          rmb       2
V.Attempts          rmb       1
V.ReadyCnt          rmb       1
V.Result0           rmb       1

name                fcs       /llfm11hd/
                    fcb       edition

* RBSuper low-level jump table: init/read/write/getstat/setstat/term.
start               lbra      ll_init
                    lbra      ll_read
                    lbra      ll_write
                    lbra      ll_getstat
                    lbra      ll_setstat
                    lbra      ll_term

ll_init             clrb
                    andcc     #^Carry
                    rts

ll_term             clr       >FM11_DMA2_MODE
                    clrb
                    andcc     #^Carry
                    rts

********************************************************************
* SelectDrive
*   PD.DRV 4..7 map to MDC drives 0..3.
*   Select DMA channel 2 and the high drive-select bits in FDC2.
* Exit: A=physical MDC drive number, C clear; or E$Unit.
********************************************************************
SelectDrive         lda       PD.DRV,y
                    suba      #HDDBaseDrive
                    cmpa      #4
                    bhs       BadUnit
                    pshs      a
                    lsra
                    anda      #$03
                    ora       #MDCDMA2Select
                    sta       >FM11_MDC_SELECT
                    puls      a
                    andcc     #^Carry
                    rts

BadUnit             orcc      #Carry
                    ldb       #E$Unit
                    rts

BadSector           orcc      #Carry
                    ldb       #E$Sect
                    rts

********************************************************************
* CheckSector
*
* RBSuper/RBF validates filesystem LSNs.  Do not impose a model-specific
* limit here: llfm11hd is shared by all supported M223x/M224x descriptors.
* The MDC reports an error if the selected physical unit rejects an address.
********************************************************************
CheckSector         clrb
                    andcc     #^Carry
                    rts

********************************************************************
* WaitResult - wait for MDC result phase, read and drain 10 result bytes.
* Result byte 0 bit 7 denotes error in the emulator's MDC implementation.
********************************************************************
WaitResult          ldx       #$FFFF
WR_Wait             lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       WR_Ready
                    leax      -1,x
                    bne       WR_Wait
                    orcc      #Carry
                    ldb       #E$NotRdy
                    rts
WR_Ready            lda       >FM11_MDC_DATA
                    sta       V.Result0,u
                    pshs      a
                    ldb       #9
WR_Drain            lda       >FM11_MDC_DATA
                    decb
                    bne       WR_Drain
                    puls      a
                    bita      #MDCError
                    bne       WR_Error
                    clrb
                    andcc     #^Carry
                    rts
WR_Error            orcc      #Carry
                    ldb       #E$Read
                    rts


********************************************************************
* WaitReady - drain any stale MDC result, then wait (bounded) for the
* command-ready status bit before issuing a new command.  A result
* left over from a timed-out command must never be mistaken for the
* next command's result.
* Exit: C clear if ready; C set, B=E$NotRdy on timeout.
* Clobbers A,B,X.  Y (path descriptor) is preserved.
********************************************************************
WaitReady           lda       #64
                    sta       V.ReadyCnt,u
WRdy_Outer          ldx       #$FFFF
WRdy_Wait           lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       WRdy_Drain
                    bita      #MDCCommandReady
                    bne       WRdy_OK
                    leax      -1,x
                    bne       WRdy_Wait
                    dec       V.ReadyCnt,u
                    bne       WRdy_Outer
                    orcc      #Carry
                    ldb       #E$NotRdy
                    rts
WRdy_Drain          ldb       #10
WRdy_DrLoop         lda       >FM11_MDC_DATA
                    decb
                    bne       WRdy_DrLoop
                    bra       WRdy_Wait
WRdy_OK             clrb
                    andcc     #^Carry
                    rts

********************************************************************
* StopDMA2 - disable DMA channel 2 so a late MDC completion cannot
* transfer into a buffer the caller has already reused.
********************************************************************
StopDMA2            clr       >FM11_DMA2_MODE
                    rts

********************************************************************
* SetBinary - put selected MDC drive into binary sector-address mode.
********************************************************************
SetBinary           lbsr      SelectDrive
                    bcs       SB_Exit
                    pshs      a
                    lbsr      WaitReady
                    bcs       SB_Fail
                    lda       #FM11_MDC_SETCMASK
                    sta       >FM11_MDC_CMD
                    puls      a
                    anda      #1
                    ora       #MDCBinaryMask
                    sta       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    lbsr      WaitResult
SB_Exit             rts
SB_Fail             puls      a
                    rts

********************************************************************
* SetupDMA2 - X=buffer, A=DMA direction bit (0 read, 1 write).
********************************************************************
* Chunk size in A; never cross a 64 KiB address boundary.
* Limit to 16 records to keep the existing bounded result wait practical.
* V.LLMem layout is unchanged; the count is recomputed after success.
ChunkCount          lda       V.LocalBuf,u
                    nega
                    bne       CC_Nonzero
                    lda       #16
CC_Nonzero
                    cmpa      #16
                    bls       CC_Limit
                    lda       #16
CC_Limit            tst       V.LocalBuf+1,u
                    beq       CC_Aligned
                    deca
                    bne       CC_Aligned
                    lda       #1
CC_Aligned          cmpa      V.LocalCnt,u
                    bls       CC_Done
                    lda       V.LocalCnt,u
CC_Done             rts

SetupDMA2           pshs      a
                    clr       >FM11_DMA2_ADDR_H
                    stx       >FM11_DMA2_ADDR_M
                    lbsr      ChunkCount
                    sta       >FM11_DMA2_COUNT_H
                    clr       >FM11_DMA2_COUNT_L
                    puls      a
                    ora       #FM11_DMA_ENABLE
                    sta       >FM11_DMA2_MODE
                    rts

********************************************************************
* SendRWParams - send the 8-byte Read/Write parameter block.
* The current LSN is 24-bit, so the binary address high byte is zero.
********************************************************************
SendRWParams        lbsr      SelectDrive
                    bcs       SRP_Exit
                    anda      #1                  parameter 0: drive low bit
                    sta       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA       parameter 1
                    clr       >FM11_MDC_DATA       address bits 31..24
                    lda       V.LocalSect,u
                    sta       >FM11_MDC_DATA       address bits 23..16
                    lda       V.LocalSect+1,u
                    sta       >FM11_MDC_DATA       address bits 15..8
                    lda       V.LocalSect+2,u
                    sta       >FM11_MDC_DATA       address bits 7..0
                    lbsr      ChunkCount
                    sta       >FM11_MDC_DATA       byte count high
                    clr       >FM11_MDC_DATA
                    clrb
                    andcc     #^Carry
SRP_Exit            rts

ReadSector          lda       #3
                    sta       V.Attempts,u
RS_Retry          lbsr      ReadOnce
                    bcc       RS_Done
                    cmpb      #E$Unit
                    beq       RS_Done
                    dec       V.Attempts,u
                    bne       RS_Retry
RS_Done           rts

ReadOnce          lbsr      CheckSector
                    bcs       RS_Exit
                    lbsr      SetBinary
                    bcs       RS_Error
                    lbsr      WaitReady
                    bcs       RS_Error
                    ldx       V.LocalBuf,u
                    clra
                    lbsr      SetupDMA2
                    lda       #FM11_MDC_READ
                    sta       >FM11_MDC_CMD
                    lbsr      SendRWParams
                    bcs       RS_Error
                    lbsr      WaitResult
                    bcs       RS_Error
                    lda       >FM11_DMA2_MODE
                    bita      #FM11_DMA_DONE
                    beq       RS_DMAErr
                    lda       >FM11_DMA2_COUNT_H
                    ora       >FM11_DMA2_COUNT_L
                    bne       RS_DMAErr
                    clrb
                    andcc     #^Carry
RS_Exit             rts
RS_DMAErr           ldb       #E$Read
RS_Error            lbsr      StopDMA2
                    cmpb      #E$Unit
                    beq       RS_KeepErr
                    cmpb      #E$NotRdy
                    beq       RS_KeepErr
                    ldb       #E$Read
RS_KeepErr          orcc      #Carry
                    rts

WriteSector          lda       #3
                    sta       V.Attempts,u
WS_Retry          lbsr      WriteOnce
                    bcc       WS_Done
                    cmpb      #E$Unit
                    beq       WS_Done
                    dec       V.Attempts,u
                    bne       WS_Retry
WS_Done           rts

WriteOnce         lbsr      CheckSector
                    bcs       WS_Exit
                    lbsr      SetBinary
                    bcs       WS_Error
                    lbsr      WaitReady
                    bcs       WS_Error
                    ldx       V.LocalBuf,u
                    lda       #FM11_DMA_DIR_WRITE
                    lbsr      SetupDMA2
                    lda       #FM11_MDC_WRITE
                    sta       >FM11_MDC_CMD
                    lbsr      SendRWParams
                    bcs       WS_Error
                    lbsr      WaitResult
                    bcs       WS_Error
                    lda       >FM11_DMA2_MODE
                    bita      #FM11_DMA_DONE
                    beq       WS_DMAErr
                    lda       >FM11_DMA2_COUNT_H
                    ora       >FM11_DMA2_COUNT_L
                    bne       WS_DMAErr
                    clrb
                    andcc     #^Carry
WS_Exit             rts
WS_DMAErr           ldb       #E$Write
WS_Error            lbsr      StopDMA2
                    cmpb      #E$Unit
                    beq       WS_KeepErr
                    cmpb      #E$NotRdy
                    beq       WS_KeepErr
                    ldb       #E$Write
WS_KeepErr          orcc      #Carry
                    rts

Advance             inc       V.LocalSect+2,u
                    bne       ADV_Buf
                    inc       V.LocalSect+1,u
                    bne       ADV_Buf
                    inc       V.LocalSect,u
ADV_Buf             inc       V.LocalBuf,u        +$0100 in 64K Level 1 space
                    rts

ll_read             lda       V.PhysSect,u
                    ldx       V.PhysSect+1,u
                    sta       V.LocalSect,u
                    stx       V.LocalSect+1,u
                    lda       V.SectCnt,u
                    sta       V.LocalCnt,u
                    ldx       V.CchPSpot,u
                    stx       V.LocalBuf,u
RD_Loop             tst       V.LocalCnt,u
                    lbeq      IO_Complete
                    lbsr      ReadSector
                    bcs       RD_Exit
                    lbsr      AdvanceChunk
                    bra       RD_Loop
                    clrb
                    andcc     #^Carry
RD_Exit             rts

ll_write            lda       V.PhysSect,u
                    ldx       V.PhysSect+1,u
                    sta       V.LocalSect,u
                    stx       V.LocalSect+1,u
                    lda       V.SectCnt,u
                    sta       V.LocalCnt,u
                    ldx       V.CchPSpot,u
                    stx       V.LocalBuf,u
WR_Loop             tst       V.LocalCnt,u
                    lbeq      IO_Complete
                    lbsr      WriteSector
                    bcs       WR_Exit
                    lbsr      AdvanceChunk
                    bra       WR_Loop
                    clrb
                    andcc     #^Carry
WR_Exit             rts

IO_Complete         clrb
                    andcc     #^Carry
                    rts

AdvanceChunk        lbsr      ChunkCount
AC_Loop             lbsr      Advance
                    dec       V.LocalCnt,u
                    deca
                    bne       AC_Loop
                    rts

ll_getstat          ldx       PD.RGS,y
                    lda       R$B,x
                    cmpa      #SS.DSize
                    bne       GS_Unknown
* Return descriptor geometry in SS.DSize CHS mode.  This keeps one
* llfm11hd binary valid for every supported M223x/M224x descriptor and
* lets Format derive the exact capacity without a model-specific constant.
*   A = bytes/sector code (1 = 256 bytes)
*   B = sides/heads (non-zero selects CHS mode)
*   X = cylinders
*   Y = sectors/track
                    lda       #1
                    sta       R$A,x
                    lda       PD.SID,y
                    sta       R$B,x
                    ldd       PD.CYL,y
                    std       R$X,x
                    ldd       PD.SCT,y
                    std       R$Y,x
                    clrb
                    andcc     #^Carry
                    rts
GS_Unknown          orcc      #Carry
                    ldb       #E$UnkSvc
                    rts

********************************************************************
* Private HDD boot-area SetStat services.
*
* SS.FM11HDIPL  writes the 512-byte ROM IPL to physical sectors 0-1.
* SS.FM11HDBoot writes the 17-sector Bootp1 image to sectors 2-18.
* RBF descriptors use IT.SOFF=19, so normal filesystem LSN0 begins at
* physical sector 19 and these writes never overlap the filesystem.
********************************************************************
HDWriteAsset        stx       V.LocalBuf,u
                    sta       V.LocalSect+2,u
                    clr       V.LocalSect,u
                    clr       V.LocalSect+1,u
                    stb       V.LocalCnt,u
HDWA_Loop           lbsr      WriteSector
                    bcs       HDWA_Exit
                    lbsr      AdvanceChunk
                    tst       V.LocalCnt,u
                    bne       HDWA_Loop
                    clrb
                    andcc     #^Carry
HDWA_Exit           rts

ll_setstat          ldx       PD.RGS,y
                    lda       R$B,x
                    cmpa      #SS.FM11HDIPL
                    beq       SS_HDIPL
                    cmpa      #SS.FM11HDBoot
                    beq       SS_HDBoot
                    cmpa      #SS.SQD
                    beq       SS_OK
                    cmpa      #SS.Reset
                    beq       SS_Reset
                    orcc      #Carry
                    ldb       #E$UnkSvc
                    rts
SS_HDIPL            ldx       R$X,x
                    clra                          physical sector 0
                    ldb       #2
                    bra       HDWriteAsset
SS_HDBoot           ldx       R$X,x
                    lda       #2                  physical sector 2
                    ldb       #17
                    bra       HDWriteAsset
SS_Reset            lbsr      SelectDrive
                    bcs       SS_ResetExit
                    clr       >FM11_DMA2_MODE
                    lbsr      WaitReady
SS_ResetExit        rts
SS_OK               clrb
                    andcc     #^Carry
                    rts

                    emod
eom                 equ       *
                    end
