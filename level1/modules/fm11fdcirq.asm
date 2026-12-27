********************************************************************
* FM-11 FDC completion IRQ for llfm11 (Level 1 and Level 2).
* Ordinary DMA sector transfers only; Type I, PIO, boot assets and
* WRITE TRACK retain their original bounded polling paths.
*
* FD03 is non-destructive. One F$IRQ entry handles MiniFDC or SFD;
* FD1F/FD37 bit 6 identifies the actual controller (not other EXT IRQ).
* FDC status read acknowledges INTRQ. DMA DEND is deliberately left
* untouched for the caller's existing terminal-count check.
********************************************************************

FdcIRQPacket        fcb       0,FM11_IRQSTAT_MFDC+FM11_IRQSTAT_EXT,$70

* A = command, B = generic OS-9 transfer error, X = FDC base.
* U = RBSuper statics, Y = path. Preserve registers and caller IRQ mask;
* return carry only for detected error/timeout/abort.
FdcStartWait        pshs      cc,d,x,y
                    orcc      #IntMasks
* Don't sleep with an IRQ-masked caller, before the clock, or in the
* Level 2 kernel system process (F$Sleep is a no-op there).
                    lda       ,s
                    bita      #IRQMask
                    lbne      FdcPollStart
                    lda       >FM11_IRQ_SHADOW
                    bita      #FM11_IRQ_PTM
                    lbeq      FdcPollStart
                  IFEQ      Level-1
                    tst       >D.TSec
                    lbeq      FdcPollStart
                  ELSE
                    ldx       >D.VIRQ
                    lbeq      FdcPollStart
                    ldx       >D.Proc
                    cmpx      >D.SysPrc
                    lbeq      FdcPollStart
                  ENDC
                    tst       V.IRQFallback,u
                    lbne      FdcPollStart
                    ldx       >D.Proc
                    lbeq      FdcPollStart
                    lda       P$ID,x
                    lbeq      FdcPollStart
                    sta       V.IRQWait,u
* Register lazily, after RBSuper has successfully allocated its cache.
* One entry per statics pointer: F$IRQ removal matches that pointer.
                    tst       V.IRQRegistered,u
                    bne       FdcArm
                    ldd       #FM11_IRQSTAT
                    leax      FdcIRQPacket,pcr
                    leay      FdcIRQService,pcr
                    os9       F$IRQ
                    orcc      #IntMasks
                    bcc       FdcRegistered
                    inc       V.IRQFallback,u
                    clr       V.IRQWait,u
                    lbra      FdcPollStart
FdcRegistered       inc       V.IRQRegistered,u

FdcArm              ldx       3,s
                    lda       ,x                  clear stale INTRQ
                    clr       V.IRQDone,u
                    lda       4,s
                    sta       V.IRQActive,u
                    cmpx      #FM11_MFDC_CMD
                    bne       FdcArmHD
                    lda       >FM11_IRQ_SHADOW
                    ora       #FM11_IRQ_MFDC
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    bra       FdcIssue
FdcArmHD            lda       >FM11_XIRQ_SHADOW
                    ora       #FM11_XIRQ_SFD
                    sta       >FM11_XIRQ_SHADOW
                    sta       >FM11_XIRQEN
FdcIssue            lda       1,s
                    sta       ,x
* Waiter was published with IRQ masked. A completion before F$Sleep
* sends S$Wake, which the kernel consumes instead of losing the wakeup.
                    ldx       #2*TkPerSec         bounded wait even if IRQ is lost
FdcSleepLoop        lda       ,s
                    tfr       a,cc
                    os9       F$Sleep
                    orcc      #IntMasks
                    bcs       FdcWaitAbort
* F$Sleep can also return for an unrelated S$Wake; preserve the
* returned remaining tick count, and wait again if still incomplete.
                    pshs      x
                    ldx       >D.Proc
                    lda       P$State,x
                    bita      #Condem
                    bne       FdcSleepAbort
                    lda       P$Signal,x
                    cmpa      #S$Wake
                    bhi       FdcSleepAbort
                    puls      x
                    tst       V.IRQDone,u
                    bne       FdcFinish
                    cmpx      #1
                    bls       FdcFinish
                    leax      -1,x
                    bra       FdcSleepLoop
