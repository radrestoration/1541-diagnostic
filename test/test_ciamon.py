#!/usr/bin/env python3
"""Check passive CIA payload access, result layout, and timing."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/ciamon.bin'), 'rb').read()
for interrupt_state in (0, 1):
    m = Machine()
    m.m[0x300:0x300 + len(payload)] = payload
    m.i = interrupt_state
    reads = []
    writes = []
    values = {0x400e: [1, 1], 0x400f: [0, 0],
              0x4004: [0x34, 0x12], 0x4005: [0x12, 0x56],
              0x4006: [0x78, 0x78], 0x4007: [0x56, 0x56]}

    def read(addr, value):
        if 0x4000 <= addr <= 0x400f:
            reads.append((addr, m.cycles))
            return values[addr].pop(0)
        return value

    def write(addr, value):
        writes.append((addr, value))
        return value

    m.read_hook = read
    m.write_hook = write
    m.call(0x300, max_cycles=100_000)
    assert [a for a, _ in reads] == [0x400e, 0x400f, 0x4004, 0x4005, 0x4006,
                                      0x4007, 0x4004, 0x4005, 0x4006, 0x4007,
                                      0x400e, 0x400f]
    assert 30_000 < reads[6][1] - reads[2][1] < 32_000
    assert not any(0x4000 <= addr <= 0x400f for addr, _ in writes)
    assert m.m[0x77f] == 0xa5
    assert m.m[0x780:0x78c] == bytes((1, 0, 0x34, 0x12, 0x78, 0x56,
                                      0x12, 0x56, 0x78, 0x56, 1, 0))
    assert m.i == interrupt_state
print('PASS passive CIA access, sample layout, timing and interrupt preservation')
