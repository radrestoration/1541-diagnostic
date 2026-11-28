#!/usr/bin/env python3
"""Exercise bounded multi-header acquisition with synthetic drive signals."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/rpm_sequence.bin'), 'rb').read()
codes = (10, 11, 18, 19, 14, 15, 22, 23, 9, 25, 26, 27, 13, 29, 30, 21)


def encode(sector, track=18, id2=0x49, id1=0x44, block=8, corrupt=False):
    checksum = sector ^ track ^ id2 ^ id1 ^ int(corrupt)
    bits = 0
    for byte in (block, checksum, sector, track, id2, id1):
        bits = bits << 5 | codes[byte >> 4]
        bits = bits << 5 | codes[byte & 15]
    return (bits << 4).to_bytes(8, 'big')


class Signals:
    def __init__(self, m, blocks, no_sync=False, no_bytes=False, stop_after=None):
        self.m = m
        self.blocks = blocks
        self.no_sync = no_sync
        self.no_bytes = no_bytes
        self.stop_after = stop_after
        self.last = (-1, -1)
        self.ready = False
        self.latch = 0
        self.writes = []

    def read(self, addr, value):
        cycle = self.m.cycles
        slot, phase = divmod(cycle, 10_000)
        active = not self.no_sync and (self.stop_after is None or slot < self.stop_after)
        if active and not self.no_bytes and phase >= 432:
            index = min((phase - 432) // 32, 7)
            if (slot, index) > self.last:
                self.ready = True
                self.latch = self.blocks[slot % len(self.blocks)][index]
                self.last = (slot, index)
        if addr == 0x1c00:
            return 0 if active and 200 <= phase < 400 else 0x80
        if addr == 0x1c0d:
            return 2 if self.ready else 0
        if addr == 0x1c01:
            self.ready = False
            return self.latch
        return value

    def write(self, addr, value):
        if 0x1800 <= addr <= 0x1fff:
            self.writes.append((addr, value))
        return value


def run(blocks, count=19, no_sync=False, no_bytes=False, interrupt=0, stop_after=None):
    m = Machine()
    m.m[0x300:0x300 + len(payload)] = payload
    m.m[0x770:0x774] = bytes((count, 18, 0x49, 0x44))
    m.i = interrupt
    signals = Signals(m, blocks, no_sync, no_bytes, stop_after)
    m.read_hook = signals.read
    m.write_hook = signals.write
    m.call(0x300, max_cycles=3_000_000)
    assert m.m[0x77f] == 0xa5
    assert m.i == interrupt
    assert not signals.writes, signals.writes
    return m


for count in (17, 18, 19, 21):
    for interrupt in (0, 1):
        m = run([encode(i) for i in range(count)], count=count, interrupt=interrupt)
        assert m.m[0x780:0x784] == bytes((32, 0, 0, 0))
        sectors = m.m[0x790:0x7b0]
        assert all(sectors[i] == (sectors[0] + i) % count for i in range(32)), sectors

blocks = [encode(0), encode(1, block=7), encode(2, corrupt=True),
          encode(3, track=17), encode(19), encode(4)]
m = run(blocks)
assert m.m[0x780:0x784] == bytes((32, 0, 48, 16)), m.m[0x780:0x784]
assert set(m.m[0x790:0x7b0]) == {0, 4}

for count in (0, 22, 255):
    m = run([encode(0)], count=count)
    assert m.m[0x780:0x784] == bytes((0, 4, 0, 0))
m = run([encode(0)], no_sync=True)
assert m.m[0x780:0x784] == bytes((0, 1, 0, 0))
m = run([encode(0)], no_bytes=True)
assert m.m[0x780:0x784] == bytes((0, 2, 0, 0))
m = run([encode(0), encode(1)], stop_after=3)
assert m.m[0x780:0x784] == bytes((3, 1, 0, 0))
assert m.m[0x790:0x793] == bytes((0, 1, 0))
m = run([encode(0, corrupt=True)])
assert m.m[0x780:0x784] == bytes((0, 3, 96, 0))
print('PASS bounded multi-header acquisition, filtering and timeout paths')
