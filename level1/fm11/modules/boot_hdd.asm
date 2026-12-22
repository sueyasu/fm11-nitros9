********************************************************************
* Boot - FM-11 MDC hard disk Boot module
*
* RBF LSN0 begins at physical sector 32.  boot_common follows DD.BT,
* including the fragmented OS9Boot form used by FM-11 OS9Gen/Cobbler.
********************************************************************
                    nam       Boot
                    ttl       FM-11 MDC hard disk Boot module
                    ifp1
                    use       defsfile
                    endc
BootReserveSectors  equ       32
MDCResultReady      equ       $40
MDCCommandReady     equ       $80
MDCError            equ       $80
MDCBinaryMask       equ       $70
MDCDMA2Select       equ       $20
rev                 set       $00
edition             set       1
tylg                set       Systm+Objct
atrv                set       ReEnt+rev
                    mod       eom,name,tylg,atrv,start,size
seglist             rmb       2
blockloc            rmb       2
blockimg            rmb       2
bootsize            rmb       2
LSN0Ptr             rmb       2
ddtks               rmb       1
ddfmt               rmb       1
hwlba               rmb       3
BootUnitBit         rmb       1
readycnt            rmb       1
size                equ       .
name                fcs       /Boot/
                    fcb       edition
LSN24BIT            equ       1
FLOPPY              equ       0
FM11BootSeek        equ       1                   check all HWRead failures

HWInit              lda       >$FD23
                    coma
                    anda      #3
                    pshs      a
                    anda      #1
                    sta       BootUnitBit,u
                    puls      a
                    lsra
                    ora       #MDCDMA2Select
                    sta       >FM11_MDC_SELECT
                    lbsr      WaitReady
                    bcs       HWInitExit
                    lda       #FM11_MDC_SETCMASK
                    sta       >FM11_MDC_CMD
                    lda       BootUnitBit,u
                    ora       #MDCBinaryMask
                    sta       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    lbsr      WaitResult
HWInitExit          rts
HWTerm              clrb
                    andcc     #^Carry
                    rts
                    use       boot_common.asm

* Entry: B,X = 24-bit RBF LSN; blockloc,U = destination.
HWRead              pshs      b
                    tfr       x,d
                    addd      #BootReserveSectors
                    tfr       d,x
                    puls      b
                    adcb      #0
                    stb       hwlba,u
                    stx       hwlba+1,u
                    lbsr      WaitReady
                    bcs       HWR_Bad
                    ldx       blockloc,u
                    clr       >FM11_DMA2_ADDR_H
                    stx       >FM11_DMA2_ADDR_M
                    lda       #1
                    sta       >FM11_DMA2_COUNT_H
                    clr       >FM11_DMA2_COUNT_L
                    lda       #FM11_DMA_ENABLE
                    sta       >FM11_DMA2_MODE
                    lda       #FM11_MDC_READ
                    sta       >FM11_MDC_CMD
                    lda       BootUnitBit,u
                    sta       >FM11_MDC_DATA       parameter 0: unit within controller pair
                    clr       >FM11_MDC_DATA       parameter 1
                    clr       >FM11_MDC_DATA       address bits 31..24
                    lda       hwlba,u
                    sta       >FM11_MDC_DATA       address bits 23..16
                    lda       hwlba+1,u
                    sta       >FM11_MDC_DATA       address bits 15..8
                    lda       hwlba+2,u
                    sta       >FM11_MDC_DATA       address bits 7..0
                    lda       #1
                    sta       >FM11_MDC_DATA       byte count = $0100
                    clr       >FM11_MDC_DATA
                    lbsr      WaitResult
                    bcs       HWR_Bad
                    lda       >FM11_DMA2_MODE
                    bita      #FM11_DMA_DONE
                    beq       HWR_Bad
                    lda       >FM11_DMA2_COUNT_H
                    ora       >FM11_DMA2_COUNT_L
                    bne       HWR_Bad
                    ldx       blockloc,u
                    clrb
                    andcc     #^Carry
                    rts
HWR_Bad             clr       >FM11_DMA2_MODE
                    orcc      #Carry
                    ldb       #E$Read
                    rts

WaitResult          pshs      x
                    ldx       #$FFFF
WR_Wait             lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       WR_Ready
                    leax      -1,x
                    bne       WR_Wait
                    puls      x
                    orcc      #Carry
                    ldb       #E$NotRdy
                    rts
WR_Ready            lda       >FM11_MDC_DATA
                    pshs      a
                    ldb       #9
WR_Drain            lda       >FM11_MDC_DATA
                    decb
                    bne       WR_Drain
                    puls      a
                    puls      x
                    bita      #MDCError
                    bne       WR_Error
                    clrb
                    andcc     #^Carry
                    rts
WR_Error            orcc      #Carry
                    ldb       #E$Read
                    rts

* WaitReady - drain any stale MDC result, then wait (bounded) for the
* command-ready status bit before issuing a new command.
* Exit: C clear if ready; C set, B=E$NotRdy on timeout.  Clobbers A,B,X.
WaitReady           lda       #64
                    sta       readycnt,u
WRdy_Outer          ldx       #$FFFF
WRdy_Wait           lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       WRdy_Drain
                    bita      #MDCCommandReady
                    bne       WRdy_OK
                    leax      -1,x
                    bne       WRdy_Wait
                    dec       readycnt,u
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
Address             fdb       FM11_MDC_CMD
                    emod
eom                 equ       *
                    end
