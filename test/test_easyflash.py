#!/usr/bin/env python3
"""Verify EasyFlash CRT packaging and its reset-mode trampoline."""
import os
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
crt = open(os.path.join(root, '1541-diagnostic.crt'), 'rb').read()
app = open(os.path.join(root, 'build/diag.bin'), 'rb').read()
payloads = [open(os.path.join(root, 'build', name), 'rb').read()
            for name in ('ramtest_a.bin', 'ramtest_b.bin')]
labels = {}
for line in open(os.path.join(root, 'build/diag.lbl')):
    parts = line.split()
    if len(parts) == 3:
        labels[parts[2][1:]] = int(parts[1], 16)
assert crt[:16] == b'C64 CARTRIDGE   '
assert struct.unpack_from('>H', crt, 0x16)[0] == 32
assert crt[0x18:0x1a] == bytes((1, 0))
banks = {}
offset = 0x40
while offset < len(crt):
    assert crt[offset:offset + 4] == b'CHIP'
    packet, kind, bank, address, size = struct.unpack_from('>IHHHH', crt, offset + 4)
    assert packet == size + 16
    banks[bank, address] = crt[offset + 16:offset + packet]
    offset += packet
assert banks[0, 0x8000] == app[:0x2000]
assert banks[0, 0xa000][:-40] == app[0x2000:-40]
assert banks[0, 0xa000][-40:] == open(os.path.join(root, 'build/easyboot.bin'), 'rb').read()
assert banks[1, 0x8000] == banks[0, 0x8000]
assert banks[1, 0xa000][:1016] == b''.join(payloads)
assert banks[2, 0xa000][:0x1e00] == open(
    os.path.join(root, 'build/overlay.bin'), 'rb').read()
assert banks[2, 0x8000] == banks[0, 0x8000]
assert banks[1, 0xa000][0x1000:0x2000] == open(
    os.path.join(root, 'build/fileoverlay.bin'), 'rb').read()
assert banks[3, 0xa000] == open(os.path.join(root, 'build/speedoverlay.bin'), 'rb').read()
assert banks[3, 0x8000] == banks[0, 0x8000]
assert banks[1, 0x8000][labels['nmi'] - 0x8000] == 0x40

m = Machine()
m.m[0xe000:0x10000] = banks[0, 0xa000]
m.m[0x8000:0xa000] = banks[0, 0x8000]
mode = [5]
writes = []


def read(addr, value):
    if mode[0] == 5 and 0xe000 <= addr <= 0xffff:
        return banks[0, 0xa000][addr - 0xe000]
    if mode[0] == 7 and 0x8000 <= addr <= 0xbfff:
        base = 0x8000 if addr < 0xa000 else 0xa000
        return banks[0, base][addr - base]
    return value


def write(addr, value):
    if addr == 0xde02:
        writes.append((value, m.pc))
        mode[0] = value
        if value == 7:
            m.m[0x8000:0xa000] = banks[0, 0x8000]
            m.m[0xa000:0xc000] = banks[0, 0xa000]
    return value


m.read_hook = read
m.write_hook = write
m.pc = m.rd(0xfffc) | m.rd(0xfffd) << 8
target = app[0] | app[1] << 8
while m.pc != target:
    m.step()
    assert m.cycles < 10000
assert len(writes) == 1 and writes[0][0] == 7 and 0x100 <= writes[0][1] < 0x110
assert m.i == 1 and m.d == 0

