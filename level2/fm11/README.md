# NitrOS-9 Level 2 for Fujitsu FM-11

This directory contains the FM-11-specific NitrOS-9 Level 2 port.

## Porting policy

The FM-11 port follows these rules:

1. Keep upstream/common sources unchanged whenever practical.  Common
   changes should be limited to generic fixes suitable for upstream, or
   small hooks that are strictly required by the FM-11 port.
2. Put substantially modified target-specific sources under
   `level2/fm11/`.
3. Do not share Level 1 and Level 2 implementation sources merely because
   the hardware is the same.  Existing upstream shared sources are the
   exception.

## DAT/MMR model

NitrOS-9 continues to use the normal Level 2 8 KiB DAT abstraction:

- 8 logical DAT blocks in a 64 KiB process address space
- 8 KiB per DAT block
- 16-byte DAT images (8 two-byte entries)
- up to 128 physical 8 KiB blocks in 1 MiB

The FM-11 MMR operates on 4 KiB pages.  One NitrOS-9 physical block P is
therefore represented by the consecutive FM-11 hardware pages:

    2*P, 2*P+1

Likewise each logical 8 KiB block occupies two consecutive MMR slots:

    OS block 0 -> slots 0,1
    OS block 1 -> slots 2,3
    ...
    OS block 7 -> slots E,F

This keeps the normal Level 2 memory-allocation and module-management
semantics at 8 KiB granularity.  FM-11-specific code is responsible for
expanding DAT entries into MMR page pairs.

The CPU-card fixed area at $FC00-$FFFF is visible independently of the MMR.
The kernel image therefore remains below $FC00.  The partial visibility of
logical block 7 is an FM-11-specific constraint and is handled separately
from the 8 KiB DAT abstraction.

## Installed RAM detection (128 KiB to 1 MiB)

FM-11 Level 2 probes installed RAM by mapping each 8 KiB OS physical
block into the temporary MMR page pair. Each probe now performs a
**two-pattern write/readback check (55h and AAh)** and verifies that
neither write has changed the physical block-0 sentinel. A failed
readback **or** a detected alias terminates the RAM scan. Both the
candidate byte and the block-0 sentinel are saved and restored on
every attempt, including alias termination. Block 0 is reserved
explicitly rather than as a side effect of alias detection.

The emulator accepts 128, 256, 384, 512, 640, 768, 896, and 1024 KiB,
corresponding to 16..128 OS blocks. The 8 KiB probe also recognizes
intermediate installed sizes (such as 192 KiB) if the hardware makes
these physically contiguous and visible through the MMR.

**Hardware caveat:** Open bus memory returning fixed zero or FFh is now
rejected. Certain unusual decoders may still appear writable even
without actual RAM, so validation with real FM-11 expansion hardware
remains necessary.

The FM-11-specific section of `level2/modules/kernel/krn.asm` now
marks absent blocks only within the original 64-block bitmap area
(`D.BlkMap + installed_blocks` through `D.BlkMap + $3F`) when RAM is
smaller than 512 KiB.  It leaves the bitmap base register X and B=0
for subsequent kernel initialization.  This avoids the old CoCo
marking loop, whose 8-bit subtraction wrapped for 384 KiB and wrote
through the system service dispatch table at $0300.

Run the source-level range regression with:

```sh
python3 scripts/fm11/test-l2-ram-map.py
python3 scripts/fm11/test-l2-ram-probe.py
```

To confirm the actual guest behavior, rebuild a Level 2 image and boot
it with `[memory] ram_kib = 384` in the FM-11 emulator configuration.
Also check 128, 256, 512, 640, 768, 896 and 1024 KiB with `mfree`.
The test script is a model, not a substitute for guest execution.

## Hardware bank cache

NitrOS-9 manages its normal 32 software tasks and DAT images.  The
FM-11 MMR provides 16 persistent hardware banks: bank 0 holds the
system map, and banks 1-15 cache user DAT images under tag control.
Selecting a resident task is a single `$FD90` selector write; a cache
miss loads the DAT image into the round-robin victim bank.  Tags live
in fixed CPU-card SRAM and start invalid, so a bank is never selected
before the task loader has programmed it.  `F$SetTsk`, `F$DelTsk` and
`F$RelTsk` invalidate the matching tag whenever an image can become
stale.  With more than 15 user tasks the cache simply evicts; the
software task limit is unchanged.

