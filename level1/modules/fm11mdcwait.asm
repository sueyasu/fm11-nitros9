********************************************************************
* FM-11 MDC polling waits. Timer 3 is the same free-running 2400 Hz
* counter as used for floppy deadlines. X holds the initial timestamp.
* One 15-second deadline covers an entire phase, including stale bytes.
********************************************************************
* Read one result byte when both result phase and byte ready are set.
* Entry: X = phase start timestamp. Exit: C set on timeout, otherwise
* A = byte. Preserve B,X,Y,U. Do not read the data port prematurely.
MdcReadResultByte   lbsr      FdcTimePending
                    bcc       MdcByteTimeout
                    lda       >FM11_MDC_STATUS
                    anda      #MDCResultReady+1
                    cmpa      #MDCResultReady+1
                    bne       MdcReadResultByte
                    lda       >FM11_MDC_DATA
                    andcc     #^Carry
                    rts
MdcByteTimeout      orcc      #Carry
                    rts

* WaitReady drains stale result bytes until command ready. A partially
* drained result need not contain ten more bytes. Never restart the
* deadline while draining, even if the controller keeps reporting data.
* Exit: C clear if ready; C set, B=E$NotRdy on timeout. Clobbers A,B,X.
WaitReady           lbsr      FdcTimeStart
WRdy_Wait           lbsr      FdcTimePending
                    bcc       WRdy_Timeout
                    lda       >FM11_MDC_STATUS
                    bita      #MDCResultReady
                    bne       WRdy_Drain
                    bita      #MDCCommandReady
                    beq       WRdy_Wait
                    clrb
                    andcc     #^Carry
                    rts
WRdy_Drain          bita      #1
                    beq       WRdy_Wait
                    lda       >FM11_MDC_DATA
                    bra       WRdy_Wait
WRdy_Timeout        orcc      #Carry
                    ldb       #E$NotRdy
                    rts

                    use       fm11fdctime.asm
