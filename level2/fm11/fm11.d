                    IFNE      FM11.D-1

FM11.D              SET       1

********************************************************************
* FM-11 Level 2 definitions
*
* NitrOS-9 keeps the standard Level 2 8 KiB DAT abstraction.  The
* hardware backend expands each 8 KiB block into two consecutive 4 KiB
* FM-11 MMR pages.
********************************************************************

Color               SET       1
CPUType             SET       Color
TkPerSec            SET       50
PwrLnFrq            SET       50
SHIFTBIT            EQU       %00000001

********************************************************************
* Level 2 kernel-track RAM placement
*
* The IPL loads the complete 21-sector ($1500-byte) kernel track directly
* at $E100.  REL and Boot consume the first $0300 bytes, leaving the
* existing $1200-byte Krn slot unchanged.
*
*   $E100-$E19F  REL   ($00A0)
*   $E1A0-$E3FF  Boot  ($0260 slot)
*   $E400-$F5FF  Krn   ($1200 slot maximum)
*   $FC00-$FFFF  CPU-card fixed area
********************************************************************

FM11_L2_REL_BASE    EQU $E100
FM11_L2_REL_SLOT    EQU $00A0
FM11_L2_BOOT_BASE   EQU FM11_L2_REL_BASE+FM11_L2_REL_SLOT
FM11_L2_BOOT_SLOT   EQU $0260
FM11_L2_KRN_BASE    EQU FM11_L2_BOOT_BASE+FM11_L2_BOOT_SLOT
FM11_L2_KRN_SLOT    EQU $1200

Bt.Start            EQU FM11_L2_REL_BASE
Bt.Size             EQU FM11_L2_REL_SLOT+FM11_L2_BOOT_SLOT+FM11_L2_KRN_SLOT

********************************************************************
* FM-11 hardware MMR
********************************************************************

FM11_MMR_BASE       EQU       $FD80
FM11_MMR_TASK       EQU       $FD90
FM11_MMR_CTRL       EQU       $FD93
FM11_MMR_ENABLE     EQU       $80
FM11_ROM_RAM        EQU       $01
FM11_MMR_PAGES      EQU       16

FM11_ROMCTL         EQU       FM11_MMR_CTRL

********************************************************************
* NitrOS-9 Level 2 DAT geometry
********************************************************************

DAT.BlCt            EQU       8
DAT.BlSz            EQU       $2000
DAT.ImSz            EQU       DAT.BlCt*2
DAT.Addr            EQU       -(DAT.BlSz/256)

* These names are retained for common-source assembly.  Direct FM-11
* hardware manipulation must use the backend/trampoline because one
* DAT entry expands to two hardware registers.
DAT.Task            EQU       FM11_MMR_TASK
DAT.Regs            EQU       FM11_MMR_BASE

* NitrOS-9 software task allocation (32 tasks) is independent of the
* hardware bank cache: bank 0 is the system map and banks 1-15 cache
* user DAT images under tag control (see FM11_L2_BANKTAGS below).
DAT.TkCt            EQU       32

DAT.BlMx            EQU       $7F
DAT.BMSz            EQU       $80
DAT.Free            EQU       $33FF
DAT.WrPr            EQU       0
DAT.WrEn            EQU       0

SysTask             EQU       0
IOBlock             EQU       $7F
ROMBlock            EQU       $7F
IOAddr              EQU       $7F
ROMCount            EQU       1
RAMCount            EQU       1
MoveBlks            EQU       DAT.BlCt-ROMCount-2
BlockTyp            EQU       1
ByteType            EQU       2
Limited             EQU       1
UnLimitd            EQU       2
RAMCheck            EQU       BlockTyp
ROMCheck            EQU       Limited
LastRAM             EQU       DAT.BlMx
MappedIO            EQU       true

* Task-0 identity mapping places the kernel's 8 KiB block at physical
* pages $0E/$0F.
KrnBlk              SET       $07

********************************************************************
* Fixed CPU-card RAM trampoline
********************************************************************

