# FM-11 USART0 interrupt-driven receive (SERIAL-1)

Level 1 and Level 2 use one fm11serial implementation
(`level1/modules/fm11serialbody.asm`). The driver retains REL's existing
8251A x16, 8N1 initialization and existing TXRDY spin/yield policy.
SERIAL-2 will change transmit; SERIAL-3 will handle communication settings;
SERIAL-4 will extend error handling. The corrected external clock is
provided by fm11-emulator SERIAL-0.

## Receive and IRQ ownership

- FD02 bit 2 (04h) enables RXRDY; FD03 bit 7 (80h) is the shared
  USART IRQ indication. FD07 bit 1 (02h) identifies RXRDY.
- Init registers a poll entry before enabling reception. Registration failure
  is an explicit OS-9 error rather than an unannounced polling fallback.
- IRQ mask updates use the kernel RAM shadow at 001Ch under IntMasks.
  Both clock drivers preserve already-enabled gates on first F$STime;
  Level 1 KRN / Level 2 REL clear the shadow at cold boot.
- The IRQ service only claims enabled RXRDY, reads FD06 to acknowledge,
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
- SCF serializes access to the device. When a reader is waiting, the
  configured nonzero V.INTR/V.QUIT bytes send S$Intrpt/S$Abort instead
  of being queued a second time. Elsewhere bytes remain data, as in
  the previous receive driver. A pending process signal or condemnation
  also exits Read, with the waiter cleared on every sleep return.
  No attempt is made to signal a stale last-used process ID.
- Level 2's kernel system process cannot call F$Sleep meaningfully;
  if its buffer is empty, Read returns E$NotRdy instead of spinning.
- Term closes only the RX gate, clears the waiter and unregisters the
  poll entry before IOMAN frees the static storage. It leaves USART
  mode and TX state unchanged. Reinitialization starts with an empty FIFO.

## Regression test

With Python 3, C++17 compiler, lwasm and a local fm11-emulator checkout:

```sh
scripts/fm11/test-serial-rx.sh ../fm11-emulator
```

This assembles the actual driver for all four Level/CPU combinations
and executes its routines on the emulator's standalone 6x09 core with
mock F$IRQ, F$Send, F$Sleep and UART services. It exercises registration
failure, mask preservation, IRQ source discrimination, all 256 buffer
positions, wraparound, overflow, SS.Ready, corrupt-byte discard, wakeup
without data, IRQ before sleep, interrupt/abort characters, the Level 2
system-process check and Term/reinitialization.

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
repeat opening and closing /T1, and run disk access while receiving
serial input. Try immediate (default) and clocked PTY; for 19200 bps
in x16 mode, use Communication SW4..8=4 (00100) with SERIAL-0.
For clocked bursts, exercise continuous reception within buffer
capacity without artificial delays between bytes; an overlong burst
can legitimately overflow. Real serial devices still require
matching host/terminal settings; no new physical hardware guarantee
is made here.
