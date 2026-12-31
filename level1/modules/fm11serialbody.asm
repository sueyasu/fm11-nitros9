********************************************************************
* Shared FM-11 USART0 SCF driver (Level 1 and Level 2).
* SERIAL-1: receive IRQ, 256-byte FIFO and signal-driven Read.
* Transmit retains the existing spin/yield policy until SERIAL-2.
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
                    ldd       #FM11_IRQSTAT
                    leax      RxIRQPacket,pcr
                    leay      RxIRQService,pcr
                    os9       F$IRQ
                    orcc      #IntMasks
                    bcs       InitError
                    inc       V.RxRegistered,u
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
                    anda      #^FM11_IRQ_RX
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    clr       V.RxWait,u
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

* FD03 bit 7 is shared with TXRDY; claim only our enabled RXRDY.
* U = device statics, DP = kernel. The data register acknowledges RX.
* Service one byte per entry to keep the IRQ bounded. On overflow,
* discard the newest byte but acknowledge RX so IRQ cannot get stuck.
* Retain the previous policy of discarding corrupt received bytes.
RxIRQService        pshs      cc
                    orcc      #IntMasks
                    lda       >FM11_IRQ_SHADOW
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
* A sleeping reader receives the configured signal, not a stray
* control character on its next read. NUL and disabled controls are
* ordinary data. Without a waiter preserve byte-stream behavior.
                    tst       V.RxWait,u
                    beq       RxIRQQueue
                    tsta
                    beq       RxIRQQueue
                    cmpa      V.INTR,u
                    beq       RxIRQIntr
                    cmpa      V.QUIT,u
                    bne       RxIRQQueue
                    ldb       #S$Abort
                    bra       RxIRQSignal
RxIRQIntr           ldb       #S$Intrpt
                    bra       RxIRQSignal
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
RxIRQAck            puls      cc
                    clrb
                    rts
RxIRQOther          puls      cc
                    orcc      #Carry
                    rts

********************************************************************
* Write
*
* Input character is in A.  Poll TXRDY, yielding the remainder of the
* current time slice while the transmitter is not ready.
********************************************************************

Write               pshs      dp
                    pshs      a
                    tfr       u,d
                    tfr       a,dp
                    puls      a
                    ldx       <V.PORT

* Same spin-then-yield policy as Read: TXRDY at 9600 bps recurs
* every ~1 ms, so tick-granularity sleeping caps output near
* 50 cps on real hardware.
                    pshs      a
WriteWait           ldx       #4000
                    pshs      x
WriteSpin           ldx       <V.PORT
                    ldb       StatReg,x
                    bitb      #StatTxRdy
                    bne       WriteReady
                    ldx       ,s
                    leax      -1,x
                    stx       ,s
                    bne       WriteSpin
                    leas      2,s
                    ldx       #1
                    os9       F$Sleep
                    bcs       WriteAbort
                    bra       WriteWait
WriteReady          leas      2,s
                    puls      a
                    sta       DataReg,x
                    clrb
                    andcc     #^Carry
                    puls      dp,pc
WriteAbort          leas      1,s
                    orcc      #Carry
                    puls      dp,pc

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