FM11_L2_TRAMP        EQU       $FE00
FM11_L2_SWI3         EQU       $FE00
FM11_L2_SWI2         EQU       $FE08
FM11_L2_FIRQ         EQU       $FE10
FM11_L2_IRQ          EQU       $FE18
FM11_L2_SWI          EQU       $FE20
FM11_L2_NMI          EQU       $FE28
FM11_L2_STATE        EQU       $FEC0
FM11_L2_USERS        EQU       $FEC6
* Hardware bank cache tags live in fixed SRAM between the trampoline
* state block and its SWI stack.  Bank 0 is the resident system map;
* banks 1-15 cache user DAT images.  Each tag byte holds the software
* task number times two (the D.TskIPt offset); zero means invalid, so
* the zero-filled trampoline payload initializes the cache empty and an
* unprogrammed bank is never selected.  BANKVICTIM is the next bank
* index (0-14, bank = index+1) to evict on a cache miss.
* $FEC8/$FEC9 are FM11_EVENT_PENDING/ENABLED (below), so the tags
* start at $FECA: tags $FECA-$FED8, victim $FED9, clear of SWISTACK.
FM11_HW_BANKS        EQU       15
FM11_L2_BANKTAGS     EQU       $FECA
FM11_L2_BANKVICTIM   EQU       FM11_L2_BANKTAGS+FM11_HW_BANKS
FM11_L2_SWISTACK     EQU       $FEE0
FM11_L2_RETUSR       EQU       $FF00
FM11_L2_JMPUSR       EQU       $FF20
FM11_L2_RTIUSR       EQU       $FF2C
FM11_L2_RTIMASK      EQU       $FF34
FM11_L2_DATBUF       EQU       $FF44
* $FF54-$FF5D is fixed SRAM outside the MMR map.  Temporary mapping
* helpers save the actual hardware MMR contents here before remapping.
FM11_L2_MAPSAVE01    EQU       $FF54
FM11_L2_MAPSAVE56    EQU       $FF58
* F$Move cannot use the process stack while MMR10-MMR13 are replaced.
* Preserve the input D register here while taking a no-stack MMR snapshot.
FM11_L2_MAPTMP       EQU       $FF5C
FM11_L2_SETTASK      EQU       $FF60
FM11_L2_FLIP0        EQU       $FFA0
FM11_L2_TRAMP_END    EQU       $FFF0

********************************************************************
* Console / timer
********************************************************************

UART_DATA           EQU       $FD06
UART_CTRL           EQU       $FD07
UART_TXRDY          EQU       $01
UART_RXRDY          EQU       $02
* FM-11 PD.BAU low nibble: external DIP clock, no readable baud selector.
FM11_BAUD_DIP64     EQU       $0E
FM11_BAUD_DIP16     EQU       $0F

* FD04 is read-to-clear. The FIRQ front end captures it once; F$IRQ
* polls the non-destructive shadow instead of touching FD04.
FM11_EVENT          equ       $FD04
FM11_EVENT_TYPE     equ       $FD20
FM11_EVENT_FLAGS    equ       $FD21
FM11_EVENT_DATA     equ       $FD22
* Fixed SRAM, outside the task-dependent map and saved user S.
FM11_EVENT_PENDING  equ       $FEC8
FM11_EVENT_ENABLED  equ       $FEC9
FM11_IRQEN          EQU       $FD02
FM11_IRQSTAT        EQU       $FD03
FM11_IRQ_TX         EQU       $02
FM11_IRQ_RX         EQU       $04
FM11_IRQ_PTM        EQU       $10
FM11_IRQSTAT_PTM    EQU       $01
FM11_IRQSTAT_SERIAL EQU       $80
* Kernel DP bytes; the write-side masks cannot be read back from FD02/FD2C.
FM11_IRQ_SHADOW     EQU       $001C
FM11_XIRQ_SHADOW    EQU       $001D
FM11_XIRQEN         EQU       $FD2C
FM11_IRQ_MFDC       EQU       $20
FM11_XIRQ_SFD       EQU       $08
FM11_IRQSTAT_MFDC   EQU       $08
FM11_IRQSTAT_EXT    EQU       $20
FM11_FDC_INTRQ      EQU       $40
PTM_CTRL1           EQU       $FD39
PTM_STATUS          EQU       $FD39
PTM_COUNT1          EQU       $FD3C
PTM_CTRL_IRQ        EQU       $40
PTM_RELOAD          EQU       383       19200 Hz / (383+1) = 50 Hz
********************************************************************
* 2D MiniFDC and DMA channel 0
********************************************************************

