********************************************************************
* FM-11 2D ROM IPL for NitrOS-9 Level 2
*
* The FM-11 ROM loads T0/H0/S1-S2 (512 bytes) at $0400 and jumps to
* $0400.  S3-S4 remain reserved.  The Level 2 kernel track begins at S5
* and is loaded directly at $E100.
********************************************************************

                    org       $0400

FDC_CMD             equ       $FD18
FDC_TRACK           equ       $FD19
FDC_SECTOR          equ       $FD1A
FDC_SIDE            equ       $FD1C
FDC_DRIVE           equ       $FD1D
DMA0_ADDR           equ       $FD40
DMA0_COUNT          equ       $FD42
DMA0_MODE           equ       $FD50
DMA0_BANK           equ       $FD94

FDC_READSEC         equ       $80
FDC_ERRMASK         equ       $9C
DMA_READ_MODE       equ       $04
DMA_COMPLETE        equ       $80

BOOT_DEST           equ       $E100
BOOT_ENTRY          equ       $E102
BOOT_SECTORS        equ       21

start               bra       main
                    fcb       0,0,0,0,0,0,0,0,0,0,0

main                orcc      #$50
                    lds       #$2500
* Timer 3 is the independent FDC deadline timebase (2400 Hz).
                    lda       #1
                    sta       >$FD39             select CR1
                    lda       #$80
                    sta       >$FD38             release reset, enable O1
                    clr       >$FD39             select CR3, no timer 2 IRQ yet
                    lda       #1
                    sta       >$FD38             continuous, external clock /8
                    ldd       #$FFFF
                    std       >$FD3E
                    lda       >$FD23
                    coma
                    anda      #3
                    ora       #$80               MiniFDC motor ON
                    sta       >FDC_DRIVE

* Bank 0 is identity-mapped before the boot image enables the MMU.
* Transfer directly into the final boottrack address via HD6844.
                    clr       >DMA0_MODE
                    clr       >DMA0_BANK

                    clr       >FDC_TRACK
                    clr       >FDC_SIDE
                    lda       #5
                    sta       >FDC_SECTOR
                    ldx       #BOOT_DEST
                    lda       #12
                    lbsr      read_sectors
                    lbcs      boot_error
                    lda       #1
                    sta       >FDC_SIDE
                    sta       >FDC_SECTOR
                    ldx       #BOOT_DEST+12*256
                    lda       #(BOOT_SECTORS-12)
                    lbsr      read_sectors
                    lbcs      boot_error
                    jmp       BOOT_ENTRY

* A=sector count on this side, X=destination. Each command transfers
* exactly one 256-byte sector and waits for DMA and FDC completion.
read_sectors        pshs      a
read_next           clr       >DMA0_MODE
                    stx       >DMA0_ADDR
                    ldd       #256
                    std       >DMA0_COUNT
                    lda       #DMA_READ_MODE
                    sta       >DMA0_MODE
                    lda       #FDC_READSEC
                    sta       >FDC_CMD
                    pshs      x                  save DMA destination
                    lbsr      FdcTimeStart
dma_wait            lda       >DMA0_MODE
                    bita      #DMA_COMPLETE
                    bne       dma_done
                    lda       >FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    lbsr      FdcTimePending
                    bcs       dma_wait
read_fail           puls      x
                    clr       >DMA0_MODE
                    lda       #$D0
                    sta       >FDC_CMD
                    orcc      #1
                    puls      a,pc
* Reading HD6844 mode acknowledges DE. Once seen, never poll it again.
dma_done            lda       >DMA0_COUNT
                    ora       >DMA0_COUNT+1
                    bne       read_fail
fdc_finish          lda       >FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    bita      #1
                    beq       fdc_idle
                    lbsr      FdcTimePending
                    bcs       fdc_finish
                    bra       read_fail
fdc_idle            puls      x
                    clr       >DMA0_MODE
                    leax      256,x
                    dec       ,s
                    beq       read_ok
                    inc       >FDC_SECTOR
                    bra       read_next
read_ok             andcc     #$FE
                    puls      a,pc
boot_error          bra       boot_error

********************************************************************
* FM-11 FDC elapsed-time deadline, shared by Boot and llfm11.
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

                    end       start
