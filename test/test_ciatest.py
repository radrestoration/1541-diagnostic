#!/usr/bin/env python3
"""Exercise active CIA timer payload using a cycle-driven CIA model."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/ciatest.bin'), 'rb').read()


def run(stuck=None, missing_flag=None, missing_irq=None, no_stop=None,
        uncleared_flag=None, missing_cascade=False, bad_mask=False, irq=0):
    m = Machine()
    m.m[0x300:0x300 + len(payload)] = payload
    m.i = irq
    latches = [0xffff, 0xffff]
    starts = [None, None]
    flags = 0
    mask = 0
    controls = [0, 0]
    writes = []
    reads = []

    def update():
        nonlocal flags
        for i in range(2):
            if starts[i] is not None and m.cycles - starts[i] > latches[i]:
                if missing_flag != i:
                    flags |= 1 << i
                if i == 0 and controls[1] & 0x41 == 0x41:
                    if not missing_cascade:
                        flags |= 2
                    controls[1] &= ~1
                starts[i] = None
                if no_stop != i:
                    controls[i] &= ~1

    def read(addr, value):
        nonlocal flags
        if 0x4000 <= addr <= 0x400f:
            reads.append(addr)
        update()
        if addr in (0x4004, 0x4006):
            i = (addr - 0x4004) // 2
            if stuck == i or starts[i] is None:
                return latches[i] & 0xff
            return (latches[i] - (m.cycles - starts[i])) & 0xff
        if addr == 0x400d:
            irq_status = ((flags & mask and not (missing_irq is not None and
                          flags & (1 << missing_irq))) or
                          (flags & 2 and mask == 0 and bad_mask))
            result = flags | (0x80 if irq_status else 0)
            flags &= (1 << uncleared_flag) if uncleared_flag is not None else 0
            return result
        if addr in (0x400e, 0x400f):
            return controls[addr - 0x400e]
        return value

    def write(addr, value):
        nonlocal mask
        if 0x4000 <= addr <= 0x400f:
            writes.append((addr, value))
            if addr in (0x4004, 0x4006):
                i = (addr - 0x4004) // 2
                latches[i] = (latches[i] & 0xff00) | value
            elif addr in (0x4005, 0x4007):
                i = (addr - 0x4005) // 2
                latches[i] = (latches[i] & 0xff) | (value << 8)
            elif addr in (0x400e, 0x400f):
                i = addr - 0x400e
                controls[i] = value & ~0x10
                starts[i] = m.cycles if value & 1 and not (i == 1 and value & 0x40) else None
            elif addr == 0x400d:
                if value & 0x80:
                    mask |= value & 0x7f
                else:
                    mask &= ~(value & 0x7f)
        return value

    m.read_hook = read
    m.write_hook = write
    m.call(0x300, max_cycles=30_000)
    assert m.i == irq and m.m[0x77f] == 0xa5
    assert all(addr in (0x4004, 0x4005, 0x4006, 0x4007, 0x400d, 0x400e, 0x400f)
               for addr, _ in writes)
    assert [value for addr, value in writes if addr == 0x400d] == [
        0x7f, 0x81, 1, 0x82, 2, 0x7f, 0x7f]
    assert writes[-3:] == [(0x400e, 0), (0x400f, 0), (0x400d, 0x7f)]
    assert mask == 0
    return tuple(m.m[0x780:0x782])


for irq in (0, 1):
    assert run(irq=irq) == (0, 0)
assert run(stuck=0) == (1, 0)
assert run(missing_flag=0) == (2, 0)
assert run(stuck=1) == (4, 0)
assert run(missing_flag=1) == (8, 0)
assert run(stuck=0, missing_flag=1) == (9, 0)
assert run(missing_irq=0) == (0, 1)
assert run(missing_irq=1) == (0, 2)
assert run(no_stop=0) == (0, 4)
assert run(no_stop=1) == (0, 8)
assert run(uncleared_flag=0) == (0, 16)
assert run(uncleared_flag=1) == (0, 32)
assert run(missing_cascade=True) == (0, 64)
assert run(bad_mask=True) == (0, 128)
print('PASS CIA timers, one-shot, cascade, IRQ status, mask, flag clearing and faults')
