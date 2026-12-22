********************************************************************
* FM-11 HDD ROM IPL for NitrOS-9 Level 2
*
* FM-11 ROM loads physical HDD sectors 0-1 (512 bytes) at $0400 and
* jumps to $0400.  This IPL loads the 21-sector Level 2 kernel track
* from physical sectors 2-22 at $E000 and jumps to $E002.
********************************************************************
                    org       $0400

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

BOOT_DEST           equ       $E100
BOOT_ENTRY          equ       $E102
BOOT_FIRST_SECTOR   equ       2
BOOT_SECTORS        equ       21
BOOT_END_SECTOR     equ       BOOT_FIRST_SECTOR+BOOT_SECTORS

start               orcc      #$50
                    lds       #$2500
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

                    lda       #BOOT_FIRST_SECTOR
                    sta       sector
                    ldx       #BOOT_DEST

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
                    cmpa      #BOOT_END_SECTOR
                    lblo      nextsec
                    jmp       BOOT_ENTRY

unitbit             fcb       0
sector              fcb       BOOT_FIRST_SECTOR
fail                bra       fail

waitresult          ldy       #$FFFF
wrwait              lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       wrready
                    leay      -1,y
                    bne       wrwait
                    orcc      #Carry
                    rts
wrready             lda       >FM11_MDC_DATA
                    pshs      a
                    ldy       #9
wrdrain             lda       >FM11_MDC_DATA
                    leay      -1,y
                    bne       wrdrain
                    puls      a
                    bita      #MDCError
                    bne       wrbad
                    andcc     #^Carry
                    rts
wrbad               orcc      #Carry
                    rts


* waitready - drain any stale MDC result, then wait (bounded) for the
* command-ready status bit before issuing a new command.
waitready           ldb       #64
                    stb       readycnt
wrdyouter           ldy       #$FFFF
wrdywait            lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       wrdydrain
                    bita      #MDCCommandReady
                    bne       wrdyok
                    leay      -1,y
                    bne       wrdywait
                    dec       readycnt
                    bne       wrdyouter
                    orcc      #Carry
                    rts
wrdydrain           ldb       #10
wrdydrloop          lda       >FM11_MDC_DATA
                    decb
                    bne       wrdydrloop
                    bra       wrdywait
wrdyok              andcc     #^Carry
                    rts
readycnt            fcb       0

                    end       start
