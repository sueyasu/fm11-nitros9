#!/usr/bin/env python3
"""Model the FM-11 F$SRqMem page eligibility and descending run search."""
FREE = 0x33FF
RAM = 1

def search(pages, dat, physical, count):
    run = 0
    for page in range(0xFE, 0x1F, -1):
        block = dat[page // 32]
        if pages[page] or (block != FREE and physical[block] != RAM):
            run = 0
            continue
        run += 1
        if run == count:
            return page * 256
    return None

# Exact page/DAT layout from the ED68 failure.
pages = [1]*32 + [0]*65 + [1]*158 + [0x80]
dat = [0, FREE, 9, 1, 2, 3, 4, 7]
physical = [1]*8 + [3, 3] + [1]*3 + [0]*115
assert len(pages) == 256
assert search(pages, dat, physical, 2) == 0x3E00
assert search(pages, dat, physical, 32) == 0x2000
assert search(pages, dat, physical, 33) is None
# Unlinking removes the DAT mapping, making the old run usable.
dat[2] = FREE
assert search(pages, dat, physical, 2) == 0x5F00
assert search(pages, dat, physical, 65) == 0x2000
# Normal mapped RAM and unmapped slots may form one contiguous run.
dat[2] = 9
physical[9] = RAM
assert search(pages, dat, physical, 2) == 0x5F00
# Every incompatible marker is rejected, not just ModBlock.
for marker in (0, 2, 3, 4, 0x80):
    physical[9] = marker
    assert search(pages, dat, physical, 2) == 0x3E00
# No changes to the page map are required.
assert pages[0x20:0x61] == [0]*65
print("FM-11 F$SRqMem eligibility model: PASS")
