********************************************************************
* Boot - FM-11 floppy boot module
*
* Loads OS9Boot from an RBF floppy in drive 0.  The standard
* boot_common code reads LSN0 and follows DD.BT.  v10 uses the
* fragmented-boot form: DD.BSZ=0 and DD.BT points at the file
* descriptor of /OS9Boot.
*
* Hardware path uses DMA0 through the FM-11 2D MiniFDC.  Geometry is 40 cylinders, 2 sides, 16 sectors
* per side, 256 bytes per sector.  The complete first physical track (32 sectors) is reserved for the ROM
* IPL and boottrack; RBF LSN0 starts at physical sector 32 (T1/H0/S1).
********************************************************************

                    nam       Boot
                    ttl       FM-11 floppy Boot module

                    ifp1
                    use       defsfile
                    endc

SectorsPerSide      equ       16
SectorsPerCyl       equ       32
TotalSectors        equ       40*SectorsPerCyl
BootReserveSectors  equ       32
RbfSectors          equ       TotalSectors-BootReserveSectors

rev                 set       $00
edition             set       1
tylg                set       Systm+Objct
atrv                set       ReEnt+rev

                    mod       eom,name,tylg,atrv,start,size

* boot_common static storage.  These names/layouts are required by
* level1/modules/boot_common.asm.
seglist             rmb       2
blockloc            rmb       2
blockimg            rmb       2
bootsize            rmb       2
LSN0Ptr             rmb       2
ddtks               rmb       1
ddfmt               rmb       1
CurCylinder         rmb       1                   $FF = unknown physical position
BootUnit            rmb       1
size                equ       .

name                fcs       /Boot/
                    fcb       edition

* Floppy boot_common configuration.  FM-11 floppy media has fewer than
* 65536 sectors, so only the low 16 bits of LSN are needed.
LSN24BIT            equ       0
FLOPPY              equ       1
FM11BootSeek        equ       1                   check all HWRead failures

* HWInit
*   Y = Address ($FD18, 2D MiniFDC)
* Start with DMA disabled; HWRead programs and enables DMA0 for each sector.
HWInit              lda       >FM11_DMA0_MODE
                    anda      #^FM11_DMA_ENABLE
                    sta       >FM11_DMA0_MODE
                    lda       >$FD23
                    coma
                    anda      #3
                    sta       BootUnit,u
                    ora       #FM11_MFDC_MOTOR
                    sta       >FM11_MFDC_DRIVE
                    lda       #$FF
                    sta       CurCylinder,u
                    clrb
                    andcc     #^Carry
                    rts

HWTerm              clrb
                    andcc     #^Carry
                    rts

                    use       boot_common.asm

********************************************************************
* HWRead - read one 256-byte sector
*
* Entry from boot_common:
*   X          = low 16 bits of LSN
*   U          = boot static storage
*   Y          = Address; must be preserved across calls
*   blockloc,U = destination buffer
*
* Exit:
*   X = destination buffer
*   C clear on success, B=error and C set on failure
********************************************************************
HWRead              cmpx      #RbfSectors
                    lbhs      HWSectorError
                    leax      BootReserveSectors,x

* Convert physical sector (RBF LSN + reserved boot area) to CHS.
                    clra
HWCalcCyl           cmpx      #SectorsPerCyl
                    blo       HWGotCyl
                    leax      -SectorsPerCyl,x
                    inca
                    bra       HWCalcCyl
HWGotCyl            lbsr      HWSeek
                    bcs       HWReadError
                    cmpx      #SectorsPerSide
                    blo       HWSide0
                    leax      -SectorsPerSide,x
                    ldb       #1
                    bra       HWGotSide
HWSide0             clrb
HWGotSide           stb       >FM11_MFDC_SIDE
                    tfr       x,d
                    incb
                    stb       >FM11_MFDC_SECTOR

* Level 1 uses a flat 16-bit address space, so blockloc is also the DMA
* physical address.  Mask interrupts only while programming DMA/FDC.
                    pshs      cc
                    orcc      #IntMasks
                    ldx       blockloc,u
                    bsr       SetupDMA0
                    lda       #FM11_MFDC_READSEC
                    sta       >FM11_MFDC_CMD
                    puls      cc

                    bsr       DMA0Wait
                    bcs       HWReadError
                    lbsr      HWWaitFDC
                    bcs       HWReadError
                    bita      #FM11_MFDC_ERRMASK
                    bne       HWReadError

                    ldx       blockloc,u
                    clrb
                    andcc     #^Carry
                    rts

