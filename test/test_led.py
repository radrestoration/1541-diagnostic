#!/usr/bin/env python3
"""Verify LED payload timing and preservation of drive-control bits."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/led.bin'), 'rb').read()
for initial in (0x00, 0x07, 0x08, 0xef, 0xff):
    for irq_disabled in (0, 1):
        m = Machine()
        m.m[0x300:0x300 + len(payload)] = payload
        m.m[0x1c00] = initial
        m.i = irq_disabled
        writes = []

        def capture(addr, value):
            if addr == 0x1c00:
                writes.append((value, m.cycles))
            return value

        m.write_hook = capture
        m.call(0x300, max_cycles=6_500_000)
        assert [v for v, _ in writes] == [initial | 8, initial & 0xf7, initial | 8, initial]
        assert 1_950_000 < writes[1][1] - writes[0][1] < 2_000_000
        assert 1_950_000 < writes[2][1] - writes[1][1] < 2_000_000
        assert 1_950_000 < writes[3][1] - writes[2][1] < 2_000_000
        assert m.i == irq_disabled
        assert m.cycles < 6_500_000
print('PASS LED pulse, timing, port restoration and interrupt state')
