#!/usr/bin/env python3
"""Exercise the cartridge's revolution-period conversion and limit checks."""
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


def calculate(period, low, high):
    m = Machine()
    m.m[0x8000:0x8000 + len(rom)] = rom
    for name, value, size in (('rpm_period', period, 3), ('rpm_low', low, 2),
                              ('rpm_high', high, 2)):
        addr = labels[name]
        m.m[addr:addr + size] = value.to_bytes(size, 'little')
    m.call(labels['rpm_calculate'], max_cycles=30_000)
    addr = labels['rpm_value']
    return m.c, int.from_bytes(m.m[addr:addr + 4], 'little'), m.m[labels['rpm_class']]


assert calculate(0, 2900, 3100)[0] == 1
assert calculate(200_000, 3100, 2900)[0] == 1

periods = [1, 2, 3, 10, 100, 9_155, 190_000, 193_548, 199_933,
           200_000, 200_067, 206_897, 210_000, 0xffff, 0x10000,
           0xfffffe, 0xffffff]
random_generator = random.Random(1541)
periods.extend(random_generator.randrange(1, 0x1000000) for _ in range(300))
for period in periods:
    quotient, remainder = divmod(600_000_000, period)
    expected = quotient + (2 * remainder >= period)
    for low, high in ((2900, 3100), (0, 65535),
                      (min(expected, 65535), min(expected, 65535))):
        carry, value, classification = calculate(period, low, high)
        assert carry == 0 and value == expected, (period, value, expected)
        expected_class = 0 if expected < low else 2 if expected > high else 1
        assert classification == expected_class, (period, low, high, classification)

assert calculate(200_000, 3000, 3000)[1:] == (3000, 1)
assert calculate(200_000, 3001, 3100)[1:] == (3000, 0)
assert calculate(200_000, 2900, 2999)[1:] == (3000, 2)
print('PASS RPM conversion, rounding, 24-bit periods, invalid inputs and limits')
