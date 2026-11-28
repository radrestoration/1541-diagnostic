#!/usr/bin/env python3
"""Verify bounded drive-side mechanical exercises."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/mech.bin'), 'rb').read()
for action in range(3):
    for port in (0x00, 0x03, 0x54, 0xff):
        for irq in (0, 1):
            m = Machine()
            m.m[0x300:0x300 + len(payload)] = payload
            m.m[0x770] = action
            m.m[0x1c00] = port
            m.i = irq
            writes = []

            def capture(addr, value):
                if addr == 0x1c00:
                    writes.append((value, m.cycles))
                return value

            m.write_hook = capture
            m.call(0x300, max_cycles=1_000_000)
            base = port | 4
            if action == 2:
                expected = [base, port]
            else:
                phase = ((port & 3) + (3 if action == 0 else 1)) & 3
                expected = [base, (base & 0xfc) | phase, base, port]
                assert 250_000 < writes[2][1] - writes[1][1] < 270_000
            assert [v for v, _ in writes] == expected, (action, port, writes)
            assert 250_000 < writes[1][1] - writes[0][1] < 270_000
            assert m.m[0x77f] == 0xa5
            assert m.i == irq
            assert m.cycles < 1_000_000
print('PASS half-step reversal, motor pulse, port restoration and timing')