FM11_MFDC_CMD       EQU       $FD18
FM11_MFDC_STATUS    EQU       $FD18
FM11_MFDC_TRACK     EQU       $FD19
FM11_MFDC_SECTOR    EQU       $FD1A
FM11_MFDC_DATA      EQU       $FD1B
FM11_MFDC_SIDE      EQU       $FD1C
FM11_MFDC_DRIVE     EQU       $FD1D
FM11_MFDC_MOTOR     EQU       $80        motor enable
FM11_MFDC_AUX       EQU       $FD1E
FM11_MFDC_IRQSTAT   EQU       $FD1F
FM11_MFDC_DRQ       EQU       $02
FM11_MFDC_ERRMASK   EQU       $9C       Type II read: NR/RNF/CRC/LOST
FM11_MFDC_READSEC   EQU       $80
FM11_MFDC_WRITESEC  EQU       $A0
FM11_MFDC_RESTORE   EQU       $00
FM11_MFDC_RESTORE_NOVERIFY EQU       $0B
FM11_MFDC_SEEK      EQU       $1B
FM11_MFDC_BUSY      EQU       $01
FM11_MFDC_TYPE1ERR  EQU       $90
FM11_MFDC_WRITETRK  EQU       $F0

********************************************************************
* 2HD standard FDC and DMA channel 1
********************************************************************

FM11_FDC_CMD        EQU       $FD30
FM11_FDC_STATUS     EQU       $FD30
FM11_FDC_TRACK      EQU       $FD31
FM11_FDC_SECTOR     EQU       $FD32
FM11_FDC_DATA       EQU       $FD33
FM11_FDC_SIDE       EQU       $FD34
FM11_FDC_MFM        EQU       $40        MFM=1, FM=0
FM11_FDC_DRIVE      EQU       $FD35
FM11_FDC_AUX        EQU       $FD36
FM11_FDC_IRQSTAT    EQU       $FD37
FM11_FDC_DRQ        EQU       $02
FM11_FDC_ERRMASK    EQU       $9C       Type II read: NR/RNF/CRC/LOST
FM11_FDC_READSEC    EQU       $80
FM11_FDC_WRITESEC   EQU       $A0
FM11_FDC_RESTORE    EQU       $00
FM11_FDC_RESTORE_NOVERIFY EQU       $0B
FM11_FDC_SEEK       EQU       $1B
FM11_FDC_BUSY       EQU       $01
FM11_FDC_TYPE1ERR   EQU       $90
FM11_FDC_WRITEERR   EQU       $FC       Type II write
FM11_FDC_TRACKERR   EQU       $E4       Type III WRITE TRACK
FM11_FDC_WRITETRK   EQU       $F0

FM11_DMA0_ADDR_H    EQU       $FD94
FM11_DMA0_ADDR_M    EQU       $FD40
FM11_DMA0_ADDR_L    EQU       $FD41
FM11_DMA0_COUNT_H   EQU       $FD42
FM11_DMA0_COUNT_L   EQU       $FD43
FM11_DMA0_MODE      EQU       $FD50

FM11_DMA1_ADDR_H    EQU       $FD95
FM11_DMA1_ADDR_M    EQU       $FD44
FM11_DMA1_ADDR_L    EQU       $FD45
FM11_DMA1_COUNT_H   EQU       $FD46
FM11_DMA1_COUNT_L   EQU       $FD47
FM11_DMA1_MODE      EQU       $FD51

********************************************************************
* Magnetic Disk Controller and DMA channel 2
********************************************************************

FM11_MDC_CMD        EQU       $FDC0
FM11_MDC_STATUS     EQU       $FDC0
FM11_MDC_DATA       EQU       $FDC1
FM11_MDC_SELECT     EQU       $FDC2
FM11_MDC_AUX        EQU       $FDC3
FM11_MDC_SETCMASK   EQU       $11
FM11_MDC_READ       EQU       $22
FM11_MDC_WRITE      EQU       $23

* Private services used to install the FM-11 bootstrap areas.
SS.FM11Boot         EQU       $90
SS.FM11IPL          EQU       $91
SS.FM11HDIPL        EQU       $92
SS.FM11HDBoot       EQU       $93

FM11_DMA2_ADDR_H    EQU       $FD96
FM11_DMA2_ADDR_M    EQU       $FD48
FM11_DMA2_ADDR_L    EQU       $FD49
FM11_DMA2_COUNT_H   EQU       $FD4A
FM11_DMA2_COUNT_L   EQU       $FD4B
FM11_DMA2_MODE      EQU       $FD52

FM11_DMA_DIR_WRITE  EQU       $01
FM11_DMA_ENABLE     EQU       $04
FM11_DMA_ERROR      EQU       $40
FM11_DMA_DONE       EQU       $80

DPort               SET       $FD30
HW.Page             SET       $FD

                    ENDC
