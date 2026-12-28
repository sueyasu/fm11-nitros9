********************************************************************
* FM-11 HDD ROM IPL for NitrOS-9 Level 1
*
* FM-11 ROM loads physical HDD sectors 0-1 (512 bytes) at $0400 and
* jumps to $0400.  This IPL loads physical sectors 2-18 (Bootp1.HD,
* 17 x 256 bytes) directly at $EB00 and jumps to $EB02.
********************************************************************
                    org       $0400

* Raw IPL is assembled standalone, so keep the hardware definitions local
* just as the 2D/2HD IPL sources do.
FM11_MDC_CMD        equ       $FDC0
FM11_MDC_STATUS     equ       $FDC0
FM11_MDC_DATA       equ       $FDC1
FM11_MDC_SELECT     equ       $FDC2
FM11_MDC_SETCMASK   equ       $11
FM11_MDC_READ       equ       $22

FM11_DMA2_ADDR_H    equ       $FD96
FM11_DMA2_ADDR_M    equ       $FD48
FM11_DMA2_COUNT_H   equ       $FD4A
FM11_DMA2_COUNT_L   equ       $FD4B
FM11_DMA2_MODE      equ       $FD52
FM11_DMA_ENABLE     equ       $04
FM11_DMA_ERROR      equ       $40
FM11_DMA_DONE       equ       $80
Carry               equ       $01

MDCResultReady      equ       $40
MDCCommandReady     equ       $80
MDCError            equ       $80
MDCBinaryMask       equ       $70
MDCDMA2Select       equ       $20

start               orcc      #$50
                    lds       #$3F00
* Timer 3: free-running external /8 deadline timebase (2400 Hz).
                    lda       #1
                    sta       >$FD39
                    lda       #$80
                    sta       >$FD38
                    clr       >$FD39
                    lda       #1
                    sta       >$FD38
                    ldd       #$FFFF
                    std       >$FD3E
                    lda       >$FD23
                    coma
                    anda      #3
                    pshs      a
                    anda      #1
                    sta       unitbit
                    puls      a
                    lsra
                    ora       #MDCDMA2Select
                    sta       >FM11_MDC_SELECT
                    lbsr      waitready
                    lbcs      fail
                    lda       #FM11_MDC_SETCMASK
                    sta       >FM11_MDC_CMD
                    lda       unitbit
                    ora       #MDCBinaryMask
                    sta       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    lbsr      waitresult
                    lbcs      fail
                    lda       #2
                    sta       sector
                    ldx       #$EB00
nextsec             lbsr      waitready
                    lbcs      fail
                    clr       >FM11_DMA2_ADDR_H
                    stx       >FM11_DMA2_ADDR_M
                    lda       #1
                    sta       >FM11_DMA2_COUNT_H
                    clr       >FM11_DMA2_COUNT_L
                    lda       #FM11_DMA_ENABLE
                    sta       >FM11_DMA2_MODE
                    lda       #FM11_MDC_READ
                    sta       >FM11_MDC_CMD
                    lda       unitbit
                    sta       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    lda       sector
                    sta       >FM11_MDC_DATA
                    lda       #1
                    sta       >FM11_MDC_DATA
                    clr       >FM11_MDC_DATA
                    lbsr      waitresult
                    lbcs      fail
                    lda       >FM11_DMA2_MODE
                    bita      #FM11_DMA_DONE
                    lbeq      fail
                    lda       >FM11_DMA2_COUNT_H
                    ora       >FM11_DMA2_COUNT_L
                    lbne      fail
                    inc       sector
                    leax      $0100,x
                    lda       sector
                    cmpa      #19
                    lblo      nextsec
                    jmp       $EB02
unitbit             fcb       0
sector              fcb       2
fail                clr       >FM11_DMA2_MODE
fail_loop           bra       fail_loop

waitresult          pshs      x
                    lbsr      FdcTimeStart
                    lbsr      MdcReadResultByte
                    bcs       wrtimeout
                    pshs      a
                    ldb       #9
wrdrain             lbsr      MdcReadResultByte
                    bcs       wrdraintimeout
                    decb
                    bne       wrdrain
                    puls      a
                    bita      #MDCError
                    bne       wrtimeout
                    andcc     #^Carry
                    puls      x,pc
wrdraintimeout      leas      1,s
wrtimeout           orcc      #Carry
                    puls      x,pc

* Preserve X (boot destination) across the shared-style ready wait.
waitready           pshs      x
                    lbsr      FdcTimeStart
wrdywait            lbsr      FdcTimePending
                    bcc       wrtimeout
                    lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       wrdydrain
                    bita      #MDCCommandReady
                    beq       wrdywait
                    andcc     #^Carry
                    puls      x,pc
wrdydrain           bita      #1
                    beq       wrdywait
                    lda       >FM11_MDC_DATA
                    bra       wrdywait

MdcReadResultByte   lbsr      FdcTimePending
                    bcc       MdcByteTimeout
                    lda       >FM11_MDC_STATUS
                    anda      #MDCResultReady+1
                    cmpa      #MDCResultReady+1
                    bne       MdcReadResultByte
                    lda       >FM11_MDC_DATA
                    andcc     #^Carry
                    rts
MdcByteTimeout      orcc      #Carry
                    rts

********************************************************************
* FM-11 MDC elapsed-time deadline, identical to the FDC timebase.
* T3 is a free-running 16-bit down-counter at 19200/8 = 2400 Hz
* (period 27.3 seconds). IPL and clock initialization program it.
* No timer reprogramming per command; simultaneous callers keep
* their own timestamp in X. Modular subtraction handles wrap.
* Mask IRQ/FIRQ for the paired counter read: PTM has a shared LSB
* buffer, also used by the system clock interrupt.
********************************************************************
FdcTimeStart        pshs      cc
                    orcc      #$50
                    ldx       >$FD3E
                    puls      cc,pc

* X = initial counter. Carry set while fewer than 36000 ticks
* (15 seconds) have elapsed. Preserve D, X, Y, U.
FdcTimePending      pshs      d
                    pshs      cc
                    orcc      #$50
                    ldd       >$FD3E
                    puls      cc
                    pshs      d
                    tfr       x,d
                    subd      ,s++
                    cmpd      #36000
                    puls      d,pc


                    end
