#!/usr/bin/env python3
"""Verify reverse-knock motion, confirmation, and recalibration paths."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/reverse.bin'), 'rb').read()
rom = open(os.path.join(root, 'build/diag.bin'), 'rb').read()
overlay = open(os.path.join(root, 'build/fileoverlay.bin'), 'rb').read()
labels = {}
for line in open(os.path.join(root, 'build/diag.lbl')):
    parts = line.split()
    if len(parts) == 3:
        labels[parts[2][1:]] = int(parts[1], 16)

for port in (0x00, 0x03, 0x54, 0xff):
    for irq in (0, 1):
        m = Machine()
        m.m[0x300:0x300 + len(payload)] = payload
        m.m[0x1c00] = port
        m.i = irq
        writes = []

        def capture(addr, value):
            if addr == 0x1c00:
                writes.append((value, m.cycles))
            elif 0x1800 <= addr <= 0x1fff:
                raise AssertionError(('unexpected register write', addr, value))
            return value

        m.write_hook = capture
        m.call(0x300, max_cycles=500_000)
        expected = [port | 4]
        expected.extend((port & 0xfc) | 4 | (((port & 3) + i) & 3)
                        for i in range(1, 21))
        expected.append(port)
        assert [value for value, _ in writes] == expected
        assert all(15_000 < writes[i + 1][1] - writes[i][1] < 17_000
                   for i in range(1, 20))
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


def run(confirm='Y', allocated=0, seek_result=1, home_result=1, failure=None):
    m = Machine()
    m.m[0x8000:0xc000] = rom
    m.m[0x1000:0x1000 + len(overlay)] = overlay
    m.call(labels['vid_init'])
    m.m[labels['drv_dev']] = 8
    m.m[labels['found']] = 1
    m.pc = labels['reverse_knock']
    m.push(0x1f)
    m.push(0xff)
    calls = []
    selected = False
    while m.pc not in (0x2000, labels['reverse_wait']):
        if m.pc == labels['reverse_confirm'] and not selected:
            m.m[labels['testkey']] = ord(confirm)
            selected = True
        if m.pc == labels['drv_open15']:
            calls.append(('open',))
            m.c = int(failure == 'open')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_read']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            if addr == 0x24f:
                assert m.a == 1
                calls.append(('allocation',))
                m.m[labels['drv_buf']] = allocated
            else:
                assert (addr, m.a) == (0x770, 16)
                calls.append(('save-parameters',))
                m.m[labels['drv_buf']:labels['drv_buf'] + 16] = bytes(range(16))
            m.c = int(failure == ('read' if addr == 0x24f else 'save'))
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_write']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            src = m.m[labels['drv_src']] | m.m[labels['drv_src'] + 1] << 8
            count = m.m[labels['drv_len']] | m.m[labels['drv_len'] + 1] << 8
            calls.append(('write', addr, bytes(m.m[src:src + count])))
            m.c = int(failure == ('write' if addr == 0x0e else 'restore'))
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_job']:
            calls.append(('job', m.a, m.x))
            m.m[labels['job_res']] = seek_result if m.a == 0xb0 else home_result
            m.c = int(failure == ('seek' if m.a == 0xb0 else 'home'))
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_run']:
            src = m.m[labels['run_src']] | m.m[labels['run_src'] + 1] << 8
            count = m.m[labels['run_len']] | m.m[labels['run_len'] + 1] << 8
            addr = m.m[labels['run_addr']] | m.m[labels['run_addr'] + 1] << 8
            calls.append(('run', addr, m.m[labels['run_wait']], bytes(m.m[src:src + count])))
            m.c = int(failure == 'run')
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 3_000_000, hex(m.pc)
    return calls, screen(m)


prefix = [('open',), ('allocation',), ('write', 0x0e, bytes((35, 0))),
          ('job', 0xb0, 4)]
calls, rows = run()
assert calls == prefix + [('save-parameters',), ('run', 0x300, 4, payload),
                          ('write', 0x770, bytes(range(16))), ('job', 0xc0, 4)]
assert any('head recalibrated' in row for row in rows), rows
assert run(confirm='N')[0] == []
assert run(allocated=1)[0] == prefix[:2]
calls, rows = run(seek_result=3)
assert calls == prefix and any('seek failed: job $03' in row for row in rows)
assert any('Check for a readable disk' in row for row in rows)
calls, rows = run(seek_result=8)
assert calls == prefix and not any('Check for a readable disk' in row for row in rows)
calls, rows = run(failure='run')
assert calls[-1][0] == 'run' and any('Head state unknown' in row for row in rows)
calls, rows = run(home_result=3)
assert calls[-1] == ('job', 0xc0, 4)
assert any('Recalibration failed: job $03' in row for row in rows)
assert any('Head state unknown' in row for row in rows)
for failure in ('open', 'read', 'write', 'seek', 'save', 'restore', 'home'):
    _, rows = run(failure=failure)
    assert any('Communication failed' in row for row in rows), (failure, rows)
    if failure in ('restore', 'home'):
        assert any('Head state unknown' in row for row in rows), rows
print('PASS reverse knock phase sequence, confirmation, recalibration and errors')
