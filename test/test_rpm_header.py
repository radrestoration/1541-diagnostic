#!/usr/bin/env python3
"""Verify the drive-side GCR header matcher without a drive or VICE."""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/rpm_header.bin'), 'rb').read()
encode = (0x0a, 0x0b, 0x12, 0x13, 0x0e, 0x0f, 0x16, 0x17,
          0x09, 0x19, 0x1a, 0x1b, 0x0d, 0x1d, 0x1e, 0x15)


def gcr(values, padding=0):
    bits = 0
    for value in values:
        bits = bits << 5 | encode[value >> 4]
        bits = bits << 5 | encode[value & 15]
    return ((bits << 4) | padding).to_bytes(8, 'big')


def header(sector, track, id2, id1):
    return bytes((8, sector ^ track ^ id2 ^ id1, sector, track, id2, id1))


def run(raw, target):
    m = Machine()
    m.m[0x300:0x300 + len(payload)] = payload
    m.m[0x770:0x774] = bytes(target)
    m.m[0x780:0x788] = raw
    m.call(0x300, max_cycles=10_000)
    assert m.m[0x77f] == 0xa5
    assert m.m[0x780:0x788] == raw, 'input was modified'
    return m.m[0x78e], bytes(m.m[0x788:0x78e]), m.cycles


target = (0, 18, 0x49, 0x44)
expected = header(*target)
status, decoded, cycles = run(gcr(expected), target)
assert status == 0 and decoded == expected
assert cycles < 3000, cycles
for padding in range(16):
    assert run(gcr(expected, padding), target)[0] == 0

for index in range(4):
    different = list(target)
    different[index] ^= 1
    assert run(gcr(expected), different)[0] == 2
assert run(gcr(bytes((7,)) + expected[1:]), target)[0] == 2
corrupt = bytearray(expected)
corrupt[1] ^= 1
assert run(gcr(corrupt), target)[0] == 3

raw = int.from_bytes(gcr(expected), 'big')
invalid_symbols = sorted(set(range(32)) - set(encode))
for position in range(12):
    shift = 59 - 5 * position
    for invalid in invalid_symbols:
        broken = (raw & ~(31 << shift)) | (invalid << shift)
        assert run(broken.to_bytes(8, 'big'), target)[0] == 1, (position, invalid)

rng = random.Random(1541)
for _ in range(500):
    sector = rng.randrange(21)
    track = rng.randrange(1, 36)
    identity = (sector, track, rng.randrange(256), rng.randrange(256))
    expected = header(*identity)
    status, decoded, cycles = run(gcr(expected, rng.randrange(16)), identity)
    assert status == 0 and decoded == expected and cycles < 3000, identity

print('PASS GCR header identity, checksum, illegal symbols, padding and timing')
