#!/usr/bin/env python3
"""Run the format payload against a modelled rotating track (no emulator)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import mkgcr

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/format.bin'), 'rb').read()
PERIOD = {1: 26, 18: 28, 25: 30, 31: 32}        # cycles per byte
LENGTH = {1: 7692, 18: 7142, 25: 6666, 31: 6250}  # bytes per turn at 300 RPM
SECTORS = {1: 21, 18: 19, 25: 18, 31: 17}
OK, PROTECTED, NO_SYNC, NO_HEADER, BAD_HEADER, BAD_DATA = range(1, 7)
CODES = (10, 11, 18, 19, 14, 15, 22, 23, 9, 25, 26, 27, 13, 29, 30, 21)


def gcr(raw):
    bits = 0
    for byte in raw:
        bits = bits << 10 | CODES[byte >> 4] << 5 | CODES[byte & 15]
    return bits.to_bytes(len(raw) * 5 // 4, 'big')


def run(track, length=None, protected=False, damage=None, blank=False, move=0, port=0x04):
    zone = max(t for t in PERIOD if t <= track)
    length = length or LENGTH[zone]
    period = PERIOD[zone]
    m = Machine()
    m.m[0x300:0x300 + len(payload)] = payload
    m.m[0x770:0x774] = bytes((track, 0x49, 0x44, move))
    m.m[0x1c00] = port | (0 if protected else 0x10)
    m.m[0x1c0c] = 0xee                  # as DOS leaves it
    disk = bytearray([0x55] * length)
    state = {'slot': 0, 'run': 0, 'latch': 0, 'out': 0x55, 'wrote': False, 'next': None, 'missed': 0, 'stored': True, 'started': False, 'steps': 0}

    def writing():
        return m.m[0x1c0c] & 0xe0 == 0xc0

    def spin(machine):
        slot = machine.cycles // period
        while state['slot'] < slot:
            state['slot'] += 1
            pos = state['slot'] % length
            if writing():
                # a late byte repeats the last one: harmless in the $55 gap, and the
                # contents are compared below for everything else
                if state['started'] and not state['stored'] and state['out'] != 0x55:
                    state['missed'] += 1       # the CPU was too slow with a byte
                    state.setdefault('where', {}).setdefault(machine.pc, 0)
                    state['where'][machine.pc] += 1
                state['started'] = state['started'] or state['stored']
                state['stored'] = False
                disk[pos] = state['out']
                state['wrote'] = True
                machine.v = 1
            else:
                if state['wrote']:              # reading back: spoil the disk once
                    state['wrote'] = False
                    if damage:
                        damage(disk)
                    if blank:
                        disk[:] = bytes([0x55]) * length
                # sync drops as the next byte starts to arrive; the byte is
                # ready only when it has all been shifted in
                if state['next'] is not None:
                    state['latch'] = state['next']
                    machine.v = 1
                byte = disk[pos]
                state['run'] = state['run'] + 1 if byte == 0xff else 0
                state['next'] = None if state['run'] >= 2 else byte

    def read(addr, value):
        if addr == 0x1c00:
            return (value & 0x7f) | (0 if state['run'] >= 2 else 0x80)
        if addr == 0x1c01:
            return state['latch']
        return value

    def write(addr, value):
        if addr == 0x1c01:
            state['out'] = value
            state['stored'] = True
        if addr == 0x1c00:
            if (value ^ m.m[0x1c00]) & 3:
                state['steps'] += 1
            value = (value & 0x6f) | (m.m[0x1c00] & 0x10)
        return value

    m.step_hook = spin
    m.read_hook = read
    m.write_hook = write
    m.call(0x300, max_cycles=20_000_000)
    assert m.m[0x77f] == 0xa5
    assert m.m[0x1c0c] & 0xe0 == 0xe0 and m.m[0x1c03] == 0, 'left in write mode'
    assert state['missed'] == 0, ('bytes missed while writing', track, state['missed'], {hex(k): v for k, v in state.get('where', {}).items()})
    return m.m[0x780], m.m[0x781], disk, state['steps'], m


def sectors_on(disk):
    """(header, data block) as DOS would read them, going once round the track."""
    data = bytes(disk) + bytes(disk[:400])
    found = []
    for i in range(len(disk)):
        if data[i] == 0xff and data[i + 1] == 0x52:
            found.append((data[i + 1:i + 11], data[i + 25:i + 25 + 325]))
    return found


for track in (1, 18, 25, 31):
    status, count, disk, _, _ = run(track)
    assert (status, count) == (OK, SECTORS[track]), (track, status, count)
    pairs = sectors_on(disk)
    expect = {gcr((8, n ^ track ^ 0x44 ^ 0x49, n, track, 0x44, 0x49, 15, 15)): n
              for n in range(SECTORS[track])}
    assert sorted(h for h, _ in pairs) == sorted(expect), track
    empty, bam = mkgcr.sector_blocks()
    for header, block in pairs:
        want = bam if (track, expect[header]) == (18, 0) else empty
        assert block == want, (track, expect[header])
    # a drive 1.5% fast fits less on the track and must still pass
    assert run(track, length=LENGTH[track] * 985 // 1000)[0] == OK, track

assert run(18, protected=True)[0] == PROTECTED
assert not run(18, protected=True)[2].count(0xff)
assert run(18, blank=True)[0] == NO_SYNC
assert run(18, length=6600)[0] != OK            # last sector runs into the first


def spoil(sector, offset):
    """Damage the byte `offset` bytes into the given sector's header."""
    header = gcr((8, sector ^ 18 ^ 0x44 ^ 0x49, sector, 18, 0x44, 0x49, 15, 15))

    def damage(disk):
        disk[(bytes(disk + disk).index(header) + offset) % len(disk)] ^= 0x21
    return damage


# header 10, gap 9, sync 5, then the data block
assert run(18, damage=spoil(3, 24 + 200))[:2] == (BAD_DATA, 3)
assert run(18, damage=spoil(5, 4))[:2] == (BAD_HEADER, 5)

# head movement: a knock ends on phase 0 whatever phase it began on
for port in (0x04, 0x05, 0x06, 0x07):
    status, _, _, steps, m = run(1, move=0xff, port=port)
    assert status == OK and m.m[0x1c00] & 3 == 0 and steps == 88 + (port & 3), (port, steps)
assert run(18, move=34)[3] == 34
print('PASS format: layout, verify failures and head movement')
