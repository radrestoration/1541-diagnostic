#!/usr/bin/env python3
"""Head exerciser half-steps (F6/F7): bounds, preserved parameters, recalibration, errors."""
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

for action in (0, 1):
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
            expected = (port & 0xfc) | 4 | (((port & 3) + (1 if action else 3)) & 3)
            assert writes == [expected]
            assert m.i == irq and m.m[0x77f] == 0xa5


def screen(m):
    rows = []
    for row in range(25):
        text = ''
        for b in m.m[0x400 + (row + (row < 22)) * 40:0x400 + (row + (row < 22) + 1) * 40]:
            c = b & 0x7f
            text += '@' if c == 0 else chr(0x60 + c) if 1 <= c <= 26 else chr(c) if 32 <= c < 0x60 else '?'
        rows.append(text.rstrip())
    return rows


def run(ops, failure=None, allocated=0, seek_result=1, home_result=1):
    """ops: 0 = half-step out, 1 = in, 'done' = head_step_done."""
    m = Machine()
    m.m[0x8000:0xc000] = rom
    m.m[0x1000:0x1000 + len(overlay)] = overlay
    m.call(labels['vid_init'])
    m.m[labels['found']] = 3
    m.m[labels['drv_dev']] = 8
    drive = bytearray(0x800)
    drive[0x770:0x780] = bytes(range(16))
    calls = []
    steps = 0
    port = 0x54
    for op in ops:
        m.pc = labels['head_step_done'] if op == 'done' else labels['head_step']
        m.a = 0 if op == 'done' else op
        m.s = 0xff
        m.push(0x1f)
        m.push(0xff)
        while m.pc != 0x2000:
            if m.pc == labels['drv_close_all']:
                m.c = 0
                m.o_RTS('imp', None)
            elif m.pc == labels['drv_open15']:
                calls.append(('open',))
                m.c = int(failure == 'open')
                m.o_RTS('imp', None)
            elif m.pc == labels['drv_read']:
                addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
                calls.append(('read', addr, m.a))
                if addr in (0x24f, 0x22b):
                    m.m[labels['drv_buf']] = allocated
                else:
                    assert (addr, m.a) == (0x770, 16)
                    m.m[labels['drv_buf']:labels['drv_buf'] + 16] = drive[addr:addr + 16]
                m.c = int(failure == ('allocation' if addr in (0x24f, 0x22b) else 'save'))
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
    return calls, screen(m), drive, port, steps, m.m[labels['step_phase']]


# Out twice, in once, done: three runs, parameters restored, DOS recalibrates.
calls, rows, drive, port, steps, phase = run([0, 0, 1, 'done'])
assert [item for item in calls if item[0] == 'run'] == [('run', 0), ('run', 0), ('run', 1)]
assert calls[0:2] == [('open',), ('read', 0x24f, 1)] and ('job', 0xb0, 4) in calls
assert calls[-1] == ('job', 0xc0, 4) and phase == 33
assert drive[0x770:0x780] == bytes(range(16))
assert port & 3 == (0x54 - 1) & 3 and steps == 3
assert any(row.endswith('T17') for row in rows) and any('Recalibrating head' in row for row in rows)
# Back on track 18: no recalibration needed, parameters still restored.
calls, _, drive, _, _, _ = run([0, 1, 'done'])
assert ('job', 0xc0, 4) not in calls and drive[0x770:0x780] == bytes(range(16))
# Nothing stepped: done does nothing.
calls, _, _, _, _, _ = run(['done'])
assert calls == []
# Bounds: 35 steps reach track 1 or 35, then "Limit".
calls, rows, _, _, steps, phase = run([0] * 40 + ['done'])
assert steps == 34 and phase == 0 and any(row.endswith('Limit') for row in rows)
calls, rows, _, _, steps, phase = run([1] * 40 + ['done'])
assert steps == 34 and phase == 68 and any(row.endswith('T35') for row in rows)
calls, rows, _, _, _, _ = run([0], allocated=1)
assert not any(item[0] == 'job' for item in calls)
assert any('buffers in use' in row for row in rows)
calls, rows, _, _, _, _ = run([0, 'done'], seek_result=3)
assert any('Track 18 seek failed: job $03' in row for row in rows)
assert not any(item[0] in ('run', 'job') and item[1:] == (0xc0, 4) for item in calls)
assert not any(item[0] == 'run' for item in calls)
for failure in ('action', 'run', 'restore', 'home'):
    _, rows, _, _, _, _ = run([0, 'done'], failure=failure)
    assert any('Head state unknown' in row for row in rows), (failure, rows)
_, rows, _, _, _, _ = run([0, 'done'], home_result=3)
assert any('Head state unknown' in row for row in rows)
assert any('Recalibration failed: job $03' in row for row in rows)
print('PASS head exerciser half-steps: bounds, preserved parameters, recalibration and errors')
