#!/usr/bin/env python3
"""Exercise alignment payload with synthetic sync and byte-ready signals."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/align.bin'), 'rb').read()
codes = (10, 11, 18, 19, 14, 15, 22, 23, 9, 25, 26, 27, 13, 29, 30, 21)


def header(track=18, sector=0, id2=0x49, id1=0x44, block=8):
    bits = 0
    for byte in (block, sector ^ track ^ id2 ^ id1, sector, track, id2, id1):
        bits = bits << 5 | codes[byte >> 4]
        bits = bits << 5 | codes[byte & 15]
    return (bits << 4).to_bytes(8, 'big')


def run(port, irq, mode, period=32, offset=0, move=0):
    m = Machine()
    m.m[0x400:0x400 + len(payload)] = payload
    m.m[0x770:0x774] = bytes((19, 18, 0x49, 0x44))
    m.m[0x78f] = move
    m.m[0x1c00] = port
    m.m[0x1c0c] = 0xa2
    m.i = irq
    writes = []
    pcr_writes = []
    ready = False
    last = (-1, -1)
    latch = 0
    if mode == 'wrong':
        raw = header(17)
    elif mode == 'wrong-id':
        raw = header(id1=0x45)
    elif mode == 'invalid-track':
        raw = header(track=36)
    elif mode == 'invalid-sector':
        raw = header(sector=21)
    else:
        raw = header()

    def signal(machine):
        nonlocal ready, last, latch
        slot, phase = divmod(m.cycles, 10_000)
        no_sync = mode == 'no-sync' or (mode == 'out-no-sync'
                                         and m.m[0x1c00] & 3 == ((port + move + 1) & 3))
        if not no_sync and mode != 'no-byte' and phase >= 400 + period + offset:
            index = min((phase - 400 - period - offset) // period, 7)
            if (slot, index) > last:
                ready = True
                machine.v = 1
                latch = (header(block=7) if mode == 'alternating' and slot % 2 else raw)[index]
                last = (slot, index)

    def read(addr, value):
        nonlocal ready
        phase = m.cycles % 10_000
        no_sync = mode == 'no-sync' or (mode == 'out-no-sync'
                                         and m.m[0x1c00] & 3 == ((port + move + 1) & 3))
        if addr == 0x1c00:
            sync = not no_sync and 200 <= phase < 400
            return (value & 0x7f) | (0 if sync else 0x80)
        if addr == 0x1c0d:
            return 2 if ready else 0
        if addr == 0x1c01:
            ready = False
            return latch
        return value

    def write(addr, value):
        if addr == 0x1c00:
            writes.append(value & 0x7f)         # bit 7 is the SYNC input
        elif addr == 0x1c0c:
            pcr_writes.append(value)
        elif 0x1800 <= addr <= 0x1fff:
            raise AssertionError(('unexpected register write', addr, value))
        return value

    m.read_hook = read
    m.write_hook = write
    m.step_hook = signal
    m.call(0x400, max_cycles=5_000_000)
    assert m.i == irq and m.m[0x77f] == 0xa5
    assert m.m[0x1c0c] == 0xa2
    assert pcr_writes == [0xae, 0xa2], pcr_writes
    first = (port & 0x1f) | 0x44                 # zone for track 18, motor on
    assert writes[0] == first, writes
    steps = move & 0x7f
    delta = -1 if move & 0x80 else 1
    moved = [(first & 0xfc) | ((first + delta * n) & 3) for n in range(1, steps + 1)]
    base = moved[-1] if moved else first
    inward = (base & 0xfc) | ((base + 1) & 3)
    assert writes == [first] + moved + [inward, base], writes
    result = m.m[0x790:0x79d]
    if mode == 'wrong':
        assert result[9] == 17
    elif mode == 'wrong-id':
        assert result[9] == 18             # reported, though not counted
    elif mode in ('valid', 'out-no-sync', 'alternating'):
        assert result[9] == 18
    else:
        assert result[9] == 0
    return result[:9], result[10:13]


for port in (0x00, 0x03, 0x54, 0xff):
    for irq in (0, 1):
        assert run(port, irq, 'valid') == (
            bytes((16, 0, 16, 0, 0, 0, 16, 0, 16)), bytes((16, 0, 16)))
for period in (26, 28, 30, 32):
    for offset in range(0, period, 4):
        assert run(0x54, 0, 'valid', period, offset) == (
            bytes((16, 0, 16, 0, 0, 0, 16, 0, 16)), bytes((16, 0, 16)))
for mode, expected, candidates in (
    ('wrong', bytes((0, 0, 16, 0, 0, 0, 16, 0, 16)), bytes((16, 0, 16))),
    ('wrong-id', bytes((0, 0, 0, 0, 0, 0, 16, 0, 16)), bytes((16, 0, 16))),
    ('invalid-track', bytes((0, 0, 0, 0, 0, 0, 16, 0, 16)), bytes((16, 0, 16))),
    ('invalid-sector', bytes((0, 0, 0, 0, 0, 0, 16, 0, 16)), bytes((16, 0, 16))),
    ('no-sync', bytes((0, 0, 0, 1, 0, 1, 1, 0, 1)), bytes((0, 0, 0))),
    ('no-byte', bytes((0, 0, 0, 2, 0, 2, 1, 0, 1)), bytes((0, 0, 0))),
    ('out-no-sync', bytes((16, 0, 0, 0, 0, 1, 16, 0, 1)), bytes((16, 0, 0))),
):
    assert run(0x54, 0, mode) == (expected, candidates)
for move in (1, 2, 34, 0x82, 0xa2):                # in and out, up to 17 tracks
    assert run(0x54, 0, 'valid', move=move)[0][0] == 16
run(0x00, 0, 'valid', move=2)                      # motor was off: spins up first
observed, candidates = run(0x54, 0, 'alternating')
assert all(0 < n < 16 for n in (candidates[0], candidates[2])), candidates
assert (observed[0], observed[2]) == (candidates[0], candidates[2]), (observed, candidates)


def worst_case_capture_time():
    m = Machine()
    m.m[0x400:0x400 + len(payload)] = payload
    m.m[0x770:0x774] = bytes((19, 18, 0x49, 0x44))
    m.m[0x1c00] = 0x54
    bit_sites = [0x403 + i for i in range(len(payload))
                 if payload[i:i + 3] == bytes((0x2c, 0x00, 0x1c))]
    assert len(bit_sites) == 3
    port_reads = [0x403 + i for i in range(len(payload))
                  if payload[i:i + 3] == bytes((0xad, 0x01, 0x1c))]
    assert len(port_reads) == 9
    polls = {site: 0 for site in bit_sites}
    ready_polls = 0
    byte_index = 0
    raw = header()

    def read(addr, value):
        nonlocal byte_index
        if addr == 0x1c00 and m.pc in polls:
            site = m.pc
            polls[site] += 1
            last = polls[site] == 4095
            if last:
                polls[site] = 0
            high = last if site != bit_sites[1] else not last
            return (value & 0x7f) | (0x80 if high else 0)
        if addr == 0x1c01:
            if m.pc == port_reads[0]:
                byte_index = 0
                return 0
            result = raw[byte_index]
            byte_index += 1
            return result
        return value

    m.read_hook = read
    def signal(machine):
        nonlocal ready_polls
        if machine.m[machine.pc] == 0x70:
            ready_polls += 1
            if ready_polls == 32:
                ready_polls = 0
                machine.v = 1

    m.step_hook = signal
    m.call(0x400, max_cycles=9_000_000)
    assert m.m[0x77f] == 0xa5
    assert m.m[0x790:0x799] == bytes((16, 0, 16, 0, 0, 0, 16, 0, 16))
    assert m.cycles < 9_000_000, m.cycles


worst_case_capture_time()
print('PASS alignment sampling, bounded timeouts and phase restoration')
