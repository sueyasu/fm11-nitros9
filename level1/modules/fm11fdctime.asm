********************************************************************
* FM-11 FDC elapsed-time deadline, shared by Boot and llfm11.
* T3 is a free-running 16-bit down-counter at 19200/8 = 2400 Hz
* (period 27.3 seconds). IPL and clock initialization program it.
* No timer reprogramming per command; simultaneous callers keep
* their own timestamp in X. Modular subtraction handles wrap.
* Mask IRQ/FIRQ for the paired counter read: PTM has a shared LSB
* buffer, also used by the system clock interrupt.
********************************************************************
FdcTimeStart        pshs      cc
                    orcc      #$50
                    ldx       >$FD3E
                    puls      cc,pc

* X = initial counter. Carry set while fewer than 36000 ticks
* (15 seconds) have elapsed. Preserve D, X, Y, U.
FdcTimePending      pshs      d
                    pshs      cc
                    orcc      #$50
                    ldd       >$FD3E
                    puls      cc
                    pshs      d
                    tfr       x,d
                    subd      ,s++
                    cmpd      #36000
                    puls      d,pc

