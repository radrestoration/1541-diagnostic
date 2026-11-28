#!/usr/bin/env python3
"""Host tests for the DOS command transport and status retry."""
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


def machine(symbol):
    m = Machine()
    m.m[0x8000:0x8000 + len(rom)] = rom
    m.pc = labels[symbol]
    m.push(0x1f)
    m.push(0xff)
    return m


def send(command, fail_at=None):
    m = machine('drv_command')
    m.m[labels['drv_dev']] = 10
    m.m[labels['drv_src']:labels['drv_src'] + 2] = b'\x00\x09'
    m.m[labels['drv_len']] = len(command)
    m.m[0x900:0x900 + len(command)] = command
    calls = []
    primitives = ('iec_listen', 'iec_second', 'iec_out', 'iec_out_eoi',
                  'iec_unlisten', 'iec_abort')
    while m.pc != 0x2000:
        name = next((name for name in primitives if m.pc == labels[name]), None)
        if name:
            calls.append((name, m.a))
            m.c = int(len(calls) == fail_at)
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 100_000
    return m.c, calls


for command in (b'I', b'N:TEST,ID', b'A' * 32):
    carry, calls = send(command)
    assert carry == 0
    assert calls[:2] == [('iec_listen', 10), ('iec_second', 0x6f)]
    assert calls[2:-1] == [('iec_out', b) for b in command[:-1]] + [
        ('iec_out_eoi', command[-1])]
    assert calls[-1][0] == 'iec_unlisten'
    for fail_at in range(1, len(calls) + 1):
        carry, failed = send(command, fail_at)
        assert carry == 1 and failed[-1][0] == 'iec_abort', (command, fail_at, failed)
print('PASS command transport, last-byte EOI and IEC failures')


def wait_status(failures, attempts):
    m = machine('drv_wait_status')
    m.a = attempts
    status_calls = 0
    aborts = 0
    while m.pc != 0x2000:
        if m.pc in (labels['iec_delay_ms'], labels['ui_tick']):
            m.o_RTS('imp', None)
        elif m.pc == labels['drv_status']:
            status_calls += 1
            m.c = int(status_calls <= failures)
            m.o_RTS('imp', None)
        elif m.pc == labels['iec_abort']:
            aborts += 1
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 100_000
    return m.c, status_calls, aborts


assert wait_status(2, 5) == (0, 3, 0)
assert wait_status(5, 5) == (1, 5, 1)
print('PASS long-running command status retries and timeout')
