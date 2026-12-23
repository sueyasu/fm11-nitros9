#!/usr/bin/env python3
"""Model the FM-11 Level 2 hardware bank cache (MMR-1).

Banks 1-15 cache user DAT images.  A tag byte holds the software task
number times two; zero is invalid.  Selection searches the tags and
only loads on a miss, evicting round-robin.  F$SetTsk/F$DelTsk/
F$RelTsk invalidate the matching tag.
"""

BANKS = 15


class BankCache:
    def __init__(self):
        self.tags = [0] * BANKS
        self.victim = 0  # next bank index to evict; bank = index + 1
        self.loads = 0

    def select(self, task):
        """Return the resident bank for a software task, loading on miss."""
        tag = task * 2
        assert tag != 0, "system task 0 is never cached"
        for index, resident in enumerate(self.tags):
            if resident == tag:
                return index + 1
        index = self.victim
        self.tags[index] = tag
        self.victim = (index + 1) % BANKS
        self.loads += 1
        return index + 1

    def invalidate(self, task):
        tag = task * 2
        if tag == 0:
            return
        self.tags = [0 if resident == tag else resident
                     for resident in self.tags]


# Cold cache: first selections fill banks 1..15 in order, one load each.
cache = BankCache()
for task in range(2, 17):
    assert cache.select(task) == task - 1
assert cache.loads == 15
assert cache.victim == 0

# Resident tasks hit without reloading, in any order.
for task in (16, 2, 9, 16, 2):
    cache.select(task)
assert cache.loads == 15

# The 16th distinct task evicts the round-robin victim (bank 1, task 2).
assert cache.select(17) == 1
assert cache.loads == 16
# Task 2 was evicted, so reselecting it loads again into bank 2,
# evicting task 3.
assert cache.select(2) == 2
assert cache.loads == 17
assert cache.select(4) == 3  # task 4 still resident
assert cache.loads == 17

# Invalidation (image change / teardown) forces exactly one reload and
# does not disturb other residents or the victim rotation.
victim_before = cache.victim
cache.invalidate(4)
assert cache.select(4) == victim_before + 1
assert cache.loads == 18
assert cache.select(5) == 4
assert cache.loads == 18

# Invalidating a non-resident or system task is a no-op.
cache.invalidate(31)
cache.invalidate(0)
assert cache.select(5) == 4
assert cache.loads == 18

# A reused software task number never hits the previous owner's bank:
# teardown invalidates before the number can be reallocated, so the
# next selection loads even if it lands in the same bank by rotation.
cache.invalidate(5)
cache.select(5)
assert cache.loads == 19

# GrfDrv software task 1 is an ordinary cache citizen (tag 2).
assert BankCache().select(1) == 1

print("FM-11 L2 bank cache model: PASS")
