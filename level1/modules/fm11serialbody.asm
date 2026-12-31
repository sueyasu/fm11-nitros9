********************************************************************
* Shared FM-11 USART0 SCF driver (Level 1 and Level 2).
* SERIAL-1: receive IRQ, 256-byte FIFO and signal-driven Read.
* SERIAL-2: TXRDY IRQ while a writer waits; no transmit FIFO.
* SERIAL-3: SS.ComSt for asynchronous framing and DIP clock divider.
********************************************************************

                    org       0
DataReg             rmb       1
CtrlReg             rmb       1
StatReg             equ       CtrlReg

StatTxRdy           equ       $01
StatRxRdy           equ       $02
StatTxEmpty         equ       $04
StatDSR             equ       $80
StatRxErr           equ       $38                   PE|OE|FE
CmdEnable           equ       $37
ModeDefault         equ       $4E       8N1, x16
ComDefault          equ       PARNONE*256+WORD8+STOP1+FM11_BAUD_DIP16

                    org       V.SCF
V.RxHead            rmb       1
V.RxTail            rmb       1
V.RxFull            rmb       1
V.RxWait            rmb       1
V.RxRegistered      rmb       1
V.TxWait            rmb       1
V.ComType           rmb       1          PD.PAR
V.ComBaud           rmb       1          PD.BAU (adjacent)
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
* A previous attachment may have left a different mode or a last
* character in flight. Never reset a nonempty transmitter.
                    ldx       V.PORT,u
                    ldb       StatReg,x
                    bitb      #StatTxEmpty
                    beq       InitBusy
                    ldd       #FM11_IRQSTAT
                    leax      RxIRQPacket,pcr
                    leay      SerialIRQService,pcr
                    os9       F$IRQ
                    orcc      #IntMasks
                    bcs       InitError
                    inc       V.RxRegistered,u
                    lbsr      TxDisable
                    lda       #ModeDefault
                    lbsr      ProgramMode
                    ldd       #ComDefault
                    std       V.ComType,u
                    lbsr      RxEnable
                    puls      cc,y
                    clrb
                    rts
InitBusy            ldb       #E$DevBsy
                    bra       InitError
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
                    cmpa      #SS.ComSt
                    beq       GSComSt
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
                    bra       GSOk
* Return the actual driver-wide format, not a nominal path baud.
* DSR is readable (8251 status bit 7); DCD is not independently
* readable here. Carrier-loss handling belongs to SERIAL-4.
GSComSt             pshs      cc
                    orcc      #IntMasks
                    ldx       PD.RGS,y
                    ldd       V.ComType,u
                    std       R$Y,x
                    pshs      x
                    ldx       V.PORT,u
                    ldb       StatReg,x
                    andb      #StatDSR
                    bne       GSComDSR
                    ldb       #$40                 6551-style DSR absent
                    bra       GSComStatus
GSComDSR            clrb
GSComStatus         puls      x
                    stb       R$B,x
                    puls      cc
GSOk                clrb
                    rts

********************************************************************
* SetStat
* SS.ComSt uses the standard OS-9 caller Y=parity:baud/size/stop
* format. The FM-11 switch bank selects the external clock electrically;
* it is not a software baud-rate register or a readable DIP register.
* E/F in the low nibble mean external clock /64 or /16, respectively.
* No fiction that an absolute baud rate can be selected or read.
********************************************************************

SStt                cmpa      #SS.Open
                    beq       SSOpen
                    cmpa      #SS.Close
                    beq       SSOk
                    cmpa      #SS.ComSt
                    beq       SSSetCom
                    cmpa      #SS.HngUp
                    beq       SSOk
                    cmpa      #SS.Break
                    beq       SSOk
                    ldb       #E$UnkSvc
                    orcc      #Carry
                    rts

* Accept the original stock /T1 descriptor's 8N1/B9600 on Open.
* It never actually selected 9600; normalize only that legacy default.
* Explicit SS.ComSt requests for absolute baud codes still fail.
SSOpen              ldd       PD.PAR,y
                    cmpd      #PARNONE*256+WORD8+STOP1+B9600
                    bne       SSOk
                    ldb       #FM11_BAUD_DIP16
                    stb       PD.BAU,y
SSOk                clrb
                    rts

SSSetCom            pshs      cc
                    orcc      #IntMasks
                    ldx       PD.RGS,y
                    ldd       R$Y,x
                    cmpd      V.ComType,u
                    beq       SSComOK              SS.Opt may be unrelated
                    pshs      d                    keep requested format
* Only none, odd, even parity. Mark/space and handshake bits unsupported.
                    cmpa      #PARNONE
                    beq       SSComNone
                    cmpa      #PARODD
                    beq       SSComOdd
                    cmpa      #PAREVEN
                    bne       SSComBad
                    lda       #$30
                    bra       SSComSize
SSComOdd            lda       #$10
                    bra       SSComSize
SSComNone           clra
SSComSize           bitb      #$C0
                    bne       SSComBad
                    bitb      #WORD7
                    bne       SSComSeven
                    ora       #$0C                 8 bits
                    bra       SSComStop
SSComSeven          ora       #$08                 7 bits
SSComStop           bitb      #STOP2
                    bne       SSComTwo
                    ora       #$40                 1 stop
                    bra       SSComDiv
SSComTwo            ora       #$C0                 2 stops
SSComDiv            andb      #$0F
                    cmpb      #FM11_BAUD_DIP16
                    beq       SSCom16
                    cmpb      #FM11_BAUD_DIP64
                    bne       SSComBad
                    ora       #3
                    bra       SSComCheck
SSCom16             ora       #2

* Never truncate a transmission or reset an unread UART byte. Unlike
* TXRDY, TXEMPTY has no interrupt, so reject busy reconfiguration
* without spinning or sleeping. Buffered RX bytes remain intact.
SSComCheck          tst       V.TxWait,u
                    bne       SSComBusy
                    tst       V.RxWait,u
                    bne       SSComBusy
                    ldx       V.PORT,u
                    ldb       StatReg,x
                    andb      #StatTxEmpty+StatRxRdy
                    cmpb      #StatTxEmpty
                    bne       SSComBusy
                    lbsr      ProgramMode
                    puls      d
                    std       V.ComType,u
SSComOK             puls      cc
                    clrb
                    rts
SSComBad            ldb       #E$IllArg
                    bra       SSComError
SSComBusy           ldb       #E$DevBsy
SSComError          leas      2,s
                    puls      cc
                    orcc      #Carry
                    rts

* A=8251 async mode. Caller holds IRQ/FIRQ masks, and no TX is in
* flight. The three zero bytes synchronize the 8251 control parser
* even if a previous mode was synchronous; then internal reset,
* mode, command. Preserve the other IRQ sources exactly.
ProgramMode         pshs      a
                    lda       >FM11_IRQ_SHADOW
                    pshs      a
                    anda      #^(FM11_IRQ_RX+FM11_IRQ_TX)
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    ldx       V.PORT,u
                    clra
                    sta       CtrlReg,x
                    sta       CtrlReg,x
                    sta       CtrlReg,x
                    lda       #$40
                    sta       CtrlReg,x
                    lda       1,s
                    sta       CtrlReg,x
                    lda       #CmdEnable
                    sta       CtrlReg,x
                    puls      a
                    sta       >FM11_IRQ_SHADOW
                    sta       >FM11_IRQEN
                    puls      a,pc

                    emod
ModSize             equ       *
                    end