# Fail explicitly rather than overwriting application bytes if bank 0 fills up.
with tempfile.TemporaryDirectory() as directory:
    bad = os.path.join(directory, 'bad.bin')
    with open(bad, 'wb') as f:
        f.write(app[:-1] + b'\x00')
    result = subprocess.run(
        [sys.executable, os.path.join(root, 'tools/mkeasy.py'), bad,
         os.path.join(root, 'build/easyboot.bin'),
         os.path.join(root, 'build/ramtest_a.bin'), os.path.join(root, 'build/ramtest_b.bin'),
         os.path.join(root, 'build/overlay.bin'), os.path.join(root, 'build/fileoverlay.bin'),
         os.path.join(root, 'build/speedoverlay.bin'), os.path.join(directory, 'out.bin')],
        capture_output=True, text=True, check=False)
    assert result.returncode != 0 and 'overlaps' in result.stderr
    result = subprocess.run(
        [sys.executable, os.path.join(root, 'tools/mkeasy.py'),
         os.path.join(root, 'build/diag.bin'), os.path.join(root, 'build/easyboot.bin'),
         bad, os.path.join(root, 'build/ramtest_b.bin'),
         os.path.join(root, 'build/overlay.bin'), os.path.join(root, 'build/fileoverlay.bin'),
         os.path.join(root, 'build/speedoverlay.bin'), os.path.join(directory, 'out.bin')],
        capture_output=True, text=True, check=False)
    assert result.returncode != 0 and 'payload size' in result.stderr
    result = subprocess.run(
        [sys.executable, os.path.join(root, 'tools/mkeasy.py'),
         os.path.join(root, 'build/diag.bin'), os.path.join(root, 'build/easyboot.bin'),
         os.path.join(root, 'build/ramtest_a.bin'), os.path.join(root, 'build/ramtest_b.bin'),
         bad, os.path.join(root, 'build/fileoverlay.bin'),
         os.path.join(root, 'build/speedoverlay.bin'), os.path.join(directory, 'out.bin')],
        capture_output=True, text=True, check=False)
    assert result.returncode != 0 and 'overlay size' in result.stderr
    result = subprocess.run(
        [sys.executable, os.path.join(root, 'tools/mkeasy.py'),
         os.path.join(root, 'build/diag.bin'), os.path.join(root, 'build/easyboot.bin'),
         os.path.join(root, 'build/ramtest_a.bin'), os.path.join(root, 'build/ramtest_b.bin'),
         os.path.join(root, 'build/overlay.bin'), bad,
         os.path.join(root, 'build/speedoverlay.bin'), os.path.join(directory, 'out.bin')],
        capture_output=True, text=True, check=False)
    assert result.returncode != 0 and 'file overlay size' in result.stderr
    result = subprocess.run(
        [sys.executable, os.path.join(root, 'tools/mkeasy.py'),
         os.path.join(root, 'build/diag.bin'), os.path.join(root, 'build/easyboot.bin'),
         os.path.join(root, 'build/ramtest_a.bin'), os.path.join(root, 'build/ramtest_b.bin'),
         os.path.join(root, 'build/overlay.bin'), os.path.join(root, 'build/fileoverlay.bin'),
         bad, os.path.join(directory, 'out.bin')],
        capture_output=True, text=True, check=False)
    assert result.returncode != 0 and 'speed overlay size' in result.stderr

# Overlay copies remain valid after arbitrary RAM contents, and banking and
# the interrupt-disable state are restored before the RAM code is entered.
for irq, loader, bank, start, size in ((0, 'easy_load_overlay', 2, 0, 0x1e00),
                                       (1, 'easy_load_overlay', 2, 0, 0x1e00),
                                       (0, 'easy_load_fileoverlay', 1, 0x1000, 0x1000),
                                       (1, 'easy_load_fileoverlay', 1, 0x1000, 0x1000),
                                       (0, 'easy_load_speedoverlay', 3, 0, 0x2000),
                                       (1, 'easy_load_speedoverlay', 3, 0, 0x2000)):
    m = Machine()
    m.m[0x8000:0xa000] = banks[0, 0x8000]
    m.m[0xa000:0xc000] = banks[0, 0xa000]
    m.m[0x1000:0x3000] = bytes([0x55]) * 8192
    m.i = irq
    bank_writes = []
    def switch_overlay_bank(addr, value):
        if addr == 0xde00:
            assert 0xc000 <= m.pc < 0xc080
            assert m.i == 1
            bank_writes.append(value)
            m.m[0x8000:0xa000] = banks[value, 0x8000]
            m.m[0xa000:0xc000] = banks[value, 0xa000]
        return value
    m.write_hook = switch_overlay_bank
    m.call(labels[loader], max_cycles=200_000)
    assert m.m[0x1000:0x1000 + size] == banks[bank, 0xa000][start:start + size]
    assert bank_writes == [bank, 0] and m.i == irq
    assert m.m[0x8000:0xa000] == banks[0, 0x8000]
    assert m.m[0xa000:0xc000] == banks[0, 0xa000]

