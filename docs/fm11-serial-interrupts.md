# FM-11 USART0 interrupt-driven receive, transmit and configuration (SERIAL-1/2/3)

Level 1 and Level 2 use one fm11serial implementation
(`level1/modules/fm11serialbody.asm`). The driver retains REL's existing
8251A x16, 8N1 initialization as the default. SERIAL-3 implements
SS.ComSt for asynchronous format changes. SERIAL-4 will extend error handling. The corrected external clock is
provided by fm11-emulator SERIAL-0.

## Receive and IRQ ownership

- FD02 bit 2 (04h) enables RXRDY; FD03 bit 7 (80h) is the shared
  USART IRQ indication. FD07 bit 1 (02h) identifies RXRDY.
- Init registers a poll entry before enabling reception. Registration failure
  is an explicit OS-9 error rather than an unannounced polling fallback.
- IRQ mask updates use the kernel RAM shadow at 001Ch under IntMasks.
  Both clock drivers preserve already-enabled gates on first F$STime;
  Level 1 KRN / Level 2 REL clear the shadow at cold boot.
- The IRQ service claims enabled RXRDY, reads FD06 to acknowledge,
  and appends to a 256-byte circular buffer. Separate full and empty
  state permits using all 256 slots; indexes are unsigned.
  Overflow discards the newest byte, and bad incoming bytes are discarded
  and error flags reset, retaining the pre-existing error policy.
- Read and SS.Ready never consume UART registers. SS.Ready returns the
  number of buffered characters (255 if all 256 slots are occupied),
  or E$NotRdy for empty.
- With an empty FIFO, Read publishes the current process ID while
  interrupts are masked. It then enables IRQ/FIRQ and sleeps with
  F$Sleep(X=0). The IRQ clears the waiter and sends S$Wake. A signal
  arriving before sleep remains pending until F$Sleep consumes it.
  A wake without data rechecks the FIFO and sleeps again.
- SCF serializes access to the device. When a reader or writer is waiting, the
  configured nonzero V.INTR/V.QUIT bytes send S$Intrpt/S$Abort instead
  of being queued a second time. Elsewhere bytes remain data, as in
  the previous receive driver. A pending process signal or condemnation
  also exits Read/Write, with the waiter cleared on every sleep return.
  No attempt is made to signal a stale last-used process ID.
- Level 2's kernel system process cannot call F$Sleep meaningfully;
  if its buffer is empty, Read returns E$NotRdy instead of spinning.
- Term closes the RX and TX gates, clears both waiters and unregisters the
  poll entry before IOMAN frees the static storage. It leaves USART
  mode unchanged. Reinitialization starts with an empty FIFO and restores
  8N1/x16 once TXEMPTY is asserted.

## Transmit (SERIAL-2)

- FD02 bit 1 (02h) enables TXRDY; FD07 bit 0 identifies TXRDY.
  The shared IRQ entry services both enabled sources when both are ready.
- Write transmits immediately if ready. Otherwise it publishes one
  process ID and enables TXRDY under IntMasks, then sleeps indefinitely
  (F$Sleep X=0) until woken. The pending byte stays on its stack, not in
  a transmit FIFO. Every wake rechecks readiness and process signals.
- The ISR closes the TX gate before clearing the waiter and sending
  S$Wake, preventing a continuous TXRDY interrupt when idle.
  A ready source with no waiter is also disarmed. The sender alone
  writes FD06. RX, PTM and FDD gates are preserved.
- When CTS inhibits transmission in the emulator, TXRDY is false;
  transmit resumes on the readiness interrupt, with no periodic polling.
  Interrupt/abort cancels a blocked write, closes the gate and returns
  the error without submitting the pending byte. Ordinary input is
  still queued while waiting for TX.
- Level 2 system-process calls return E$NotRdy if TX is unavailable
  (F$Sleep would be a no-op); immediate writes remain supported.

## Communication settings (SERIAL-3)

The Communication SW4..8 DIP bank is wired to the external 8251 clock.
It is not exposed as a readable register in the FM-11 I/O map implemented
by fm11-emulator; FD23 is the **boot** DIP, not the communication DIP.
No new emulator-only register is introduced. The hardware clock, divided
by the 8251 mode, determines the actual baud. The driver cannot report
a measured absolute baud rate or change the DIP switches from software.

/T1 now defaults to `par=00 bau=0F` (8N1, x16). The baud field retains
the OS-9 word-size (bit 5) and stop-bit (bit 4) layout, but reserves the
two otherwise unused low-nibble values for FM-11:

