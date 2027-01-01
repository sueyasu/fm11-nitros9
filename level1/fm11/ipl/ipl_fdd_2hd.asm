********************************************************************
* FM-11 2HD ROM IPL for NitrOS-9 Level 1
*
* The FM-11 bootstrap loads the IPL from T0/H0/S1 onward (256-byte MFM).
* The IPL code remains limited to 512 bytes at $0400.
* This IPL loads the 17-sector NitrOS-9 boottrack from T0/H1/S1-S17 (256-byte MFM), then jumps
* to $EB02 after loading it directly at $EB00.  The complete cylinder 0 is reserved from RBF.
********************************************************************

                    org       $0400

FM11_FDC_CMD        equ       $FD30
FM11_FDC_TRACK      equ       $FD31
FM11_FDC_SECTOR     equ       $FD32
FM11_FDC_SIDE       equ       $FD34
FM11_FDC_DRIVE      equ       $FD35
FM11_DMA1_ADDR      equ       $FD44
FM11_DMA1_COUNT     equ       $FD46
FM11_DMA1_MODE      equ       $FD51
FM11_DMA1_BANK      equ       $FD95

FDC_READSEC         equ       $80
FDC_ERRMASK         equ       $9C
DMA_READ_MODE       equ       $04
DMA_COMPLETE        equ       $80

BOOT_DEST           equ       $EB00
BOOT_ENTRY          equ       $EB02
BOOT_SECTORS        equ       17

start               bra       main
                    fcb       0,0,0,0,0,0,0,0,0,0,0

main                orcc      #$50
                    lds       #$3F00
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
                    sta       >FM11_FDC_DRIVE

* The 2HD MFM data track runs at 500 kb/s (16 us/byte).
* The boot IPL uses HD6844 DMA to transfer into the final physical
* boottrack address. Bank 0 is identity-mapped before MMU setup.
                    clr       >FM11_DMA1_MODE
                    clr       >FM11_DMA1_BANK

                    clr       >FM11_FDC_TRACK
                    lda       #$41               MFM + side 1
                    sta       >FM11_FDC_SIDE
                    lda       #1
                    sta       >FM11_FDC_SECTOR
                    ldx       #BOOT_DEST
                    lda       #BOOT_SECTORS
                    lbsr      read_sectors
                    lbcs      boot_error
                    jmp       BOOT_ENTRY

* A=sector count on this side, X=destination. Each command transfers
* exactly one 256-byte sector and waits for DMA and FDC completion.
read_sectors        pshs      a
read_next           clr       >FM11_DMA1_MODE
                    stx       >FM11_DMA1_ADDR
                    ldd       #256
                    std       >FM11_DMA1_COUNT
                    lda       #DMA_READ_MODE
                    sta       >FM11_DMA1_MODE
                    lda       #FDC_READSEC
                    sta       >FM11_FDC_CMD
                    pshs      x                  save DMA destination
                    lbsr      FdcTimeStart
dma_wait            lda       >FM11_DMA1_MODE
                    bita      #DMA_COMPLETE
                    bne       dma_done
                    lda       >FM11_FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    lbsr      FdcTimePending
                    bcs       dma_wait
read_fail           puls      x
                    clr       >FM11_DMA1_MODE
                    lda       #$D0
                    sta       >FM11_FDC_CMD
                    orcc      #1
                    puls      a,pc
* Reading HD6844 mode acknowledges DE. Once seen, never poll it again.
dma_done            lda       >FM11_DMA1_COUNT
                    ora       >FM11_DMA1_COUNT+1
                    bne       read_fail
fdc_finish          lda       >FM11_FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    bita      #1
                    beq       fdc_idle
                    lbsr      FdcTimePending
                    bcs       fdc_finish
                    bra       read_fail
fdc_idle            puls      x
                    clr       >FM11_DMA1_MODE
                    leax      256,x
                    dec       ,s
                    beq       read_ok
                    inc       >FM11_FDC_SECTOR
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