# Run the real baseline RAM-test setup with only drive transport stubbed.
# Changing $DE00 must remap both windows, including instruction fetches.
for attempt in range(2):
    m = Machine()
    bank_writes = []
    def select_bank(a, v):
        if a == 0xde00:
            assert 0xc000 <= m.pc < 0xc080
            bank_writes.append(v)
            m.m[0x8000:0xa000] = banks[v, 0x8000]
            m.m[0xa000:0xc000] = banks[v, 0xa000]
        return v
    m.write_hook = select_bank
    m.m[0x8000:0xa000] = banks[0, 0x8000]
    m.m[0xa000:0xc000] = banks[0, 0xa000]
    m.m[0x0900:0x0d00] = bytes([0x55 + attempt]) * 1024
    m.m[0xc000:0xc080] = bytes([0xaa]) * 128
    m.m[labels['easy_ram_ok']] = 1
    m.pc = labels['drive_ramtest']
    calls = []
    while m.pc != labels['res_ok']:
        if m.pc == labels['drv_run']:
            src = m.m[labels['run_src']] | m.m[labels['run_src'] + 1] << 8
            length = m.m[labels['run_len']] | m.m[labels['run_len'] + 1] << 8
            addr = m.m[labels['run_addr']] | m.m[labels['run_addr'] + 1] << 8
            calls.append((addr, bytes(m.m[src:src + length])))
            m.m[labels['drv_buf'] + 6] = 0
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 100_000
    assert calls == [(0x300, payloads[0]), (0x500, payloads[1])]
    assert bank_writes == [1, 0]
    assert m.m[0x8000:0xa000] == banks[0, 0x8000]
    assert m.m[0xa000:0xc000] == banks[0, 0xa000]

# Baseline must establish a passing C64 RAM test before using RAM-resident
# bank-switching code or payload staging. A failed test skips RAM and VIA tests.
for failed in (False, True):
    m = Machine()
    m.m[0x8000:0xa000] = banks[0, 0x8000]
    m.m[0xa000:0xc000] = banks[0, 0xa000]
    m.m[labels['found']] = 1
    m.m[labels['drv_dev']] = 8
    m.m[labels['easy_ram_ok']] = 0xff
    m.pc = labels['run_baseline']
    while m.pc != labels['iec_lines']:
        if m.pc == labels['c64_ramtest']:
            m.c = int(failed)
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 1_000_000
    assert m.m[labels['easy_ram_ok']] == int(not failed)

for routine in ('drive_ramtest', 'drive_viatest'):
    m = Machine()
    m.m[0x8000:0xa000] = banks[0, 0x8000]
    m.m[0xa000:0xc000] = banks[0, 0xa000]
    bank_writes = []
    m.write_hook = lambda addr, value: (bank_writes.append(value) or value) if addr == 0xde00 else value
    m.call(labels[routine])
    assert not bank_writes and m.m[labels['baseline_skipped']] == 1
    screen = bytes(m.m[0x400:0x428])
    assert b''.join(bytes((ord(ch) - 0x60 if 'a' <= ch <= 'z' else ord(ch),))
                    for ch in 'Skipped') in screen

m = Machine()
bank_writes = []
def select_via_bank(addr, value):
    if addr == 0xde00:
        bank_writes.append(value)
        m.m[0x8000:0xa000] = banks[value, 0x8000]
        m.m[0xa000:0xc000] = banks[value, 0xa000]
    return value
m.write_hook = select_via_bank
m.m[0x8000:0xa000] = banks[0, 0x8000]
m.m[0xa000:0xc000] = banks[0, 0xa000]
m.m[labels['easy_ram_ok']] = 1
m.pc = labels['drive_viatest']
while m.pc != labels['drv_run']:
    m.step()
    assert m.cycles < 1_000_000
src = m.m[labels['run_src']] | m.m[labels['run_src'] + 1] << 8
length = m.m[labels['run_len']] | m.m[labels['run_len'] + 1] << 8
assert bytes(m.m[src:src + length]) == open(os.path.join(root, 'build/viatest.bin'), 'rb').read()
assert bank_writes == [2, 0]

print('PASS EasyFlash CRT, reset, banked baseline payloads and packaging guards')
