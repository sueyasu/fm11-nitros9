********************************************************************
* Shared FM-11 USART0 SCF driver (Level 1 and Level 2).
* SERIAL-1: receive IRQ, 256-byte FIFO and signal-driven Read.
* SERIAL-2: TXRDY IRQ while a writer waits; no transmit FIFO.
********************************************************************

                    org       0
DataReg             rmb       1
CtrlReg             rmb       1
StatReg             equ       CtrlReg

StatTxRdy           equ       $01
StatRxRdy           equ       $02
StatRxErr           equ       $38                   PE|OE|FE
CmdEnable           equ       $37

                    org       V.SCF
V.RxHead            rmb       1
V.RxTail            rmb       1
V.RxFull            rmb       1
V.RxWait            rmb       1
V.RxRegistered      rmb       1
V.TxWait            rmb       1
V.RxFIFO            rmb       256
MemSize             equ       .

rev                 set       0

                    mod       ModSize,ModName,Drivr+Objct,ReEnt+rev,ModEntry,MemSize
                    fcb       UPDAT.
ModName             fcs       /fm11serial/
                    fcb       edition

ModEntry            lbra      Init
                    lbra      Read
                    lbra      Write
                    lbra      GStt
                    lbra      SStt
                    lbra      Term

* REL initializes the USART. Install the IRQ poll entry before opening
* only RXRDY's FD02 gate. A full IRQ table is an explicit Init error.
RxIRQPacket         fcb       0,FM11_IRQSTAT_SERIAL,$60

Init                pshs      cc,y
                    orcc      #IntMasks
                    clr       V.RxHead,u
                    clr       V.RxTail,u
                    clr       V.RxFull,u
                    clr       V.RxWait,u
                    clr       V.RxRegistered,u
                    clr       V.TxWait,u
                    ldd       #FM11_IRQSTAT
                    leax      RxIRQPacket,pcr
                    leay      SerialIRQService,pcr
                    os9       F$IRQ
                    orcc      #IntMasks
                    bcs       InitError
                    inc       V.RxRegistered,u
                    lbsr      TxDisable
                    lbsr      RxEnable
                    puls      cc,y
                    clrb
                    rts
InitError           puls      cc,y
                    orcc      #Carry
                    rts

* All writers of the IRQ mask use its RAM shadow, never FD02 readback.
* Re-open if the clock driver initialized the mask after our Init.
* Caller has both interrupts masked.
RxEnable            lda       >FM11_IRQ_SHADOW
                    bita      #FM11_IRQ_RX
                    bne       RxEnableDone
                    ora       #FM11_IRQ_RX
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
RxEnableDone        rts

Term                pshs      cc,y
                    orcc      #IntMasks
                    tst       V.RxRegistered,u
                    beq       TermDone
                    lda       >FM11_IRQ_SHADOW
                    anda      #^(FM11_IRQ_RX+FM11_IRQ_TX)
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    clr       V.RxWait,u
                    clr       V.TxWait,u
                    ldd       #FM11_IRQSTAT
                    ldx       #0
                    os9       F$IRQ
                    orcc      #IntMasks
                    bcs       TermError
                    clr       V.RxRegistered,u
TermDone            puls      cc,y
                    clrb
                    rts
TermError           lbsr      RxEnable
                    puls      cc,y
                    orcc      #Carry
                    rts

* Read: SCF serializes readers for this device. Publish the sole waiter
* with IRQ/FIRQ masked, then enable interrupts before F$Sleep(0).
* F$Send(S$Wake) before F$Sleep is not lost: OS-9 checks pending signals.
Read                pshs      cc
ReadCheck           orcc      #IntMasks
                    lbsr      RxEnable
                    ldx       >D.Proc
                    lda       P$State,x
                    bita      #Condem
                    bne       ReadAbort
                    ldb       P$Signal,x
                    cmpb      #S$Wake
                    bhi       ReadError
                    ldb       V.RxHead,u
                    cmpb      V.RxTail,u
                    bne       ReadReady
                    tst       V.RxFull,u
                    bne       ReadReady
                  IFGT      Level-1
