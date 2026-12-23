#!/usr/bin/env python3
"""Contract test for the llfm11hd MDC result IRQ gate (HDD-2 fix).

Two latent defects are pinned here for both levels:

1. The IRQ handler must not drain or claim a result when no waiter
   is armed (V.IRQActive=0) or the result was already collected:
   polling contexts (Level 2 system process, IRQ fallback, asset
   writes) own their result.  Inactive means carry set, no drain,
   matching the FDD FdcIRQService rule.
2. The FDC2 bit 7 IRQ gate follows arm/disarm: SelectDrive opens it
   only while armed, MdcArmWait opens it after registration, and
   disarm (collect/abort/timeout/ll_term) closes it via the
   V.Select shadow, preserving drive/DMA/bit2 selection.
"""

import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCES = (
    ROOT / "level1/fm11/modules/llfm11hd.asm",
    ROOT / "level2/fm11/modules/llfm11hd.asm",
)


def routine(src, label, end_label=None):
    """Return source from label up to end_label (or the next label)."""
    start = src.index(f"\n{label}")
    rest = src[start + 1:]
    if end_label:
        return rest[: rest.index(f"\n{end_label}")]
    end = re.search(r"\n(?=[A-Za-z][\w]*\s)", rest[1:])
    return rest[: end.start() + 1] if end else rest


for path in SOURCES:
    src = path.read_text()
    tag = str(path.relative_to(ROOT))

    # Defect 1: no stale drain anywhere; handler passes when inactive.
    assert "MdcIRQStale" not in src, f"{tag}: stale drain remains"
    handler = routine(src, "MdcIRQService", "MdcIRQOther")
    head = handler.split("MdcIRQCollect")[0]
    assert "tst       V.IRQActive,u" in head, tag
    assert "tst       V.IRQDone,u" in head, tag
    assert head.count("beq       MdcIRQOther") == 2, tag
    assert "bne       MdcIRQOther" in head, tag
    assert "FM11_MDC_DATA" not in head, f"{tag}: handler drains inactive"
    assert "MdcIRQOther         orcc      #Carry" in src, tag
    # Gate closes in the handler before the wake.
    wake = handler.split("\nMdcIRQWake")[1]
    assert wake.index("lbsr      MdcGateClose") < wake.index("F$Send"), tag

    # Defect 2: gate bit only from arm state, never unconditional $84.
    assert "+$84" not in src, f"{tag}: unconditional gate remains"
    select = routine(src, "SelectDrive", "BadUnit")
    assert "ora       #MDCDMA2Select+MDCSelectBit2" in select, tag
    assert select.index("tst       V.IRQActive,u") < select.index(
        "ora       #MDCIRQGate"), tag
    assert "sta       V.Select,u" in select, tag

    arm = routine(src, "MdcArmWait", "MdcArmDone")
    # Polling decision closes any stale gate; opening happens only in
    # the armed tail, after registration has succeeded.
    assert "lbsr      MdcGateClose" in arm.split("\nMdcArmSet")[0], tag
    armed = arm.split("\nMdcArmSet")[1]
    assert "ora       #MDCIRQGate" in armed, tag
    assert "sta       >FM11_MDC_SELECT" in armed, tag

    # Every WaitResult exit and ll_term disarm (which closes the gate).
    assert src.count("lbsr      MdcDisarm") == 4, tag
    disarm = routine(src, "MdcDisarm")
    assert "clr       V.IRQActive,u" in disarm, tag
    assert "bra       MdcGateClose" in disarm, tag
    close = routine(src, "MdcGateClose")
    assert "anda      #^MDCIRQGate" in close, tag
    # No FDC2 write when the shadow already shows the gate closed.
    assert close.index("bita      #MDCIRQGate") < close.index(
        "sta       >FM11_MDC_SELECT"), tag

    # Shadow starts cleared so a pre-SelectDrive ll_term writes nothing.
    init = routine(src, "ll_init")
    assert "clr       V.Select,u" in init, tag

print("PASS: hdd irq gate contract (level1, level2)")