HWReadError         lda       #$FF
                    sta       CurCylinder,u
                    clr       >FM11_DMA0_MODE
                    lda       #$D0
                    sta       >FM11_MFDC_CMD
                    lda       >FM11_MFDC_CMD
                    orcc      #Carry
                    ldb       #E$Read
                    rts

********************************************************************
* SetupDMA0 - program DMA0 for one 256-byte Level 1 transfer.
*
* Entry:
*   X = destination address
*
* Level 1 logical addresses are physical addresses, so no MMR
* translation is required.  The DMA controller has a 20-bit address;
* the upper nibble is zero for the 64 KiB Level 1 address space.
********************************************************************
SetupDMA0           tfr       x,d
                    stb       >FM11_DMA0_ADDR_L
                    sta       >FM11_DMA0_ADDR_M
                    clr       >FM11_DMA0_ADDR_H

                    lda       #1
                    sta       >FM11_DMA0_COUNT_H
                    clr       >FM11_DMA0_COUNT_L
                    lda       #FM11_DMA_ENABLE
                    sta       >FM11_DMA0_MODE
                    rts

DMA0Wait            ldx       #$FFFF
DMA0WaitLoop        lda       >FM11_DMA0_MODE
                    bita      #FM11_DMA_DONE
                    bne       DMA0WaitDone
                    leax      -1,x
                    bne       DMA0WaitLoop
DMA0WaitError       orcc      #Carry
                    rts
DMA0WaitDone        lda       >FM11_DMA0_COUNT_H
                    ora       >FM11_DMA0_COUNT_L
                    bne       DMA0WaitError
                    andcc     #^Carry
                    rts

HWSectorError       orcc      #Carry
                    ldb       #E$Sect
                    rts


********************************************************************
* HWSeek - A = target cylinder; preserve X (sector within cylinder)
* and U/Y (boot_common ABI).  First access establishes track zero
* physically; subsequent accesses seek only when the cylinder changes.
* Verify is deliberately disabled ($0B/$1B).
********************************************************************
HWSeek              pshs      a,x
                    clr       >FM11_DMA0_MODE
                    lda       BootUnit,u
                    ora       #FM11_MFDC_MOTOR
                    sta       >FM11_MFDC_DRIVE
                    bsr       HWWaitFDC
                    bcs       HWSeekFail
                    lda       CurCylinder,u
                    bpl       HWSeekKnown
                    lda       #FM11_MFDC_RESTORE_NOVERIFY
                    bsr       HWType1
                    bcs       HWSeekFail
                    clra
                    sta       CurCylinder,u
HWSeekKnown         sta       >FM11_MFDC_TRACK
                    cmpa      ,s
                    beq       HWSeekDone
                    lda       ,s
                    sta       >FM11_MFDC_DATA
                    lda       #FM11_MFDC_SEEK
                    bsr       HWType1
                    bcs       HWSeekFail
                    lda       ,s
                    sta       CurCylinder,u
HWSeekDone          andcc     #^Carry
                    puls      a,x,pc
HWSeekFail          lda       #$D0
                    sta       >FM11_MFDC_CMD
                    lda       >FM11_MFDC_CMD
                    lda       #$FF
                    sta       CurCylinder,u
                    orcc      #Carry
                    puls      a,x,pc

* Type I operations do not use DMA. Allow BUSY to assert, then wait
* for completion before inspecting Type I status.
HWType1             sta       >FM11_MFDC_CMD
                    ldb       #16
HWType1Delay        decb
                    bne       HWType1Delay
                    bsr       HWWaitFDC
                    bcs       HWType1Done
                    bita      #FM11_MFDC_TYPE1ERR
                    beq       HWType1Done
                    orcc      #Carry
HWType1Done         rts

* Bounded BUSY wait, including worst-case full-stroke seeks.
* Return A = final status, carry set only on timeout.
HWWaitFDC           ldb       #16
HWWaitOuter         ldx       #0
HWWaitBusy          lda       >FM11_MFDC_STATUS
                    bita      #FM11_MFDC_BUSY
                    beq       HWWaitDone
                    leax      -1,x
                    bne       HWWaitBusy
                    decb
                    bne       HWWaitOuter
                    orcc      #Carry
                    rts
HWWaitDone          andcc     #^Carry
                    rts

Address             fdb       FM11_MFDC_CMD

                    emod
eom                 equ       *
                    end
