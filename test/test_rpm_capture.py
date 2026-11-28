#!/usr/bin/env python3
"""Exercise GCR capture against simulated VIA sync and byte-ready signals."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/rpm_capture.bin'), 'rb').read()
codes = (10, 11, 18, 19, 14, 15, 22, 23, 9, 25, 26, 27, 13, 29, 30, 21)


def encode(data):
    bits = 0
    for byte in data:
        bits = bits << 5 | codes[byte >> 4]
        bits = bits << 5 | codes[byte & 15]
    return (bits << 4).to_bytes(8, 'big')


class DriveSignals:
    def __init__(self, m, raw, start, end, period, stuck=None, produce=True):
        self.m = m
        self.raw = raw
        self.start = start
        self.end = end
        self.period = period
        self.stuck = stuck
        self.produce = produce
        self.next_byte = 0
        self.ready = False
        self.latch = 0
        self.missed = 0
        self.writes = []

    def read(self, addr, value):
        if self.produce:
            while self.next_byte < 8 and self.m.cycles >= self.end + (self.next_byte + 1) * self.period:
                if self.ready:
                    self.missed += 1
                self.ready = True
                self.latch = self.raw[self.next_byte]
                self.next_byte += 1
        if addr == 0x1c00:
            active = self.stuck == 'low' or (
                self.stuck is None and self.start <= self.m.cycles < self.end)
            return 0 if active else 0x80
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


def capture(raw, period=28, offset=0, stuck=None, produce=True, stale=False):
    m = Machine()
    m.m[0x300:0x300 + len(payload)] = payload
    m.m[0x770:0x774] = bytes((0, 18, 0x49, 0x44))
    signals = DriveSignals(m, raw, 1000 + offset, 1200 + offset,
                           period, stuck=stuck, produce=produce)
    signals.ready = stale
    signals.latch = 0xff
    m.read_hook = signals.read
    m.write_hook = signals.write
    m.call(0x300, max_cycles=2_000_000)
    assert m.m[0x77f] == 0xa5
    assert not signals.writes, signals.writes
    return m, signals


raw = encode(bytes((8, 0 ^ 18 ^ 0x49 ^ 0x44, 0, 18, 0x49, 0x44)))
for period in (28, 30, 32):
    for offset in range(32):
        m, signals = capture(raw, period, offset)
        assert m.m[0x78f] == 0, (period, offset, m.m[0x78f])
        assert m.m[0x78e] == 0, (period, offset, m.m[0x78e])
        assert m.m[0x780:0x788] == raw
        assert signals.missed == 0, (period, offset, signals.missed)

m, signals = capture(raw, stale=True)
assert m.m[0x78f] == 0 and m.m[0x78e] == 0 and signals.missed == 0
for stuck in ('high', 'low'):
    m, _ = capture(raw, stuck=stuck, produce=False)
    assert m.m[0x78f] == 1
m, _ = capture(raw, produce=False)
assert m.m[0x78f] == 2
bad = bytearray(raw)
bad[0] = 0
m, _ = capture(bad)
assert m.m[0x78f] == 0 and m.m[0x78e] == 1
print('PASS bounded read-only sync/byte capture, header match and timeouts')