| Low nibble | Meaning |
| --- | --- |
| F | External DIP clock /16 (default) |
| E | External DIP clock /64 |

| SW4..8 (decimal) | x16 baud (F) | x64 baud (E) |
| ---: | ---: | ---: |
| 8 | 300 | 75 |
| 9 | 600 | 150 |
| 0 | 1200 | 300 |
| 1 | 2400 | 600 |
| 2 | 4800 | 1200 |
| 3 | 9600 | 2400 |
| 4 | 19200 | 4800 |
| 5 | 38400 (derived, not documented for real hardware) | 9600 |

Other DIP combinations and synchronous operation are not supported by
this stage. The listed external clocks are those verified in the
fm11-emulator SERIAL-0 mapping; actual hardware availability must be
verified separately.

`tmode` uses hexadecimal option bytes. On the serial path (or with
the appropriate path selected), examples:

```sh
tmode                         # query current format
tmode par=00 bau=0F           # 8N1 x16
tmode par=60 bau=2F           # 7E1 x16
tmode par=20 bau=1F           # 8O2 x16
tmode par=00 bau=0E           # 8N1 x64
```

For instance, with DIP=4, `bau=0F` means 19200 bps and `bau=0E`
means 4800 bps. Change the remote terminal to match after changing the
guest format. Use the local console or a script if disconnecting the
interactive serial session is undesirable.

The driver accepts no/odd/even parity (00/20/60), 7/8 data bits and 1/2
stop bits; unsupported parity, absolute baud codes, and reserved bits
return E$IllArg. Old stock descriptors' 8N1/B9600 setting is normalized
on SS.Open for compatibility, not treated as a speed request.
SS.ComSt GetStat returns the current device-wide settings via caller Y,
as expected by SCF's SS.Opt and tmode (DSR absence in caller B bit 6).
Changing the options really programs the 8251A; no kernel/SCF or tmode
changes are needed. Ordinary option changes such as echo do not
reconfigure the UART if its communication settings are unchanged.
A new attachment establishes default mode; an explicit descriptor
format applies on first Open via the standard SCF call.

Reconfiguration is allowed only with TXEMPTY asserted, no unread UART
byte, and no sleeping reader/writer. E$DevBsy means retry after the device
is quiet. No transmit or completed software-buffered receive bytes are
discarded by SS.ComSt. Hardware RX in flight during a format transition
may be lost; stop the remote sender before a change. Gate updates use
the shared IRQ shadow and preserve PTM/FDD and other sources. SS.Break
and SS.HngUp remain legacy no-ops pending SERIAL-4.

## Regression test

With Python 3, C++17 compiler, lwasm and a local fm11-emulator checkout:

```sh
scripts/fm11/test-serial-rx.sh ../fm11-emulator
```

This assembles the actual driver for all four Level/CPU combinations
and executes its routines on the emulator's standalone 6x09 core with
mock F$IRQ, F$Send, F$Sleep and UART byte transfer/status; the emulator's
real 8251A control parser and clock mapping check the mode words. It exercises registration
failure, mask preservation, IRQ source discrimination, all 256 buffer
positions, wraparound, overflow, SS.Ready, corrupt-byte discard, wakeup
without data, IRQ before sleep, interrupt/abort characters, the Level 2
system-process check and Term/reinitialization. TX cases include immediate
write, busy transmitter/CTS wait, unrelated wake, simultaneous RX/TX,
control-character and external cancellation, sleep errors, stale TX gate
and gate cleanup on Term. SERIAL-3 covers all 24 supported formats,
eight external clock settings, SS.ComSt round-trip, legacy descriptor,
no-op updates, invalid requests, busy transitions and FIFO/IRQ mask preservation.

The mock scheduler test is not a substitute for booting the complete
kernel. Build and test 2D and 2HD for both levels and CPU variants:

```sh
for level in 1 2; do
    for cpu in 6809 6309; do
        scripts/fm11/build-images.sh "$level" "$cpu" all
    done
done
```

On fm11-emulator, open a /T1 shell using the PTY, enter commands,
test Ctrl-C or the descriptor's quit character during blocked input,
repeat opening and closing /T1, run a long listing at 9600/19200 bps,
check that Ctrl-C interrupts output, and run disk access while receiving
serial input. Try immediate (default) and clocked PTY; for 19200 bps
in x16 mode, use Communication SW4..8=4 (00100) with SERIAL-0.
For clocked bursts, exercise continuous reception within buffer
capacity without artificial delays between bytes; an overlong burst
can legitimately overflow. Real serial devices still require
matching host/terminal settings; no new physical hardware guarantee
is made here.
