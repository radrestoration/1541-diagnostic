#!/usr/bin/env python3
"""Verify RPM revolution tracking against timestamped standard-track headers."""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
rom = open(os.path.join(root, 'build/rpm_test.bin'), 'rb').read()
labels = {}
for line in open(os.path.join(root, 'build/rpm_test.lbl')):
    parts = line.split()
    if len(parts) == 3:
        labels[parts[2][1:]] = int(parts[1], 16)


class Tracker:
    def __init__(self, count):
        self.m = Machine()
        self.m.m[0x8000:0x8000 + len(rom)] = rom
        self.m.m[labels['rpm_rev_count']] = count
        self.call('rpm_rev_reset')

    def call(self, symbol):
        self.m.call(labels[symbol], max_cycles=self.m.cycles + 30_000)

    def feed(self, sector, time):
        addr = labels['rpm_rev_time']
        self.m.m[addr:addr + 3] = (time & 0xffffff).to_bytes(3, 'little')
        self.m.a = sector
        self.call('rpm_rev_feed')
        return self.m.a

    def speed(self, low, high):
        for name, value in (('rpm_low', low), ('rpm_high', high)):
            addr = labels[name]
            self.m.m[addr:addr + 2] = value.to_bytes(2, 'little')
        self.call('rpm_calculate')
        addr = labels['rpm_value']
        return (self.m.c, int.from_bytes(self.m.m[addr:addr + 4], 'little'),
                self.m.m[labels['rpm_class']])

    def period(self):
        addr = labels['rpm_period']
        return int.from_bytes(self.m.m[addr:addr + 3], 'little')


# Two complete revolutions, including the 24-bit timestamp rollover.
t = Tracker(19)
sequence = [0, 10, 1, 11, 2, 12, 3, 13, 4, 14, 5, 15, 6, 16, 7, 17, 8, 18, 9]
start = 0xff0000
for lap in range(2):
    for pos, sector in enumerate(sequence):
        event = t.feed(sector, start + lap * 200_000 + pos * 10_000)
        assert event == (1 if lap and pos == 0 else 0), (lap, pos, event)
        if event:
            assert t.period() == 200_000
            assert t.speed(2950, 3050) == (0, 3000, 1)
assert t.feed(0, start + 400_000) == 1
assert t.period() == 200_000

# Missing and duplicate sectors cannot produce a speed; the offending valid
# header is the anchor for the next attempt.
t = Tracker(19)
assert t.feed(0, 0) == 0
for sector in range(1, 18):
    assert t.feed(sector, sector * 10_000) == 0
assert t.feed(0, 200_000) == 2
assert t.feed(7, 210_000) == 0
assert t.feed(7, 220_000) == 3
for index, sector in enumerate(list(range(8, 19)) + list(range(0, 7))):
    assert t.feed(sector, 230_000 + index * 100) == 0
assert t.feed(7, 420_000) == 1
assert t.period() == 200_000

for count in (0, 22, 255):
    assert Tracker(count).feed(0, 0) == 4
t = Tracker(19)
assert t.feed(19, 0) == 4
assert t.feed(0, 100) == 0
assert t.feed(255, 101) == 4
assert t.feed(0, 102) == 0
for sector in range(1, 19):
    assert t.feed(sector, 102 + sector) == 0
assert t.feed(0, 102) == 5

# A full observed set can be assembled over multiple turns if different
# headers are missed. It remains a candidate; acquisition must reject this.
t = Tracker(3)
assert t.feed(0, 0) == 0
assert t.feed(1, 50_000) == 0
assert t.feed(2, 350_000) == 0
assert t.feed(0, 400_000) == 1
assert t.period() == 400_000
assert t.speed(2900, 3100) == (0, 1500, 0)

# All supported standard sector counts, shuffled layouts and RPM thresholds.
rng = random.Random(1541)
for count in (17, 18, 19, 21):
    for _ in range(30):
        order = list(range(count))
        rng.shuffle(order)
        period = rng.randrange(120_000, 400_000)
        start = rng.randrange(0x1000000)
        t = Tracker(count)
        for index, sector in enumerate(order):
            assert t.feed(sector, start + index * period // count) == 0
        assert t.feed(order[0], start + period) == 1
        assert t.period() == period
        actual = (600_000_000 + period // 2) // period
        assert t.speed(2900, 3100) == (
            0, actual, 0 if actual < 2900 else 2 if actual > 3100 else 1)

print('PASS revolution tracking, wrap, missed/duplicate sectors and RPM classification')
