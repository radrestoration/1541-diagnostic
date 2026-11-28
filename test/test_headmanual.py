#!/usr/bin/env python3
"""Verify persistent half-step sequencing and DOS recalibration."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/manualstep.bin'), 'rb').read()
rom = open(os.path.join(root, 'build/diag.bin'), 'rb').read()
overlay = open(os.path.join(root, 'build/fileoverlay.bin'), 'rb').read()
labels = {}
for line in open(os.path.join(root, 'build/diag.lbl')):
    parts = line.split()
    if len(parts) == 3:
        labels[parts[2][1:]] = int(parts[1], 16)

for action in (0, 1, 2, 3):
    for port in (0, 3, 0x54, 0xff):
        for irq in (0, 1):
            m = Machine()
            m.m[0x300:0x300 + len(payload)] = payload
            m.m[0x770] = action
            m.m[0x1c00] = port
            m.i = irq
            writes = []

            def capture(addr, value):
                if addr == 0x1c00:
                    writes.append(value)
                elif 0x1800 <= addr <= 0x1fff:
                    raise AssertionError((addr, value))
                return value

            m.write_hook = capture
            m.call(0x300, max_cycles=30_000)
            if action < 2:
                expected = (port & 0xfc) | 4 | (((port & 3) + (1 if action else 3)) & 3)
            else:
                expected = port | 4 if action == 2 else port & 0xfb
            assert writes == [expected]
            assert m.i == irq and m.m[0x77f] == 0xa5


def screen(m):
    rows = []
    for row in range(25):
        text = ''
        for b in m.m[0x400 + row * 40:0x400 + (row + 1) * 40]:
            c = b & 0x7f
            text += '@' if c == 0 else chr(0x60 + c) if 1 <= c <= 26 else chr(c) if 32 <= c < 0x60 else '?'
        rows.append(text.rstrip())
    return rows


def run(keys, failure=None, allocated=0, seek_result=1, home_result=1):
    m = Machine()
    m.m[0x8000:0xc000] = rom
    m.m[0x1000:0x1000 + len(overlay)] = overlay
    m.call(labels['vid_init'])
    m.m[labels['found']] = 3
    m.m[labels['drv_dev']] = 8
    m.pc = labels['head_manual']
    m.push(0x1f)
    m.push(0xff)
    drive = bytearray(0x800)
    drive[0x770:0x780] = bytes(range(16))
    calls = []
    keys = list(keys)
    steps = 0
    port = 0x54
    while m.pc != 0x2000:
        if m.pc == labels['key_wait']:
            assert keys, (calls, screen(m))
            m.a = keys.pop(0)
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_open15']:
            calls.append(('open',))
            m.c = int(failure == 'open')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_read']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            calls.append(('read', addr, m.a))
            if addr == 0x24f:
                m.m[labels['drv_buf']] = allocated
            else:
                assert (addr, m.a) == (0x770, 16)
                m.m[labels['drv_buf']:labels['drv_buf'] + 16] = drive[addr:addr + 16]
            m.c = int(failure == ('allocation' if addr == 0x24f else 'save'))
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_write']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            src = m.m[labels['drv_src']] | m.m[labels['drv_src'] + 1] << 8
            count = m.m[labels['drv_len']] | m.m[labels['drv_len'] + 1] << 8
            data = bytes(m.m[src:src + count])
            calls.append(('write', addr, data))
            category = 'seek-write' if addr == 0x0e else 'action' if count == 1 else 'restore'
            m.c = int(failure == category)
            if not m.c:
                drive[addr:addr + count] = data
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_job']:
            calls.append(('job', m.a, m.x))
            category = 'seek' if m.a == 0xb0 else 'home'
            m.m[labels['job_res']] = seek_result if category == 'seek' else home_result
            m.c = int(failure == category)
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_run']:
            calls.append(('run', drive[0x770]))
            steps += 1
            m.c = int(failure == 'run')
            if not m.c:
                d = Machine()
                d.m[0x300:0x300 + len(payload)] = payload
                d.m[0x770:0x780] = drive[0x770:0x780]
                d.m[0x1c00] = port
                d.call(0x300, max_cycles=30_000)
                drive[0x770:0x780] = d.m[0x770:0x780]
                port = d.m[0x1c00]
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 30_000_000, hex(m.pc)
    return calls, screen(m), drive, port, steps, m.m[labels['drv_dev']]


calls, rows, drive, port, steps, unit = run([ord('S'), 0x85, 0x85, 0x86, ord('Q')])
assert [item for item in calls if item[0] == 'run'] == [
    ('run', 0), ('run', 0), ('run', 1), ('run', 2)]
assert calls[-1] == ('job', 0xc0, 4)
assert drive[0x770:0x780] == bytes(range(16))
assert port & 3 == (0x54 - 1) & 3 and steps == 4 and unit == 8
assert any('Head recalibrated' in row for row in rows)
calls, _, _, _, _, unit = run([ord('S'), 0x85, ord('9')])
assert calls[-1] == ('job', 0xc0, 4) and unit == 9
calls, _, drive, port, steps, _ = run([ord('S'), 0x87, 0x88, ord('Q')])
assert [item for item in calls if item[0] == 'run'] == [('run', 2), ('run', 3), ('run', 2)]
assert port == 0x54 and drive[0x770:0x780] == bytes(range(16))
assert calls[-1] == ('job', 0xc0, 4)
calls, _, _, _, steps, _ = run([ord('S')] + [0x85] * 40 + [ord('Q')])
assert steps == 35 and calls[-1] == ('job', 0xc0, 4)
calls, _, _, _, steps, _ = run([ord('S')] + [0x86] * 40 + [ord('Q')])
assert steps == 35 and calls[-1] == ('job', 0xc0, 4)
calls, rows, _, _, _, _ = run([ord('S'), ord('X')], allocated=1)
assert not any(item[0] == 'job' for item in calls)
assert any('buffers in use' in row for row in rows)
calls, rows, _, _, _, _ = run([ord('S'), ord('X')], seek_result=3)
assert any('Seek failed: job $03' in row for row in rows)
assert not any(item[0] == 'run' for item in calls)
for failure in ('save', 'action', 'run', 'restore', 'home'):
    keys = [ord('S'), ord('Q'), ord('X')] if failure == 'home' else [ord('S'), 0x85, ord('X')]
    _, rows, _, _, _, _ = run(keys, failure=failure)
    assert any('Head state unknown' in row for row in rows), (failure, rows)
_, rows, _, _, _, _ = run([ord('S'), ord('Q'), ord('X')], home_result=3)
assert any('Head state unknown' in row for row in rows)
assert any('Recalibration failed: job $03' in row for row in rows)
_, rows, _, _, _, unit = run([ord('S'), ord('9'), ord('X')], home_result=3)
assert unit == 8 and any('Head state unknown' in row for row in rows)
print('PASS manual half-track bounds, preserved parameters, recalibration and errors')