`scripts/fm11/test-l2-bank-cache.py` models the tag search, victim
rotation and invalidation policy.  It is a model, not a substitute
for guest execution.

Build and image-generation scripts are kept under `scripts/fm11/`.

The normal entry point is:

    scripts/fm11/build-images.sh 2 6809

Internal Level 2 build helpers are under `scripts/fm11/helper/`.  For
example, `scripts/fm11/helper/l2-build-core.sh all` builds the 6809 and
HD6309 bootstrap cores without constructing complete floppy images.

## Multiple MDC data drives

Level 2 RBSuper uses twelve drive-table slots, retaining the previous
floppy and HDD assignments. Slots 8..11 add the remaining floppy units.
Both low-level drivers and RBSuper must be assembled with the same DrvCount.
All nine geometry profiles for H0..H3 are available under /DD/SYS/MODULES.
When booting from a floppy, /H0 (M2233B) is resident by default,
matching Level 1. H1..H3 and alternative H0 geometries remain loadable
source modules; an alternative H0 geometry requires a bootfile with that
profile instead of the resident default.
When booting from HDD n, only /Hn (the boot model) is resident, together
with /DD. Other physical HDD names are available for manual loading. For example,
with an M2233B attached to physical HDD 1:

    load /dd/sys/modules/h1_m2233b_fm11
    dir /h1

Select the descriptor matching the actual attached disk. All four MDC units support data access and DIP-selected boot.

## DIP-selected boot drive

The IPL and Boot module decode active-low FD23 bits 0..1 for 2D, 2HD
and HDD boot. At kernel initialization the resident /DD descriptor is
bound to the actual boot device and its module CRC is regenerated.
Use the physical device names below; /D0..D3 aliases are not provided.

| RBSuper slot | Physical device |
|---|---|
| 0,1 | /MD0, /MD1 |
| 2,3 | /ND0, /ND1 |
| 4..7 | /H0..H3 |
| 8,9 | /MD2, /MD3 |
| 10,11 | /ND2, /ND3 |

All eight physical floppy descriptors are resident in OS9Boot on every medium. No load command is necessary.

Cobbler and OS9Gen use /DD/SYS/IPL and /DD/SYS/BOOT assets and modules
matching the running OS level and CPU build.
Do not change the boot DIP while the bootstrap is executing.
HDD bootfiles contain a model-specific H0 template, renamed to Hn and
bound to slot 4+n during kernel initialization. Both /DD and /Hn have
updated module CRCs. Cobbler omits source HDD descriptors and appends
exactly one H0 template: M2233B for floppy destinations, or the target
geometry for HDD destinations. OS9Gen uses the medium/model-specific
bootlists. Load the actual geometry for every
other HDD, independently of the boot model.

## System logical memory diagnostic

`SMap` is installed in `/DD/CMDS` on Level 2 floppy and HDD images for both CPUs.
It reads the system page map via `F$CpyMem`, without modifying kernel memory.
Each character is a 256-byte page: `_` free, `U` occupied (including reserved
RAM), `.` not RAM. The summary shows decimal page counts and hexadecimal byte
counts, including the largest contiguous free run. The eight raw system DAT
entries follow in logical-slot order. The snapshot includes resources used by
SMap itself; page map and DAT are separate reads, not an atomic snapshot.

## Kernel and IOMan assembly listings

After building a Level 2 image, run from the repository root:

    scripts/fm11/build-listings.sh 6809

Use `6309` or `all` for other CPU selections. For an HDD image build,
pass `hdd` as the second argument (the default is `floppy`). The listings
`krn.lst`, `krnp2.lst` and `ioman.lst` are written to the corresponding
`level2/fm11/build-core-<CPU>/` directory. The normal build flags are reused;
each temporary reassembled module must match the existing binary byte for
byte before its listing is published. Use the same source revision and
NOS9VER/NOS9MAJ/NOS9MIN settings as the original image build. No existing
binary or disk image is modified. Listings report assembly addresses/offsets,
not necessarily the runtime logical address of a relocated module.
