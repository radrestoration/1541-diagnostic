#!/usr/bin/env python3
"""Exercise the EasyFlash stress test protocol and cleanup with stubbed IEC."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
rom = open(os.path.join(root, 'build/diag.bin'), 'rb').read()
overlay = open(os.path.join(root, 'build/fileoverlay.bin'), 'rb').read()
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


writes = []


def run(statuses=None, bad_byte=None, early_eoi=None, missing_eoi=False,
        fail=None, allocated=0, unit=8, outer_error=None, cancel_outer=None,
        init_status=b'00, OK,00,00\0', write_error=None, close_retries=0,
        format_status=b'00, OK,00,00\0', format_confirm='Y', bad_data=None):
    m = Machine()
    m.m[0x8000:0xc000] = rom
    m.m[0x1000:0x1000 + len(overlay)] = overlay
    m.call(labels['vid_init'])
    m.m[labels['drv_dev']] = unit
    m.m[labels['found']] = 1 << (unit - 8)
    m.pc = labels['file_performance']
    m.push(0x1f)
    m.push(0xff)
    calls = []
    outgoing = []
    incoming = 0
    secondary = None
    header = None
    jobs = []
    close_attempts = 0
    statuses = list(statuses or [b'00, OK,00,00\0'] * 5 +
                    [b'01, FILES SCRATCHED,01,00\0'])
    selected = False
    size = 32768
    disk = {}
    header = None
    while m.pc != labels['fileperf_wait']:
        if m.pc == labels['fileperf_confirm'] and not selected:
            m.m[labels['testkey']] = ord(format_confirm)
            selected = True
        if format_confirm == 'Q' and selected and m.pc == labels['fp_exit']:
            return m, calls, outgoing, incoming, screen(m)
        if m.pc == labels['drv_close_all']:
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_open15']:
            calls.append(('open15',))
            m.c = int(fail == 'open15')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_read']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            if addr in (0x300, 0x380):
                assert m.a == 128
                data = bytearray(disk[header][addr - 0x300:addr - 0x300 + 128])
                if header == bad_data:
                    data[0] ^= 1
                m.m[labels['drv_buf']:labels['drv_buf'] + 128] = data
                m.c = 0
            else:
                assert (addr, m.a) in ((0x24f, 1), (0x22b, 15))
                calls.append(('allocation',))
                m.m[labels['drv_buf']] = allocated
                m.c = int(fail == 'allocation')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_status']:
            calls.append(('status',))
            value = statuses.pop(0)
            m.m[labels['drv_stat']:labels['drv_stat'] + len(value)] = value
            m.c = int(fail == 'status')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_wait_status']:
            if m.a == 120:
                calls.append(('format-status', m.a))
                m.m[labels['drv_stat']:labels['drv_stat'] + len(format_status)] = format_status
                m.c = int(fail == 'format-status')
            else:
                assert m.a in (8, 40)
                calls.append(('status',))
                value = statuses.pop(0)
                m.m[labels['drv_stat']:labels['drv_stat'] + len(value)] = value
                m.c = int(fail == 'status')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_init_disk']:
            calls.append(('initialize',))
            m.m[labels['drv_stat']:labels['drv_stat'] + len(init_status)] = init_status
            m.c = int(fail == 'initialize')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_write']:
            addr = m.m[labels['drv_addr']] | m.m[labels['drv_addr'] + 1] << 8
            src = m.m[labels['drv_src']] | m.m[labels['drv_src'] + 1] << 8
            length = m.m[labels['drv_len']] | m.m[labels['drv_len'] + 1] << 8
            if addr == 0x300:
                assert length == 256
                buffer = bytes(m.m[src:src + 256])
            else:
                assert (addr, length) == (6, 2)
                header = tuple(m.m[src:src + 2])
            m.c = int(fail == 'outer-write')
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_job']:
            assert m.a in (0x80, 0x90) and m.x == 0
            if m.a == 0x90:
                disk[header] = buffer
                writes.append(header)
            else:
                m.m[labels['sector_state']] = 0
            jobs.append(header)
            calls.append(('job', header))
            m.m[labels['job_res']] = 3 if (header == outer_error or header == write_error and m.a == 0x90) else 1
            if len(jobs) == cancel_outer:
                m.m[labels['testkey']] = ord('Q')
            m.c = int(fail == 'outer-job')
            m.o_RTS('imp', None)
        elif m.pc == labels['key_get']:    # no key down: only the test hook
            m.a, m.m[labels['testkey']] = m.m[labels['testkey']], 0
            m.z = int(m.a == 0)
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_command']:
            src = m.x | m.y << 8
            length = m.a
            command = bytes(m.m[src:src + length])
            calls.append(('command', command))
            m.c = int(fail == ('format' if command.startswith(b'N:') else 'scratch'))
            m.o_RTS('imp', None)
        elif m.pc in (labels['iec_listen'], labels['iec_talk']):
            name = 'listen' if m.pc == labels['iec_listen'] else 'talk'
            calls.append((name, m.a))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc in (labels['iec_second'], labels['iec_tksa']):
            secondary = m.a
            calls.append(('secondary', secondary))
            m.c = int(fail == 'close' and secondary == 0xe1)
            m.o_RTS('imp', None)
        elif m.pc in (labels['iec_out'], labels['iec_out_eoi']):
            eoi = m.pc == labels['iec_out_eoi']
            outgoing.append((secondary, m.a, eoi))
            m.c = int(fail == 'write' and secondary == 0x61 and len(
                [item for item in outgoing if item[0] == 0x61]) == 5)
            m.o_RTS('imp', None)
        elif m.pc == labels['iec_in']:
            m.a = (incoming & 255) ^ (incoming >> 8)
            if incoming == bad_byte:
                m.a ^= 0x80
            eoi = incoming == size - 1 and not missing_eoi or incoming == early_eoi
            m.m[labels['iec_eoi']] = 0x80 if eoi else 0
            incoming += 1
            m.c = int(fail == 'read' and incoming == 5)
            m.o_RTS('imp', None)
        elif m.pc in (labels['iec_unlisten'], labels['iec_untalk'], labels['iec_abort']):
            if m.pc == labels['iec_unlisten'] and secondary == 0xe1:
                close_attempts += 1
                calls.append(('close-unlisten',))
                m.c = int(close_attempts <= close_retries)
                m.m[labels['iec_err']] = 2 if m.c else 0
            else:
                m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == labels['iec_delay_ms']:
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 200_000_000, hex(m.pc)
    return m, calls, outgoing, incoming, screen(m)


m, calls, outgoing, incoming, rows = run(unit=9)
assert ('listen', 9) in calls and ('talk', 9) in calls
for secondary, expected in ((0xf1, b'DIAG-PERF,P,W'), (0xf2, b'DIAG-PERF,P,R')):
    sent = [(byte, eoi) for channel, byte, eoi in outgoing if channel == secondary]
    assert bytes(byte for byte, _ in sent) == expected
    assert [i for i, (_, eoi) in enumerate(sent) if eoi] == [len(expected) - 1]
sent = [(byte, eoi) for channel, byte, eoi in outgoing if channel == 0x61]
assert bytes(byte for byte, _ in sent) == bytes(i % 256 ^ (i // 256) for i in range(32768))
assert [i for i, (_, eoi) in enumerate(sent) if eoi] == [32767]
assert incoming == 32768
assert ('command', b'S0:DIAG-PERF') in calls
assert calls[:4] == [('open15',), ('allocation',), ('command', b'N:DIAG-PERF,DP'),
                     ('format-status', 120)], calls
assert any(row.startswith(' Read and verify') and row.endswith('00:00.0') for row in rows), rows
assert any(row.startswith(' Delete test file') and row.endswith('OK') for row in rows), rows
assert any(row.startswith(' Write 32 KB') for row in rows) and '' not in rows[3:8], rows
assert [item[1] for item in calls if item[0] == 'job'][:38] == (
    [(1, sec) for sec in range(21)] + [(35, sec) for sec in range(17)])
assert any(row.startswith(' Read track 1 ') and row.endswith('00:00.0') for row in rows), rows
assert any(row.startswith(' Read track 35') and row.endswith('00:00.0') for row in rows), rows
one_pass = ([(35, s) for s in range(17)] + [(18, s) for s in range(2, 19)] +
            [(1, s) for s in range(21)])
assert writes == one_pass * 2, writes[:5]
assert any(row.startswith(' Pass 2 of 2 verify') and row.endswith('00:00.0') for row in rows), rows
assert any(row == ' Passed' for row in rows), rows
writes.clear()
_, _, _, _, rows = run(bad_data=(18, 4))
assert any('Track 18 sector 4 data differs' in row for row in rows), rows
assert any(row == ' Byte $00 wrote $16 read $17' for row in rows), rows
assert any(row == ' Bytes differing: 2' for row in rows), rows
assert any(row.startswith(' After 00:00.0') for row in rows), rows
assert ' Failed' in rows, rows
assert writes == one_pass and not any('Pass 2 of' in row for row in rows), rows
writes.clear()
_, _, _, _, rows = run(write_error=(35, 0))
assert writes == [(35, 0)] and any('Track 35 sector 0 job $03 no sync' in row for row in rows), rows
assert any(row.startswith(' After ') for row in rows), rows
_, calls, _, incoming, _ = run(format_confirm='Q')
assert not calls and not incoming
_, calls, _, incoming, rows = run(allocated=1)
assert calls == [('open15',), ('allocation',), ('open15',), ('allocation',)] and not incoming
assert any('buffers in use' in row for row in rows)
for options, message in (
    ({'fail': 'format'}, 'Format outcome unknown'),
    ({'fail': 'format-status'}, 'Format outcome unknown'),
    ({'format_status': b'26, WRITE PROTECT ON,00,00\0'}, '26, WRITE PROTECT'),
):
    _, calls, _, incoming, rows = run(**options)
    assert any(message in row for row in rows), rows
    assert not incoming and not any(call[0] == 'listen' for call in calls), calls
_, _, _, _, rows = run(statuses=[b'00, OK,00,00\0'] * 5 +
                       [b'01, FILES SCRATCHED, 01, 00\0'])
assert any(row.startswith(' Delete test file') and row.endswith('OK') for row in rows), rows
_, calls, _, _, rows = run(close_retries=2)
assert sum(call == ('close-unlisten',) for call in calls) == 3
assert any(row.startswith(' Read and verify') for row in rows)
_, calls, _, _, rows = run(close_retries=8)
assert sum(call == ('close-unlisten',) for call in calls) == 8
assert any('Cleanup uncertain' in row for row in rows)

for options, message, scratched in (
    ({'allocated': 1}, 'buffers in use', False),
    ({'fail': 'allocation'}, 'Communication failed', False),
    ({'statuses': [b'63, FILE EXISTS,00,00\0']}, '63, FILE EXISTS', False),
    ({'statuses': [b'26, WRITE PROTECT ON,00,00\0']}, '26, WRITE PROTECT', False),
    ({'fail': 'status'}, 'File creation uncertain', False),
    ({'fail': 'write'}, 'Communication failed', True),
    ({'fail': 'read'}, 'Communication failed', True),
    ({'bad_byte': 500}, 'Data mismatch', True),
    ({'early_eoi': 500}, 'File ended early', True),
    ({'missing_eoi': True}, 'No end of file', True),
    ({'outer_error': (35, 3)}, 'Read failed: sector 3 job $03', True),
    ({'cancel_outer': 3}, 'Stopped', True),
    ({'fail': 'initialize'}, 'Communication failed', True),
    ({'fail': 'outer-write'}, 'Communication failed', True),
    ({'fail': 'outer-job'}, 'Communication failed', True),
    ({'init_status': b'74, DRIVE NOT READY,00,00\0'}, '74, DRIVE NOT READY', True),
    ({'fail': 'close'}, 'Cleanup uncertain', False),
    ({'fail': 'scratch'}, 'Cleanup uncertain', True),
    ({'statuses': [b'00, OK,00,00\0', b'25, WRITE ERROR,00,00\0',
                   b'01, FILES SCRATCHED,01,00\0']}, '25, WRITE ERROR', True),
    ({'statuses': [b'00, OK,00,00\0'] * 3 + [b'62, FILE NOT FOUND,00,00\0',
                   b'01, FILES SCRATCHED,01,00\0']}, '62, FILE NOT FOUND', True),
    ({'statuses': [b'00, OK,00,00\0'] * 5 + [b'01, FILES SCRATCHED,00,00\0']},
     'Cleanup failed', True),
):
    _, calls, _, _, rows = run(**options)
    assert any(message in row for row in rows), (options, rows)
    assert (('command', b'S0:DIAG-PERF') in calls) == scratched, (options, calls)

_, _, _, _, rows = run(bad_byte=500)
assert any(row.startswith(' Data mismatch at $01F4 after ') for row in rows), rows
assert any(row == ' wrote $F5 read $75' for row in rows), rows
_, _, _, _, rows = run(fail='read')
assert any(row.startswith(' Reading byte $0004 after ') for row in rows), rows
_, _, _, _, rows = run(fail='write')
assert any(row.startswith(' Writing byte $') for row in rows), rows
_, _, _, _, rows = run(outer_error=(35, 3))
assert any('job $03 no sync' in row for row in rows), rows

print('PASS file performance IEC framing, data, cleanup and failure paths')