FdcSleepAbort       puls      x
                    bra       FdcWaitAbort
FdcFinish           clr       V.IRQWait,u
                    lbsr      FdcDisarm
                    tst       V.IRQDone,u
                    bne       FdcCheckStatus
* Missing IRQ (e.g. an older emulator). If the FDC did complete,
* accept its status and continue using legacy polling for this instance.
* If still BUSY, fail and let RetrySector abort/retry.
                    ldx       3,s
                    lda       ,x
                    bita      #FM11_FDC_BUSY
                    bne       FdcWaitFail
                    inc       V.IRQFallback,u
                    sta       V.IRQStatus,u
FdcCheckStatus      lda       V.IRQStatus,u
                    ldb       2,s
                    cmpb      #E$Write
                    beq       FdcCheckWrite
                    bita      #FM11_FDC_ERRMASK+FM11_FDC_BUSY
                    bra       FdcCheckDone
FdcCheckWrite       bita      #FM11_FDC_WRITEERR+FM11_FDC_BUSY
FdcCheckDone        bne       FdcWaitFail
                    puls      cc,d,x,y
                    andcc     #^Carry
                    rts
FdcWaitAbort        clr       V.IRQWait,u
                    lbsr      FdcDisarm
                    lda       #E$PrcAbt
                    sta       2,s
FdcWaitFail         puls      cc,d,x,y
                    orcc      #Carry
                    rts

* Legacy caller still verifies DMA DEND/count and FDC status.
FdcPollStart        puls      cc,d,x,y
                    sta       ,x
                    andcc     #^Carry
                    rts

* Only disable this controller's gate. No reads of write-side masks.
* Called with IRQ masked and no further command pending from this instance.
FdcDisarm           lda       V.IRQActive,u
                    beq       FdcDisarmDone
                    clr       V.IRQActive,u
                    cmpa      #$18
                    bne       FdcDisarmHD
                    lda       >FM11_IRQ_SHADOW
                    anda      #^FM11_IRQ_MFDC
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    rts
FdcDisarmHD         lda       >FM11_XIRQ_SHADOW
                    anda      #^FM11_XIRQ_SFD
                    sta       >FM11_XIRQ_SHADOW
                    sta       >FM11_XIRQEN
FdcDisarmDone       rts

* U is our statics pointer as installed with F$IRQ. No DP/path assumptions.
* Only claim this instance's active controller, not HDD/other EXT IRQs.
FdcIRQService       ldb       V.IRQActive,u
                    beq       FdcIRQOther
                    ldx       #$FD00
                    abx
                    lda       7,x
                    bita      #FM11_FDC_INTRQ
                    beq       FdcIRQOther
                    lda       ,x
                    sta       V.IRQStatus,u
                    inc       V.IRQDone,u
* Close the gate before waking the process, even if the old controller
* or emulator leaves INTRQ asserted after the status read.
                    lbsr      FdcDisarm
                    lda       V.IRQWait,u
                    beq       FdcIRQAck
                    clr       V.IRQWait,u
                    ldb       #S$Wake
                    os9       F$Send
FdcIRQAck           clrb
                    andcc     #^Carry
                    rts
FdcIRQOther         orcc      #Carry
                    rts

FdcIRQTerm          pshs      cc,y
                    orcc      #IntMasks
                    clr       V.IRQWait,u
                    lbsr      FdcDisarm
                    tst       V.IRQRegistered,u
                    beq       FdcIRQTermDone
                    clr       V.IRQRegistered,u
                    ldd       #FM11_IRQSTAT
                    ldx       #0
                    os9       F$IRQ
FdcIRQTermDone      puls      cc,y
                    clrb
                    andcc     #^Carry
                    rts
