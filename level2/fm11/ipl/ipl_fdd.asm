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
                    ldy       #8
dma_outer           ldu       #$FFFF
dma_wait            lda       >DMA0_MODE
                    bita      #DMA_COMPLETE
                    bne       dma_done
                    lda       >FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    leau      -1,u
                    cmpu      #0
                    bne       dma_wait
                    leay      -1,y
                    bne       dma_outer
read_fail           clr       >DMA0_MODE
                    lda       #$D0
                    sta       >FDC_CMD
                    orcc      #1
                    puls      a,pc
* Reading HD6844 mode acknowledges DE. Once seen, never poll it again.
dma_done            lda       >DMA0_COUNT
                    ora       >DMA0_COUNT+1
                    bne       read_fail
                    ldu       #$FFFF
fdc_finish          lda       >FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    bita      #1
                    beq       fdc_idle
                    leau      -1,u
                    cmpu      #0
                    bne       fdc_finish
                    bra       read_fail
fdc_idle
                    clr       >DMA0_MODE
                    leax      256,x
                    dec       ,s
                    beq       read_ok
                    inc       >FDC_SECTOR
                    bra       read_next
read_ok             andcc     #$FE
                    puls      a,pc
boot_error          bra       boot_error

                    end       start
