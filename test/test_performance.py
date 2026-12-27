#!/usr/bin/env python3
"""Host integration tests for timed, read-only DOS sector jobs."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
rom = open(os.path.join(root, 'build/diag.bin'), 'rb').read()
labels = {}
for line in open(os.path.join(root, 'build/diag.lbl')):
    parts = line.split()
    if len(parts) == 3:
        labels[parts[2][1:]] = int(parts[1], 16)


def screen(m):
    rows = []
    for row in range(25):
        text = ''
        for b in m.m[0x400 + (row + (row < 22)) * 40:0x400 + (row + (row < 22) + 1) * 40]:
            c = b & 0x7f
            text += '@' if c == 0 else chr(0x60 + c) if 1 <= c <= 26 else chr(c) if 32 <= c < 0x60 else '?'
        rows.append(text.rstrip())
    return rows


def run(present=True, allocated=0, status=b'00, OK,00,00\0',
        fail_job=None, comm_job=None, cancel_after=None, drive=None):
    # drive: simulated DOS memory for the buffer check, {0x24f: map, 0x22b: channels
    # of secondary addresses 0-14, 'closes': whether CLOSE 15 frees an open file}

    m = Machine()
    m.m[0x8000:0x8000 + len(rom)] = rom
    m.call(labels['vid_init'])
    m.m[labels['drv_dev']] = 8
    m.m[labels['found']] = int(present)
    m.pc = labels['disk_performance']
    m.push(0x1f)
    m.push(0xff)
    jobs = []
    calls = []
    header = None

    def clock(addr, value):
        if addr in (0xdc0a, 0xdc09, 0xdc08):
            return {0xdc0a: 0x01, 0xdc09: 0x23, 0xdc08: 0x04}[addr]
        return value

    m.read_hook = clock
    end = m.cycles + 5_000_000
    while m.pc != labels['performance_wait']:
        if m.pc == labels['drv_close_all']:
            calls.append('close-all')
            if drive is not None and drive['closes']:
                drive[0x22b] = bytes([0xff] * 15)
                drive[0x24f] = drive[0x24f] & ~0x07   # the file's buffers come back
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_poke']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            calls.append(('poke', addr, m.a))
            drive[addr] = m.a
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_open15']:
            calls.append('open')
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_init_disk']:
            calls.append('initialize')
            m.m[labels['drv_stat']:labels['drv_stat'] + len(status)] = status
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_read']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            assert (addr, m.a) in ((0x24f, 1), (0x22b, 15))
            calls.append('allocation')
            if drive is None:
                m.m[labels['drv_buf']] = allocated
            elif addr == 0x24f:
                m.m[labels['drv_buf']] = drive[0x24f]
            else:
                m.m[labels['drv_buf']:labels['drv_buf'] + 15] = drive[0x22b]
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_write']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            src = m.m[labels['drv_src']] | m.m[labels['drv_src'] + 1] << 8
            assert (addr, m.m[labels['drv_len']]) == (6, 2)
            header = tuple(m.m[src:src + 2])
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_job']:
            assert (m.a, m.x) == (0x80, 0)
            jobs.append(header)
            m.m[labels['job_res']] = 3 if header == fail_job else 1
            m.c = int(header == comm_job)
            if cancel_after == len(jobs):
                m.m[labels['testkey']] = ord('Q')
            m.o_RTS('imp', None)
        elif m.pc == labels['key_get']:    # no key down: only the test hook
            m.a, m.m[labels['testkey']] = m.m[labels['testkey']], 0
            m.z = int(m.a == 0)
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_command']:
            raise AssertionError('timed read must not send a generic DOS command')
        else:
            m.step()
        assert m.cycles < end, hex(m.pc)
    return m, jobs, calls, screen(m)


m, jobs, calls, rows = run()
assert calls == ['open', 'allocation', 'initialize']
assert jobs == [(18, sector) for sector in range(19)]
assert any('Sectors read: 19' in row for row in rows), rows
assert any('Elapsed (mm:ss.t): 01:23.4' in row for row in rows), rows
m.m[labels['found']] = 3
m.m[labels['testkey']] = ord('9')      # a drive key only changes the drive
m.step()
end = m.cycles + 1_000_000
while m.m[labels['drv_dev']] != 9 or m.pc != labels['key_wait']:
    m.step()
    assert m.cycles < end
assert any('Sectors read: 19' in row for row in screen(m))
assert screen(m)[22] == ' Q to exit, Space to repeat', screen(m)
m.m[labels['testkey']] = ord(' ')
m.step()
end = m.cycles + 1_000_000
while m.pc != labels['disk_performance']:
    m.step()
    assert m.cycles < end

_, jobs, _, rows = run(fail_job=(18, 5))
assert jobs == [(18, sector) for sector in range(6)]
assert any('Read failed at sector 5: job $03' in row for row in rows), rows
assert any('Sectors read: 5' in row for row in rows), rows
_, jobs, _, rows = run(comm_job=(18, 2))
assert len(jobs) == 3 and any('Communication failed' in row for row in rows), rows
assert any('Sectors read: 2' in row for row in rows), rows
_, jobs, _, rows = run(cancel_after=3)
assert len(jobs) == 3 and any(row == ' Stopped' for row in rows), rows
assert any('Sectors read: 3' in row for row in rows), rows
# A buffer DOS kept after a file write or a failed command, with no channel open:
# CLOSE 15, nothing left open, so the map is put right and the test goes ahead.
m, jobs, calls, rows = run(drive={0x24f: 0xf8, 0x22b: bytes([0xff] * 15), 'closes': True})
assert calls == ['open', 'allocation', 'close-all', 'open', 'allocation', 'allocation',
                 ('poke', 0x24f, 0xf0), 'allocation', 'initialize'], calls
assert len(jobs) == 19 and any('Sectors read: 19' in row for row in rows), rows
# A file left open by a failed run: CLOSE 15 closes it and gives its buffers back.
m, jobs, calls, rows = run(drive={0x24f: 0xe3, 0x22b: bytes([0x02] + [0xff] * 14), 'closes': True})
assert calls == ['open', 'allocation', 'close-all', 'open', 'allocation', 'allocation',
                 'initialize'], calls
assert len(jobs) == 19, jobs
# A channel that stays open is refused, and the map is left alone.
m, jobs, calls, rows = run(drive={0x24f: 0xe3, 0x22b: bytes([0x02] + [0xff] * 14), 'closes': False})
assert calls == ['open', 'allocation', 'close-all', 'open', 'allocation'] and not jobs, calls
assert any('buffers in use' in row for row in rows), rows
print('PASS buffer check closes leftover files and frees buffers DOS kept')
for options, expected, calls in (
    ({'present': False}, 'No drive at selected unit', []),
    ({'allocated': 1}, 'Drive buffers in use', ['open', 'allocation', 'close-all', 'open', 'allocation']),
    ({'status': b'74, DRIVE NOT READY,00,00\0'}, 'Disk initialization failed',
     ['open', 'allocation', 'initialize']),
):
    _, jobs, actual_calls, rows = run(**options)
    assert not jobs and actual_calls == calls, (jobs, actual_calls)
    assert any(expected in row for row in rows), rows

print('PASS timed DOS reads, elapsed time, guards, cancellation and errors')