* F$Sleep is deliberately a no-op in the Level 2 system process.
                    cmpx      >D.SysPrc
                    beq       ReadNotReady
                  ENDC
                    lda       P$ID,x
                    beq       ReadNotReady
                    sta       V.RxWait,u
                    ldx       #0
                    andcc     #^IntMasks
                    os9       F$Sleep
                    orcc      #IntMasks
                    clr       V.RxWait,u
                    bcs       ReadError
                    bra       ReadCheck

ReadReady           leax      V.RxFIFO,u
                    abx                            B is UNSIGNED (0..255)
                    lda       ,x
                    inc       V.RxHead,u
                    clr       V.RxFull,u
                    puls      cc
                    clrb
                    rts
ReadNotReady        ldb       #E$NotRdy
                    bra       ReadError
ReadAbort           ldb       #E$PrcAbt
ReadError           puls      cc
                    orcc      #Carry
                    rts

* FD03 bit 7 is shared by RXRDY and TXRDY. Service both enabled
* sources even if RX claimed the interrupt. Return carry set only
* if neither source was ours.
SerialIRQService    pshs      cc
                    orcc      #IntMasks
                    bsr       RxIRQService
                    bcs       SerialIRQTxOnly
                    lbsr      TxIRQService
                    bra       SerialIRQAck
SerialIRQTxOnly     lbsr      TxIRQService
                    bcs       SerialIRQOther
SerialIRQAck        puls      cc
                    clrb
                    rts
SerialIRQOther      puls      cc
                    orcc      #Carry
                    rts

* Claim only enabled RXRDY.
* U = device statics, DP = kernel. The data register acknowledges RX.
* Service one byte per entry to keep the IRQ bounded. On overflow,
* discard the newest byte but acknowledge RX so IRQ cannot get stuck.
* Retain the previous policy of discarding corrupt received bytes.
RxIRQService        lda       >FM11_IRQ_SHADOW
                    bita      #FM11_IRQ_RX
                    beq       RxIRQOther
                    ldx       V.PORT,u
                    ldb       StatReg,x
                    bitb      #StatRxRdy
                    beq       RxIRQOther
                    bitb      #StatRxErr
                    bne       RxIRQBad
                    lda       DataReg,x
* SCF supplies the interrupt/abort characters from the active path.
* A sleeping reader or writer receives the configured signal, not a stray
* control character on its next read. NUL and disabled controls are
* ordinary data. Without a waiter preserve byte-stream behavior.
                    tst       V.RxWait,u
                    bne       RxIRQControl
                    tst       V.TxWait,u
                    beq       RxIRQQueue
RxIRQControl        tsta
                    beq       RxIRQQueue
                    cmpa      V.INTR,u
                    beq       RxIRQIntr
                    cmpa      V.QUIT,u
                    bne       RxIRQQueue
                    ldb       #S$Abort
                    bra       RxIRQControlSignal
RxIRQIntr           ldb       #S$Intrpt
RxIRQControlSignal  tst       V.RxWait,u
                    bne       RxIRQSignal
                    lda       V.TxWait,u
                    pshs      a
                    lbsr      TxDisarm
                    puls      a
                    os9       F$Send
                    bra       RxIRQAck
RxIRQQueue          tst       V.RxFull,u
                    bne       RxIRQAck
                    ldb       V.RxTail,u
                    leax      V.RxFIFO,u
                    abx                            B is UNSIGNED (0..255)
                    sta       ,x
                    incb
                    stb       V.RxTail,u
                    cmpb      V.RxHead,u
                    bne       RxIRQWake
                    inc       V.RxFull,u
RxIRQWake           ldb       #S$Wake
RxIRQSignal         lda       V.RxWait,u
                    beq       RxIRQAck
                    clr       V.RxWait,u
                    os9       F$Send
                    bra       RxIRQAck
RxIRQBad            lda       DataReg,x
                    lda       #CmdEnable
                    sta       CtrlReg,x
RxIRQAck            clrb
                    rts
RxIRQOther          orcc      #Carry
                    rts

********************************************************************
* Transmit. TXRDY is level-sensitive: open its gate only when a
* writer is asleep (or about to sleep), and close it before wakeup.
* All gate helpers run under IntMasks and preserve the other gates.
********************************************************************
TxEnable            lda       >FM11_IRQ_SHADOW
                    ora       #FM11_IRQ_TX
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    rts
TxDisarm            clr       V.TxWait,u
TxDisable           lda       >FM11_IRQ_SHADOW
                    bita      #FM11_IRQ_TX
                    beq       TxDisableDone
                    anda      #^FM11_IRQ_TX
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
TxDisableDone       rts

