********************************************************************
* FM-11 2HD ROM IPL for NitrOS-9 Level 2
*
* The FM-11 1MB-FDD bootstrap loads T0/H0/S1-S4 as four native
* 128-byte FM sectors (512 bytes total) at $0400 and jumps to $0400.
* This IPL loads the 21-sector Level 2 REL/Boot/Krn image from
* T0/H1/S1-S21 (256-byte MFM) to $E100 and jumps to $E102.
* The complete cylinder 0 is reserved from RBF.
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
                    ldd       #BOOT_SECTORS*256
                    lbsr      read_run
                    lbcs      boot_error
                    jmp       BOOT_ENTRY

* One multiple-record command per side-track, D=bytes, X=destination.
read_run            clr       >FM11_DMA1_MODE
                    stx       >FM11_DMA1_ADDR
                    std       >FM11_DMA1_COUNT
                    lda       #DMA_READ_MODE
                    sta       >FM11_DMA1_MODE
                    lda       #$90
                    sta       >FM11_FDC_CMD
                    ldy       #8
dma_outer           ldu       #$FFFF
dma_wait            lda       >FM11_DMA1_MODE
                    bita      #DMA_COMPLETE
                    bne       dma_done
                    lda       >FM11_FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    leau      -1,u
                    cmpu      #0
                    bne       dma_wait
                    leay      -1,y
                    bne       dma_outer
read_fail           clr       >FM11_DMA1_MODE
                    lda       #$D0
                    sta       >FM11_FDC_CMD
                    orcc      #1
                    rts
* Reading HD6844 mode acknowledges DE. Once seen, never poll it again.
dma_done            lda       >FM11_DMA1_COUNT
                    ora       >FM11_DMA1_COUNT+1
                    bne       read_fail
                    ldu       #$FFFF
fdc_finish          lda       >FM11_FDC_CMD
                    bita      #FDC_ERRMASK
                    bne       read_fail
                    bita      #1
                    beq       fdc_idle
                    leau      -1,u
                    cmpu      #0
                    bne       fdc_finish
                    bra       read_fail
fdc_idle
                    clr       >FM11_DMA1_MODE
                    andcc     #$FE
                    rts
boot_error          bra       boot_error

                    end       start