TxIRQService        lda       >FM11_IRQ_SHADOW
                    bita      #FM11_IRQ_TX
                    beq       TxIRQOther
                    ldx       V.PORT,u
                    ldb       StatReg,x
                    bitb      #StatTxRdy
                    beq       TxIRQOther
                    bsr       TxDisable
                    lda       V.TxWait,u
                    clr       V.TxWait,u
                    tsta
                    beq       TxIRQAck
                    ldb       #S$Wake
                    os9       F$Send
TxIRQAck            clrb
                    rts
TxIRQOther          orcc      #Carry
                    rts

* SCF serializes writers. Keep the pending byte on the caller's
* stack, just as Read sleeps with its call frame intact. Recheck
* TXRDY after every wake (including unrelated signals); never poll
* the transmitter or use a periodic tick as the normal wait.
Write               pshs      cc,a
WriteCheck          orcc      #IntMasks
                    ldx       >D.Proc
                    lda       P$State,x
                    bita      #Condem
                    bne       WriteAbort
                    ldb       P$Signal,x
                    cmpb      #S$Wake
                    bhi       WriteError
                    ldx       V.PORT,u
                    ldb       StatReg,x
                    bitb      #StatTxRdy
                    bne       WriteReady
                    ldx       >D.Proc
                  IFGT      Level-1
                    cmpx      >D.SysPrc
                    beq       WriteNotReady
                  ENDC
                    lda       P$ID,x
                    beq       WriteNotReady
                    sta       V.TxWait,u
                    lbsr      TxEnable
                    ldx       #0
                    andcc     #^IntMasks
                    os9       F$Sleep
                    orcc      #IntMasks
                    bcs       WriteError
                    lbsr      TxDisarm
                    bra       WriteCheck
WriteReady          lbsr      TxDisarm
                    lda       1,s
                    sta       DataReg,x
                    puls      cc,a
                    clrb
                    rts
WriteNotReady       ldb       #E$NotRdy
                    bra       WriteError
WriteAbort          ldb       #E$PrcAbt
WriteError          lbsr      TxDisarm
                    puls      cc,a
                    orcc      #Carry
                    rts

********************************************************************
* GetStat
* SS.Ready reports buffered bytes (saturating 256 to 255).
* Never read the USART data register outside the IRQ handler.
********************************************************************

GStt                cmpa      #SS.EOF
                    beq       GSOk
                    cmpa      #SS.Ready
                    beq       GSReady
                    cmpa      #SS.ScSiz
                    beq       GSScSiz
                    ldb       #E$UnkSvc
                    orcc      #Carry
                    rts
GSReady             pshs      cc
                    orcc      #IntMasks
                    lbsr      RxEnable
                    ldb       V.RxTail,u
                    subb      V.RxHead,u
                    bne       GSHaveCount
                    tst       V.RxFull,u
                    beq       GSNotReady
                    ldb       #255
GSHaveCount         ldx       PD.RGS,y
                    stb       R$B,x
                    puls      cc
                    bra       GSOk
GSNotReady          puls      cc
                    ldb       #E$NotRdy
                    orcc      #Carry
                    rts
GSScSiz             ldx       PD.RGS,y
                    ldd       #80
                    std       R$X,x
                    ldd       #25
                    std       R$Y,x
GSOk                clrb
                    rts

********************************************************************
* SetStat
*
* The UART mode is still initialized by REL (8N1, x16).
* Communication options will be handled in SERIAL-3.  Accept the common SCF control calls as
* no-ops.  Unsupported calls return E$UnkSvc.
********************************************************************

SStt                cmpa      #SS.Open
                    beq       SSOk
                    cmpa      #SS.Close
                    beq       SSOk
                    cmpa      #SS.ComSt
                    beq       SSOk
                    cmpa      #SS.HngUp
                    beq       SSOk
                    cmpa      #SS.Break
                    beq       SSOk

                    ldb       #E$UnkSvc
                    orcc      #Carry
                    rts

SSOk                clrb
                    andcc     #^Carry
                    rts

                    emod
ModSize             equ       *
                    end
