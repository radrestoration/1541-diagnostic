#!/usr/bin/env python3
"""Integration test: run the EasyFlash cartridge on the 6502 simulator with a
simulated C64 keyboard matrix and CIA1 timer B, no drive on the bus. Boots to the
menu, then 'presses' keys through the REAL key scan and checks what appears on screen."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine, Halt
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
rom = open(os.path.join(ROOT, 'build/diag.bin'), 'rb').read()
easy_image = open(os.path.join(ROOT, 'build/easyflash.bin'), 'rb').read()
lbl = {}
for l in open(os.path.join(ROOT, 'build/diag.lbl')):
    p = l.split()
    if len(p) == 3: lbl[p[2][1:]] = int(p[1], 16)

NAMES = [
 ['DEL','RET','CRSR>','F7','F1','F3','F5','CRSR_DN'],['3','W','A','4','Z','S','E','LSHIFT'],
 ['5','R','D','6','C','F','T','X'],['7','Y','G','8','B','H','U','V'],
 ['9','I','J','0','M','K','O','N'],['+','P','L','-','.',':','@',','],
 ['GBP','*',';','HOME','RSHIFT','=','^','/'],['1','<-','CTRL','2','SPACE','C=','Q','STOP']]
POS = {n:(c,r) for c,row in enumerate(NAMES) for r,n in enumerate(row)}

class Sys:
    def __init__(s):
        s.m = Machine(); s.down = set(); s.pa = 0xFF
        s.tb_latch = 0; s.tb_start = None; s.icr = 0
        s.m.m[0x8000:0x8000+len(rom)] = rom
        s.m.read_hook = s.rd; s.m.write_hook = s.wr
    def rd(s, a, v):
        if a == 0xDC01:
            r = 0xFF
            for n in s.down:
                c, row = POS[n]
                if not (s.pa >> c) & 1: r &= ~(1 << row)
            return r
        if a == 0xDC0D:
            if s.tb_start is not None and s.m.cycles - s.tb_start >= s.tb_latch:
                s.icr |= 2; s.tb_start = None
            r = s.icr; s.icr = 0; return r
        if a == 0xDD00: return 0xC7          # IEC: all lines released (high), no devices
        return v
    def wr(s, a, v):
        if a == 0xDE00:
            assert v in (0, 1, 2)
            s.m.m[0x8000:0xc000] = easy_image[v * 0x4000:(v + 1) * 0x4000]
        if a == 0xDC00: s.pa = v
        if a == 0xDC06: s.tb_latch = (s.tb_latch & 0xFF00) | v
        if a == 0xDC07: s.tb_latch = (s.tb_latch & 0x00FF) | v << 8
        if a == 0xDC0F and v & 0x10 and v & 1: s.tb_start = s.m.cycles
        return v
    def screen(s):
        rows = []
        for r in range(25):
            t = ''
            for b in s.m.m[0x400+r*40:0x400+r*40+40]:
                c = b & 0x7F
                t += '@' if c == 0 else chr(0x60+c) if 1 <= c <= 26 else chr(c) if 32 <= c < 0x60 else '?'
            rows.append(t.rstrip())
        return rows
    def run_until(s, pc, limit=400_000_000):
        m = s.m
        while m.pc != pc:
            m.step()
            if m.cycles > limit: raise Halt('limit, pc=%04X' % m.pc)
    def run_cycles(s, n):
        end = s.m.cycles + n
        while s.m.cycles < end: s.m.step()

s = Sys()
s.m.sp = 0xFF
s.m.pc = rom[0] | rom[1] << 8            # cold-start vector in the cartridge header
s.run_until(lbl['probe_all'])
assert not any('No drive answered' in r for r in s.screen()), s.screen()
s.run_until(lbl['menu_wait'])
assert not any('No drive answered' in r for r in s.screen()), s.screen()
assert not any('CRSR LEFT/RIGHT' in r for r in s.screen()), s.screen()
assert not any('select drive 8 9 10 11' in r for r in s.screen())
assert s.screen()[0] == 'Rad Restoration 1541 Diagnostic v0.1'
assert s.screen()[23] == 'Drive 0(8)  0(9)  1(0)  1(1)  (P)robe'
assert not any('P  Probe' in row for row in s.screen())
assert any('B  Baseline (no disk needed)' in row for row in s.screen())
assert any('R  Baseline (disk required)' in row for row in s.screen())
assert s.screen()[24] == 'No drive at selected unit.'
print('--- menu reached after %d cycles' % s.m.cycles)
print('\n'.join(r for r in s.screen() if r))
assert any('B  Baseline (no disk needed)' in row for row in s.screen()), 'baseline menu entry scrolled off screen'
if not any('H  Head exerciser' in r for r in s.screen()):
    print('MISSING "H  Head exerciser"')
    sys.exit(1)
s.down = {'B'}
s.run_cycles(2_000_000)
assert any('Baseline (No Disk)' in r for r in s.screen()), 'baseline did not open'
assert any('This drive did not answer' in r for r in s.screen()), 'missing-drive warning absent'
s.down = set()
s.m.m[lbl['found']] = 2
s.m.m[lbl['testkey']] = ord('9')
s.run_cycles(1_000_000)
assert s.m.m[lbl['drv_dev']] == 9
assert any('R disk required' in r for r in s.screen())
assert not any('This drive did not answer' in r for r in s.screen())
print('PASS baseline reports missing drive')

# Exercise the real key scanner and menu dispatch with a simulated present drive.
# Stub only the IEC drive calls, retaining their inputs and documented results.
s = Sys()
s.m.sp = 0xFF
s.m.pc = rom[0] | rom[1] << 8
s.run_until(lbl['menu_wait'])
s.m.m[lbl['found']] = 1
s.down = {'H'}
s.run_until(lbl['head_loop'], limit=s.m.cycles + 5_000_000)
assert s.screen()[0] == 'Head Exerciser'
assert not any('Drive Diagnostic' in row for row in s.screen())

def action(keys, result=1, write_fails=False, exits=False, allocated=0):
    s.down = set()
    s.run_cycles(20_000)
    s.down = set(keys)
    calls = []
    end = s.m.cycles + 5_000_000
    target = lbl['menu_wait' if exits else 'head_loop']
    while True:
        m = s.m
        if m.pc == lbl['drv_write']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
            calls.append(('write', addr, bytes(m.m[src:src + length])))
            m.c = int(write_fails)
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_job']:
            calls.append(('job', m.a, m.x))
            m.m[lbl['job_res']] = result
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_open15']:
            calls.append(('open',))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            calls.append(('read', addr, m.a))
            m.m[lbl['drv_buf']] = allocated
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_exec']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            calls.append(('exec', addr))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['iec_delay_ms']:
            calls.append(('delay', m.x))
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_wait_status']:
            calls.append(('status', m.a))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_poke']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            calls.append(('poke', addr, m.a))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_run']:
            addr = m.m[lbl['run_addr']] | m.m[lbl['run_addr'] + 1] << 8
            calls.append(('run', addr, m.m[lbl['run_wait']], m.m[lbl['run_nres']]))
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc == target:
            return calls
        if m.cycles > end:
            raise Halt('head action did not return, pc=%04X calls=%r screen=%r' %
                       (m.pc, calls, s.screen()))

assert action(['F1']) == [('job', 0xC0, 4)]
assert action(['F3']) == [('write', 0x0E, b'\x12\x00'), ('job', 0xB0, 4)]
assert action(['LSHIFT', 'F3']) == [('write', 0x0E, b'\x23\x00'), ('job', 0xB0, 4)]
assert action(['F3'], result=3) == [('write', 0x0E, b'\x12\x00'), ('job', 0xB0, 4)]
assert any('DOS job error $03' in row for row in s.screen()), 'seek failure not reported'
assert any('Check for a readable disk' in row for row in s.screen())
action(['F3'], result=8)
assert action(['F3'], write_fails=True) == [('write', 0x0E, b'\x12\x00')]
assert any('Communication failed' in row for row in s.screen()), 'communication failure not reported'
calls = action(['F5'])
assert calls[0:2] == [('open',), ('read', 0x24f, 1)]
assert calls[2][0:2] == ('write', 0x300) and calls[2][2] == open(
    os.path.join(ROOT, 'build/led.bin'), 'rb').read()
assert calls[3:] == [('exec', 0x300)] + [('delay', 250)] * 18 + [('status', 8)]
assert action(['F5'], allocated=1) == [('open',), ('read', 0x24f, 1)]
assert any('buffers in use' in row for row in s.screen())
for keys, direction in ((['F7'], 0), (['LSHIFT', 'F5'], 1)):
    assert action(keys) == [('open',), ('read', 0x24f, 1),
                            ('write', 0x0e, b'\x12\x00'), ('job', 0xb0, 4),
                            ('poke', 0x770, direction), ('run', 0x300, 4, 0)]
assert action(['F7'], result=3) == [('open',), ('read', 0x24f, 1),
                                    ('write', 0x0e, b'\x12\x00'), ('job', 0xb0, 4)]
assert any('Track 18 seek failed: job $03' in row for row in s.screen())
assert any('Check for a readable disk' in row for row in s.screen())
assert s.m.m[lbl['mech_result']] == 2
action(['F7'], result=8)
assert s.m.m[lbl['mech_result']] == 4
assert action(['LSHIFT', 'F1']) == [('open',), ('read', 0x24f, 1),
                                     ('poke', 0x770, 2), ('run', 0x300, 4, 0)]
assert action(['F7'], allocated=1) == [('open',), ('read', 0x24f, 1)]
action(['LSHIFT', 'F1'])
assert any('Motor pulse' in row for row in s.screen())
action(['F7'])
assert any('Half-step outward and return' in row for row in s.screen())
action(['LSHIFT', 'F5'])
assert any('Half-step inward and return' in row for row in s.screen())
s.m.m[lbl['found']] = 15
before = s.screen()[:23]
for key, unit in (('9', 9), ('0', 10), ('1', 11), ('8', 8)):
    assert action([key]) == []
    assert s.m.m[lbl['drv_dev']] == unit
    assert s.screen()[:23] == before
    index = unit - 8
    for drive in range(4):
        pos = 0x400 + 23 * 40 + 6 + drive * 6
        assert bool(s.m.m[pos] & 0x80) == (drive == index)
        assert s.m.m[0xd800 + 23 * 40 + 6 + drive * 6] == 1
s.m.m[lbl['found']] = 1
s.down = set()
s.run_cycles(20_000)
s.m.m[lbl['testkey']] = ord('9')
s.run_cycles(1_000_000)
assert s.m.m[lbl['drv_dev']] == 9
assert s.screen()[0] == 'Head Exerciser'
assert s.screen()[24] == 'No drive at selected unit.'
s.m.m[lbl['testkey']] = ord('8')
s.run_until(lbl['head_loop'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 8
s.m.m[lbl['found']] = 3
s.down = set()
s.run_cycles(20_000)
s.m.m[lbl['testkey']] = ord('M')
s.run_until(lbl['manual_prompt'], limit=s.m.cycles + 5_000_000)
assert any('Manual Half-Track Exerciser' in row for row in s.screen()), s.screen()
s.m.m[lbl['testkey']] = ord('9')
s.m.step()
s.run_until(lbl['manual_prompt'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 9
s.m.m[lbl['testkey']] = ord('8')
s.m.step()
s.run_until(lbl['manual_prompt'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('Q')
s.m.step()
s.run_until(lbl['head_loop'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('K')
s.run_until(lbl['reverse_done'], limit=s.m.cycles + 50_000_000)
s.run_until(lbl['head_loop'], limit=s.m.cycles + 5_000_000)
rows = s.screen()
assert rows[0] == 'Head Exerciser' and any('Reverse knock' in row for row in rows), rows
assert any('Communication failed' in row for row in rows), rows
assert not any('Y starts' in row for row in rows)
s.m.m[lbl['testkey']] = ord('9')
s.m.step()
s.run_until(lbl['head_loop'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 9
s.m.m[lbl['testkey']] = ord('8')
s.m.step()
s.run_until(lbl['head_loop'], limit=s.m.cycles + 5_000_000)
assert action(['LSHIFT', 'F7'], exits=True) == []
print('PASS head keys, seek parameters, errors and exit')

overlay = open(os.path.join(ROOT, 'build/overlay.bin'), 'rb').read()

def with_overlay():
    t = Sys()
    t.m.m[0x1000:0x1000 + len(overlay)] = overlay
    return t

# The disk baseline attempts both directions and counts any failure, since a
# readable disk is required there.
for results, expected_calls, expected_failures in (
    ([0, 0], [0, 1], 0), ([2], [0], 1), ([0, 2], [0, 1], 1),
    ([1], [0], 1), ([0, 3], [0, 1], 1), ([4], [0], 1),
):
    t = with_overlay()
    m = t.m
    m.m[lbl['nfail']] = 0
    m.pc = lbl['baseline_half']
    m.push(0x1f)
    m.push(0xff)
    calls = []
    while m.pc != 0x2000:
        if m.pc == lbl['head_mech']:
            calls.append(m.a)
            result = results[len(calls) - 1]
            m.m[lbl['mech_result']] = result
            m.c = int(result != 0)
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 1_000_000
    assert calls == expected_calls and m.m[lbl['nfail']] == expected_failures
print('PASS disk baseline half-step sequence and failure accounting')

# Disk baseline: initialization, BAM sector, seeks, half-steps and sensors.
def disk_baseline(init=None, fetch=None, fmt=0x41):
    t = with_overlay()
    m = t.m
    m.m[lbl['found']] = 1
    m.m[lbl['drv_dev']] = 8
    m.pc = lbl['run_baseline_disk']
    m.push(0x1f)
    m.push(0xff)
    calls = []
    while m.pc != lbl['key_wait']:
        if m.pc == lbl['sector_init']:
            calls.append('init')
            if init:
                m.m[lbl['sector_state']] = init
            m.c = int(bool(init))
            m.o_RTS('imp', None)
        elif m.pc == lbl['sector_fetch']:
            calls.append(('fetch', m.m[lbl['track']], m.m[lbl['sector']]))
            if fetch:
                m.m[lbl['sector_state']] = fetch
                m.m[lbl['joberr']] = 5
            m.m[lbl['sector_data'] + 2] = fmt
            m.c = int(bool(fetch))
            m.o_RTS('imp', None)
        elif m.pc == lbl['head_seek']:
            calls.append(('seek', m.a))
            m.o_RTS('imp', None)
        elif m.pc == lbl['baseline_half']:
            calls.append('half')
            m.o_RTS('imp', None)
        elif m.pc == lbl['sensors']:
            calls.append('sensors')
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 2_000_000, hex(m.pc)
    return t, calls

t, calls = disk_baseline()
assert calls == ['init', ('fetch', 18, 0), ('seek', 18), ('seek', 35), ('seek', 1),
                 'half', 'sensors'], calls
assert t.m.m[lbl['nfail']] == 0 and any('Baseline passed' in r for r in t.screen())
assert any('Baseline (Disk Required)' in r for r in t.screen())
t, calls = disk_baseline(fmt=0x00)
assert t.m.m[lbl['nfail']] == 1 and calls[-1] == 'sensors', calls
assert any('Not a 1541 format disk' in r for r in t.screen())
t, calls = disk_baseline(init=4)
assert calls == ['init'] and t.m.m[lbl['nfail']] == 1
assert any('Disk initialization failed' in r for r in t.screen())
t, calls = disk_baseline(fetch=2)
assert calls == ['init', ('fetch', 18, 0)] and t.m.m[lbl['nfail']] == 1
assert any('Read failed: job $05' in r for r in t.screen())
assert any('Check(s) failed' in r for r in t.screen())
print('PASS disk baseline sequence, failures and summaries')

# Sensor read failures must not be silently treated as a successful baseline.
for failed in (False, True):
    t = Sys()
    m = t.m
    m.pc = lbl['sensors']
    m.push(0x1f)
    m.push(0xff)
    while m.pc != 0x2000:
        if m.pc == lbl['drv_read']:
            m.m[lbl['drv_buf']] = 0x10
            m.c = int(failed)
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 1_000_000
    assert m.m[lbl['nfail']] == int(failed)
    assert any('Communication failed' in row for row in t.screen()) == failed
print('PASS baseline sensor communication failure accounting')

for status, failed, summary in (
    (b'00,OK,00,00\0', False, ''), (b'73,STARTUP,00,00\0', False, ''),
    (b'74,NOT READY,00,00\0', False, ''),
    (b'21,READ ERROR,18,00\0', True, '21'), (b'\0', True, 'empty'),
):
    t = Sys()
    m = t.m
    m.m[lbl['found']] = 1
    m.m[lbl['drv_dev']] = 8
    m.pc = lbl['run_baseline']
    while m.pc != lbl['rom_test']:
        if m.pc == lbl['c64_ramtest']:
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['iec_lines']:
            m.a = 0xc0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_open15']:
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_status']:
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        assert m.cycles < 1_000_000
    assert m.m[lbl['nfail']] == int(failed)
    assert t.screen()[24] == status.rstrip(b'\0').decode()
    assert any('Drive DOS' in row for row in t.screen()[:23])
    assert failed or not any(status[:2].decode() in row for row in t.screen()[:23])
    assert m.m[lbl['baseline_dos']] == (status[0] if failed else 0)
    if failed:
        m.pc = lbl['bl_summary']
        t.run_until(lbl['key_wait'], limit=m.cycles + 1_000_000)
        assert any('Initial DOS status: ' + summary in row for row in t.screen()), t.screen()
print('PASS baseline preserves initial DOS error and last status')

for failures, skipped, message in ((0, 0, 'Baseline passed'),
                                   (0, 1, 'Checks OK; some skipped'),
                                   (1, 1, 'Check(s) failed')):
    t = Sys()
    m = t.m
    m.m[lbl['nfail']] = failures
    m.m[lbl['baseline_skipped']] = skipped
    m.pc = lbl['bl_summary']
    t.run_until(lbl['key_wait'], limit=1_000_000)
    assert any(message in row for row in t.screen()), t.screen()
print('PASS baseline distinguishes failures, skipped checks and completed checks')

# Printing across the content boundary must not touch the footer.
t = Sys()
m = t.m
m.m[lbl['vid_top']] = 1
m.m[lbl['vid_row']] = 22
m.m[lbl['vid_col']] = 39
m.m[0x400 + 23 * 40:0x400 + 25 * 40] = bytes([ord('!')]) * 80
addr = lbl['vid_pstr']
m.m[0x3000:0x3007] = bytes((0x20, addr & 0xff, addr >> 8, ord('X'), ord('Y'), ord('Z'), 0))
m.pc = 0x3000
t.run_until(0x3007, limit=1_000_000)
assert t.screen()[21].endswith('X') and t.screen()[22].startswith('YZ'), t.screen()
assert m.m[0x400 + 23 * 40:0x400 + 25 * 40] == bytes([ord('!')]) * 80
print('PASS inline text remains intact when scrolling during printing')

s.down = set()
s.run_cycles(20_000)
s.down = {'V'}
s.run_until(lbl['sector_loop'], limit=s.m.cycles + 5_000_000)

def sector_action(key, status=b'00, OK,00,00\0', result=1, allocated=0):
    s.down = set()
    s.run_cycles(20_000)
    s.down = {key}
    calls = []
    end = s.m.cycles + 5_000_000
    while True:
        m = s.m
        if m.pc in (lbl['drv_open15'], lbl['drv_init_disk']):
            if m.pc == lbl['drv_init_disk']:
                m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_write']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
            calls.append(('write', addr, bytes(m.m[src:src + length])))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_job']:
            calls.append(('job', m.a, m.x))
            m.m[lbl['job_res']] = result
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            calls.append(('read', addr, m.a))
            if addr == 0x24F:
                m.m[lbl['drv_buf']] = allocated
            else:
                start = addr - 0x300
                m.m[lbl['drv_buf']:lbl['drv_buf'] + 128] = bytes(range(start, start + 128))
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc == lbl['sector_loop']:
            return calls
        if m.cycles > end:
            raise Halt('sector action did not return, pc=%04X' % m.pc)

calls = sector_action('R')
assert calls == [('read', 0x24F, 1), ('write', 6, b'\x12\x00'), ('job', 0x80, 0),
                 ('read', 0x300, 128), ('read', 0x380, 128)], calls
assert s.m.m[lbl['sector_data']:lbl['sector_data'] + 256] == bytes(range(256))
assert sector_action('9') == []
assert s.m.m[lbl['drv_dev']] == 9
assert any('Press R to read' in r for r in s.screen()), s.screen()
s.m.m[lbl['testkey']] = ord('8')
s.m.step()
s.run_until(lbl['sector_loop'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 8
calls = sector_action('R')
for page in range(4):
    assert any('%02X: %02X %02X' % (page * 64, page * 64, page * 64 + 1) in row
               for row in s.screen()), 'wrong sector page %d' % page
    sector_action('N')
sector_action('U')
sector_action('A')
assert any('Track 17  Sector 20' in row for row in s.screen())
sector_action('T')
sector_action('A')
assert any('Track 18  Sector 18' in row for row in s.screen())
for _ in range(7):
    sector_action('T')
sector_action('A')
assert any('Track 25  Sector 17' in row for row in s.screen())
for _ in range(6):
    sector_action('T')
sector_action('A')
assert any('Track 31  Sector 16' in row for row in s.screen())
assert sector_action('R', result=3) == [('read', 0x24F, 1), ('write', 6, b'\x1f\x10'), ('job', 0x80, 0)]
assert any('DOS job error $03' in row for row in s.screen())
assert sector_action('R', status=b'74, DRIVE NOT READY,00,00\0') == [('read', 0x24F, 1)]
assert any('Disk initialization failed' in row for row in s.screen())
assert any('Check disk and drive; retry' in row for row in s.screen())
assert sector_action('R', allocated=1) == [('read', 0x24F, 1)]
assert any('Drive buffers in use' in row for row in s.screen())
sector_action('M')
for _ in range(5):
    sector_action('T')
sector_action('A')
assert any('Track 36  Sector 20' in row for row in s.screen())
assert sector_action('R')[:3] == [('read', 0x24F, 1), ('write', 6, b'\x24\x14'),
                                  ('job', 0x80, 0)]
sector_action('M')
assert any('Track 35  Sector 0' in row for row in s.screen())
print('PASS sector geometry, 256-byte reads, pages and errors')

s.down = set()
s.run_cycles(20_000)
s.down = {'Q'}
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.down = set()
s.run_cycles(20_000)
s.down = {'E'}
jobs = []
header = None
end = s.m.cycles + 100_000_000
while True:
    m = s.m
    if m.pc in (lbl['drv_open15'], lbl['drv_init_disk']):
        s.down = set()
        if m.pc == lbl['drv_init_disk']:
            status = b'00, OK,00,00\0'
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_read']:
        addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
        assert (addr, m.a) == (0x24F, 1)
        m.m[lbl['drv_buf']] = 0
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_write']:
        src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
        addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
        length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
        assert (addr, length) == (6, 2)
        header = tuple(m.m[src:src + length])
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_job']:
        assert (m.a, m.x) == (0x80, 0)
        jobs.append(header)
        m.m[lbl['job_res']] = 3 if header in ((1, 0), (35, 16)) else 1
        m.c = 0
        m.o_RTS('imp', None)
    else:
        m.step()
    if m.pc == lbl['key_wait'] and any('Scan complete' in row for row in s.screen()):
        break
    if m.cycles > end:
        raise Halt('disk scan did not finish, pc=%04X' % m.pc)
expected = [(t, sec) for t in range(1, 36)
            for sec in range(21 if t <= 17 else 19 if t <= 24 else 18 if t <= 30 else 17)]
assert jobs == expected, 'scan did not visit exactly the 683 standard sectors'
assert any('Bad sectors: $0002' in row for row in s.screen()), 'bad-sector count incorrect'
s.m.m[lbl['testkey']] = ord('9')
s.run_cycles(1_000_000)
assert s.m.m[lbl['drv_dev']] == 9
assert any('R scans' in row for row in s.screen())
assert not any('Bad sectors:' in row for row in s.screen())
s.m.m[lbl['testkey']] = ord('8')
s.run_cycles(1_000_000)
assert s.m.m[lbl['drv_dev']] == 8
print('PASS scan visits all 683 sectors and counts injected errors')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.down = set()
s.run_cycles(20_000)
s.down = {'E'}
jobs = 0
end = s.m.cycles + 10_000_000
while True:
    m = s.m
    if m.pc in (lbl['drv_open15'], lbl['drv_init_disk'], lbl['drv_write'], lbl['drv_read']):
        s.down = set()
        if m.pc == lbl['drv_init_disk']:
            status = b'00, OK,00,00\0'
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
        if m.pc == lbl['drv_read']:
            m.m[lbl['drv_buf']] = 0
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_job']:
        jobs += 1
        m.m[lbl['job_res']] = 1
        if jobs == 3:
            m.m[lbl['testkey']] = ord('Q')
        m.c = 0
        m.o_RTS('imp', None)
    else:
        m.step()
    if m.pc == lbl['key_wait'] and any('Scan cancelled' in row for row in s.screen()):
        break
    if m.cycles > end:
        raise Halt('disk scan did not cancel, pc=%04X' % m.pc)
assert jobs == 3, 'scan continued after cancellation'
print('PASS scan cancellation after current sector')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('G')
jobs = []
header = None
end = s.m.cycles + 200_000_000
while True:
    m = s.m
    if m.pc in (lbl['drv_open15'], lbl['drv_init_disk']):
        if m.pc == lbl['drv_init_disk']:
            status = b'00, OK,00,00\0'
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_read']:
        m.m[lbl['drv_buf']] = 0
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_write']:
        src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
        header = tuple(m.m[src:src + 2])
        m.c = 0
        m.o_RTS('imp', None)
    elif m.pc == lbl['drv_job']:
        jobs.append(header)
        m.m[lbl['job_res']] = 1
        m.c = 0
        m.o_RTS('imp', None)
    else:
        m.step()
    if m.pc == lbl['scan_wait']:
        break
    if m.cycles > end:
        raise Halt('1571 disk scan did not finish, pc=%04X' % m.pc)
expected = [(t, sec) for t in range(1, 71)
            for sec in range(21 if (t - 1) % 35 + 1 <= 17 else
                             19 if (t - 1) % 35 + 1 <= 24 else
                             18 if (t - 1) % 35 + 1 <= 30 else 17)]
assert jobs == expected and len(jobs) == 1366
assert any('Bad sectors: $0000' in row for row in s.screen())
print('PASS 1571 scan visits all 1366 sectors in two-sided geometry')

# Read the directory via the real DOS channel protocol, stubbing IEC primitives.
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.down = set()
s.run_cycles(20_000)

def listing():
    lines = [(0, b'\x12"TEST"\x92'),
             (1234, b' "FIRST" PRG'),
             (65535, b' "OPEN" *SEQ<')]
    lines += [(n, (' "FILE%d" PRG' % n).encode()) for n in range(3, 35)]
    lines.append((664, b'BLOCKS FREE.'))
    return (b'\x01\x04' + b''.join(
        b'\x01\x01' + number.to_bytes(2, 'little') + text + b'\0'
        for number, text in lines) + b'\0\0')

dir_stream = listing()
dir_pos = 0
dir_calls = []
dir_status = b'00, OK,00,00\0'
dir_failure = None
dir_allocated = 0
dir_status_failures = 2
dir_status_calls = 0

def run_directory(target):
    global dir_pos, dir_status_calls, dir_status_failures
    end = s.m.cycles + 20_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            s.down = set()
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_status']:
            dir_status_calls += 1
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(dir_status)] = dir_status
            m.c = int(dir_status_failures > 0)
            if dir_status_failures:
                dir_status_failures -= 1
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert (addr, m.a) == (0x24f, 1)
            m.m[lbl['drv_buf']] = dir_allocated
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc in tuple(lbl[name] for name in (
                'drv_init_disk', 'drv_command', 'drv_write', 'drv_job')):
            raise AssertionError('directory invoked DOS command or raw disk job')
        elif m.pc == lbl['iec_in']:
            dir_calls.append(('in',))
            m.c = int(dir_failure == 'read')
            if not m.c:
                assert dir_pos < len(dir_stream), 'read beyond directory EOF'
                m.a = dir_stream[dir_pos]
                dir_pos += 1
                m.m[lbl['iec_eoi']] = 0x80 if dir_pos == len(dir_stream) else 0
            m.o_RTS('imp', None)
        else:
            name = next((name for name in ('iec_listen', 'iec_second', 'iec_out_eoi',
                                           'iec_unlisten', 'iec_talk', 'iec_tksa',
                                           'iec_untalk', 'iec_abort')
                         if m.pc == lbl[name]), None)
            if name:
                dir_calls.append((name, m.a, m.m[lbl['drv_dev']]))
                if name == 'iec_out_eoi' and m.a == ord('$'):
                    dir_pos = 0
                m.c = int(name == dir_failure)
                m.o_RTS('imp', None)
            else:
                m.step()
        if m.pc == lbl[target]:
            return
        if m.cycles > end:
            raise Halt('directory did not reach %s, pc=%04X' % (target, m.pc))

s.down = {'D'}
run_directory('directory_loop')
assert dir_status_calls == 3 and dir_status_failures == 0
assert [entry for entry in dir_calls if entry[0] == 'iec_out_eoi'] == [
    ('iec_out_eoi', ord('$'), 8)], dir_calls
assert ('iec_second', 0xf0, 8) in dir_calls
assert ('iec_tksa', 0x60, 8) in dir_calls
assert any('1234  "FIRST" PRG' in r for r in s.screen()), s.screen()
assert any('65535  "OPEN" *SEQ<' in r for r in s.screen()), s.screen()
assert any('FILE20' in r for r in s.screen()) and not any('FILE21' in r for r in s.screen())
assert any('N next page' in r for r in s.screen()) and s.screen()[22].startswith(' N next page')
assert s.screen()[23].startswith('Drive 0(8)')
s.m.m[lbl['testkey']] = ord('N')
run_directory('dir_done_wait')
assert any('FILE34' in r for r in s.screen()), s.screen()
assert any('664 BLOCKS FREE.' in r for r in s.screen()), s.screen()
assert ('iec_second', 0xe0, 8) in dir_calls
s.m.m[lbl['testkey']] = ord('9')
run_directory('directory_loop')
assert s.m.m[lbl['drv_dev']] == 9
assert any('FIRST' in r for r in s.screen()) and not any('FILE34' in r for r in s.screen())
s.m.m[lbl['testkey']] = ord('8')
run_directory('directory_loop')
assert s.m.m[lbl['drv_dev']] == 8
assert ('iec_second', 0xe0, 9) in dir_calls
s.m.m[lbl['testkey']] = ord('Q')
run_directory('menu_wait')
assert ('iec_second', 0xe0, 8) in dir_calls

for status, failure, stream, expected in (
    (b'21, READ ERROR,18,00\0', None, listing(), 'Directory open failed'),
    (b'00, OK,00,00\0', 'read', listing(), 'Communication failed'),
    (b'00, OK,00,00\0', 'iec_out_eoi', listing(), 'Communication failed'),
    (b'00, OK,00,00\0', None, b'\x01\x04\x01', 'Invalid or truncated directory'),
    (b'00, OK,00,00\0', None, b'\x01\x04\x01\x01\x00\x00' + b'A' * 256,
     'Invalid or truncated directory'),
):
    dir_status, dir_failure, dir_stream = status, failure, stream
    before = len(dir_calls)
    s.m.m[lbl['testkey']] = ord('D')
    s.m.step()
    run_directory('dir_wait')
    assert any(expected in r for r in s.screen()), (expected, s.screen())
    assert ('iec_second', 0xe0, 8) in dir_calls[before:]
    s.m.m[lbl['testkey']] = 0x20
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
dir_status, dir_failure, dir_stream = b'00, OK,00,00\0', None, listing()
s.m.m[lbl['testkey']] = ord('D')
s.m.step()
dir_status_failures = 8
prior_status_calls = dir_status_calls
run_directory('dir_wait')
assert dir_status_calls - prior_status_calls == 8
assert any('Communication failed' in row for row in s.screen())
assert ('iec_second', 0xe0, 8) in dir_calls
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('D')
s.m.step()
dir_allocated = 1
prior_calls = len(dir_calls)
run_directory('dir_wait')
assert any('buffers in use' in r for r in s.screen()), s.screen()
assert not any(c[0] == 'iec_out_eoi' for c in dir_calls[prior_calls:])
dir_allocated = 0
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
print('PASS normal directory channel, paging, close, drive selection and errors')

s.m.m[lbl['testkey']] = ord('C')
s.run_until(lbl['command_loop'], limit=s.m.cycles + 5_000_000)
commands = []

def command_key(key, target, comm_error=False):
    s.m.m[lbl['testkey']] = key
    s.m.step()
    end = s.m.cycles + 5_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            m.c = int(comm_error)
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_command']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
            commands.append(bytes(m.m[src:src + length]))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_wait_status']:
            assert m.a == 120
            status = b'00, OK,00,00\0'
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc == lbl[target]:
            return
        if m.cycles > end:
            raise Halt('command console did not reach %s, pc=%04X' % (target, m.pc))

command_key(0x0d, 'command_loop')
command_key(0x85, 'command_loop')
assert any('>' in row for row in s.screen())
command_key(0x14, 'command_loop')
for key in b'IX':
    command_key(key, 'command_loop')
command_key(0x14, 'command_loop')
command_key(0x0d, 'command_confirm')
assert not commands, 'command sent before confirmation'
command_key(ord('9'), 'command_loop')
assert s.m.m[lbl['drv_dev']] == 9 and not commands
command_key(ord('8'), 'command_loop')
assert s.m.m[lbl['drv_dev']] == 8 and not commands
command_key(0x0d, 'command_confirm')
command_key(ord('N'), 'command_loop')
assert not commands, 'cancelled command was sent'
command_key(0x0d, 'command_confirm')
command_key(ord('Y'), 'key_wait')
assert commands == [b'I'], commands
assert any('DOS status: 00, OK' in r for r in s.screen()), s.screen()
s.m.m[lbl['testkey']] = ord('9')
s.m.step()
s.run_until(lbl['command_loop'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 9
for key in b'8901':
    s.m.m[lbl['testkey']] = 0x86
    s.run_cycles(100_000)
    command_key(key, 'command_loop')
    assert s.m.m[lbl['drv_dev']] == 9
command_key(0x0d, 'command_confirm')
assert commands == [b'I']
command_key(ord('Y'), 'key_wait')
assert commands == [b'I', b'8901']
assert s.m.m[lbl['drv_dev']] == 9
s.m.m[lbl['testkey']] = ord('8')
s.m.step()
s.run_until(lbl['command_loop'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 8
print('PASS command editing, explicit confirmation and returned status')

s.m.m[lbl['testkey']] = 0x03
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

# A drive change while confirming restarts the warning and resets geometry.
s.m.m[lbl['testkey']] = ord('F')
s.run_until(lbl['format_confirm'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('B')
s.m.step()
s.run_until(lbl['format_confirm'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('9')
s.m.step()
s.run_until(lbl['format_confirm'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 9
assert any('Verify tracks 1-35' in r for r in s.screen()), s.screen()
s.m.m[lbl['testkey']] = ord('8')
s.m.step()
s.run_until(lbl['format_confirm'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 8
s.m.m[lbl['testkey']] = ord('N')
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

def format_test(answer, status=b'00, OK,00,00\0', allocated=0, fail_job=None,
                cancel_after=None, two_sided=False):
    s.m.m[lbl['testkey']] = ord('F')
    s.m.step()
    s.run_until(lbl['format_confirm'], limit=s.m.cycles + 5_000_000)
    if two_sided:
        s.m.m[lbl['testkey']] = ord('B')
        s.m.step()
        s.run_until(lbl['format_confirm'], limit=s.m.cycles + 5_000_000)
        assert any('Verify tracks 1-70' in row for row in s.screen())
    s.m.m[lbl['testkey']] = answer
    calls = []
    header = None
    jobs = []
    end = s.m.cycles + 300_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            calls.append('open')
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert (addr, m.a) == (0x24f, 1)
            calls.append('allocation')
            m.m[lbl['drv_buf']] = allocated
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_command']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            length = m.m[lbl['drv_len']]
            calls.append(bytes(m.m[src:src + length]))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_wait_status']:
            assert m.a == 120
            calls.append('status')
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_write']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert (addr, m.m[lbl['drv_len']]) == (6, 2)
            header = tuple(m.m[src:src + 2])
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_job']:
            assert m.x == 0
            jobs.append((header, m.a))
            m.m[lbl['job_res']] = 8 if fail_job == jobs[-1] else 1
            if cancel_after and len(jobs) == cancel_after:
                m.m[lbl['testkey']] = ord('Q')
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc == lbl['format_wait'] or m.pc == lbl['menu_wait']:
            return calls, jobs
        if m.cycles > end:
            raise Halt('format did not finish, pc=%04X' % m.pc)

calls, jobs = format_test(ord('N'))
assert not calls and not jobs
calls, jobs = format_test(ord('Y'))
assert calls == ['open', 'allocation', b'N:DIAGNOSTIC,DI', 'status']
expected = [(t, sec) for t in range(1, 36)
            for sec in range(21 if t <= 17 else 19 if t <= 24 else 18 if t <= 30 else 17)]
assert jobs == [(header, job) for header in expected for job in (0x80, 0x90, 0xa0)]
assert any('Tracks 1-35 verified' in r for r in s.screen()), s.screen()
print('PASS confirmed format reads, writes and verifies all 683 sectors')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
calls, jobs = format_test(ord('Y'), two_sided=True)
expected = [(t, sec) for t in range(1, 71)
            for sec in range(21 if (t - 1) % 35 + 1 <= 17 else
                             19 if (t - 1) % 35 + 1 <= 24 else
                             18 if (t - 1) % 35 + 1 <= 30 else 17)]
assert calls == ['open', 'allocation', b'N:DIAGNOSTIC,DI', 'status']
assert jobs == [(header, job) for header in expected for job in (0x80, 0x90, 0xa0)]
assert any('Tracks 1-70 verified' in r for r in s.screen())
print('PASS confirmed two-sided format verifies all 1366 sectors')

for status, allocated, fail_job, expected_text in (
    (b'26, WRITE PROTECT ON,00,00\0', 0, None, 'WRITE PROTECT ON'),
    (b'00, OK,00,00\0', 1, None, 'buffers in use'),
    (b'00, OK,00,00\0', 0, ((1, 0), 0x90), 'write job error $08'),
    (b'00, OK,00,00\0', 0, ((1, 0), 0xa0), 'verify job error $08'),
):
    s.m.m[lbl['testkey']] = 0x20
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    calls, jobs = format_test(ord('Y'), status, allocated, fail_job)
    assert any(expected_text in r for r in s.screen()), (expected_text, s.screen())
    if allocated:
        assert calls == ['open', 'allocation'] and not jobs
    elif status[0:2] != b'00':
        assert not jobs
    else:
        assert jobs[-1] == fail_job
print('PASS format protection, busy buffers and job failure paths')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
calls, jobs = format_test(ord('Y'), two_sided=True, fail_job=((36, 0), 0xa0))
assert jobs[-1] == ((36, 0), 0xa0)
assert any('T36 S0 verify job error $08' in row for row in s.screen())
print('PASS two-sided verification stops on side-2 errors')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
calls, jobs = format_test(ord('Y'), cancel_after=3)
assert calls == ['open', 'allocation', b'N:DIAGNOSTIC,DI', 'status']
assert jobs == [((1, 0), code) for code in (0x80, 0x90, 0xa0)]
assert 'Verification cancelled' in ' '.join(s.screen()), s.screen()
print('PASS format verification cancellation after a complete sector')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('7')
s.run_until(lbl['mode1571_loop'], limit=s.m.cycles + 5_000_000)

def mode_key(key, allocated=0):
    s.m.m[lbl['testkey']] = key
    s.m.step()
    calls = []
    end = s.m.cycles + 5_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            calls.append('open')
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert (addr, m.a) == (0x24f, 1)
            calls.append('allocation')
            m.m[lbl['drv_buf']] = allocated
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_command']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            calls.append(bytes(m.m[src:src + m.m[lbl['drv_len']]]))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_wait_status']:
            assert m.a == 8
            calls.append('status')
            status = b'00, OK,00,00\0'
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
            m.c = 0
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc == lbl['mode1571_loop']:
            return calls
        if m.cycles > end:
            raise Halt('1571 mode control did not return')

for key, command in zip(b'ABCD', (b'U0>M1', b'U0>M0', b'U0>H0', b'U0>H1')):
    assert mode_key(key) == ['open', 'allocation', command, 'status']
assert mode_key(ord('A'), allocated=1) == ['open', 'allocation']
assert any('buffers in use' in row for row in s.screen())
assert mode_key(ord('9')) == []
assert s.m.m[lbl['drv_dev']] == 9
assert not any('buffers in use' in row for row in s.screen())
assert mode_key(ord('8')) == []
assert s.m.m[lbl['drv_dev']] == 8
print('PASS 1571 mode and side commands and buffer guard')

# CIA probing is gated by both halves of a known 1570/1571 ROM.
import binascii

s.m.m[lbl['testkey']] = ord('Q')
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

def cia_test(upper, lower, allocated=0, fail_payload=None, sample=None):
    s.m.m[lbl['testkey']] = ord('6')
    s.m.step()
    calls = []
    start_page = None
    end = s.m.cycles + 20_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            calls.append('open')
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert (addr, m.a) == (0x24f, 1)
            calls.append('allocation')
            m.m[lbl['drv_buf']] = allocated
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_write']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            assert addr == 0x770
            start_page = m.m[src]
            calls.append(('rom', start_page))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_run']:
            length = m.m[lbl['run_nres']]
            if length == 16:
                path = upper if start_page == 0xc0 else lower
                data = open(os.path.join(ROOT, 'DRIVES', path), 'rb').read()
                base = 0x4000 if start_page == 0xc0 else 0
                crc = b''.join(binascii.crc_hqx(data[base+i:base+i+2048], 0xffff)
                               .to_bytes(2, 'little') for i in range(0, 16384, 2048))
                m.m[lbl['drv_buf'] + 1:lbl['drv_buf'] + 17] = crc
                m.c = int(fail_payload == start_page)
            else:
                assert length == 12
                calls.append('cia')
                result = sample if sample is not None else bytes((
                    0xa5, 1, 0, 0x34, 0x12, 0x78, 0x56,
                    0x12, 0x56, 0x78, 0x56, 1, 0))
                m.m[lbl['drv_buf']:lbl['drv_buf'] + len(result)] = result
                m.c = int(fail_payload == 'cia')
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc in (lbl['cia_wait'], lbl['cia_active_prompt']):
            return calls
        if m.cycles > end:
            raise Halt('CIA diagnostic did not finish, pc=%04X' % m.pc)

rom1570 = 'dos1570-315090-01.bin'
rom1571 = 'dos1571-310654-05.bin'
romcr = 'dos1571cr-318047-01.bin'
for upper, lower, expected in (
    (rom1570, rom1570, True), (rom1571, rom1571, True),
    (rom1571, rom1570, False), (romcr, romcr, False),
):
    calls = cia_test(upper, lower)
    assert ('cia' in calls) == expected, calls
    if expected:
        assert any('Timer A: $1234 -> $5612' in row for row in s.screen()), s.screen()
        assert any('Timer B: $5678 -> $5678' in row for row in s.screen()), s.screen()
        assert any('A: changed  B: stopped' in row for row in s.screen()), s.screen()
        assert any('Clock sampled A: CPU  B: CPU' in row for row in s.screen()), s.screen()
        assert any('unchanged is inconclusive' in row for row in s.screen()), s.screen()
    else:
        assert any('unsupported ROM' in row for row in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = 0x20
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
samples = (
    (bytes((0xa5, 1, 1, 1, 2, 3, 4, 1, 2, 3, 4, 1, 1)),
     'A: unchanged  B: unchanged'),
    (bytes((0xa5, 0, 1, 1, 2, 3, 4, 5, 6, 3, 5, 1, 1)),
     'A: control changed  B: changed'),
)
for sample, expected in samples:
    cia_test(rom1571, rom1571, sample=sample)
    assert any(expected in row for row in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = 0x20
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
for control_a, control_b, expected in (
    (0x01, 0x01, 'Clock sampled A: CPU  B: CPU'),
    (0x21, 0x21, 'Clock sampled A: CNT  B: CNT'),
    (0x01, 0x41, 'Clock sampled A: CPU  B: A'),
    (0x21, 0x61, 'Clock sampled A: CNT  B: A+CNT'),
):
    sample = bytes((0xa5, 0, 0, 1, 2, 3, 4, 1, 2, 3, 4, control_a, control_b))
    cia_test(rom1571, rom1571, sample=sample)
    assert any(expected in row for row in s.screen()), s.screen()
    assert any('A: control changed  B: control changed' in row for row in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = 0x20
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
assert cia_test(rom1571, rom1571, allocated=1) == ['open', 'allocation']
assert any('buffers in use' in row for row in s.screen())
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
assert 'cia' in cia_test(rom1571, rom1571, fail_payload='cia')
assert any('Communication failed' in row for row in s.screen())
s.m.m[lbl['testkey']] = ord('9')
s.run_cycles(1_000_000)
assert s.m.m[lbl['drv_dev']] == 9
assert any('R observes' in row for row in s.screen())
assert not any('Communication failed' in row for row in s.screen())
print('PASS CIA ROM gating, output, buffer guard and communication failure')

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

def cia_active(answer, allocated=0, failure=False):
    assert 'cia' in cia_test(rom1571, rom1571)
    s.m.m[lbl['testkey']] = ord('T')
    s.run_until(lbl['cia_active_confirm'], limit=s.m.cycles + 5_000_000)
    assert any('Power-cycle drive after test' in row for row in s.screen())
    s.m.m[lbl['testkey']] = ord(answer)
    calls = []
    end = s.m.cycles + 10_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            calls.append('open')
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            calls.append('allocation')
            m.m[lbl['drv_buf']] = allocated
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_run']:
            calls.append('active')
            src = m.m[lbl['run_src']] | m.m[lbl['run_src'] + 1] << 8
            length = m.m[lbl['run_len']] | m.m[lbl['run_len'] + 1] << 8
            assert bytes(m.m[src:src + length]) == open(
                os.path.join(ROOT, 'build/ciatest.bin'), 'rb').read()
            assert m.m[lbl['run_nres']] == 2 and m.m[lbl['run_wait']] == 1
            m.m[lbl['drv_buf'] + 1] = 5
            m.m[lbl['drv_buf'] + 2] = 0x22
            m.c = int(failure)
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc in (lbl['cia_wait'], lbl['cia_active_wait'], lbl['cia_selected'],
                    lbl['menu_wait']):
            return calls
        if m.cycles > end:
            raise Halt('active CIA test did not finish, pc=%04X' % m.pc)

assert cia_active('N') == []
assert cia_active('9') == []
assert s.m.m[lbl['drv_dev']] == 9
s.m.m[lbl['testkey']] = ord('8')
s.run_cycles(1_000_000)
assert s.m.m[lbl['drv_dev']] == 8
assert any('R observes' in row for row in s.screen())
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
assert cia_active('Y', allocated=1) == ['open', 'allocation']
assert any('buffers in use' in row for row in s.screen())
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
assert cia_active('Y') == ['open', 'allocation', 'active']
assert any('Timer failure bits: $05' in row for row in s.screen())
assert any('Control failure bits: $22' in row for row in s.screen())
assert any('Power-cycle drive before further use' in row for row in s.screen())
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
assert cia_active('Y', failure=True) == ['open', 'allocation', 'active']
assert any('Communication failed' in row for row in s.screen())
assert any('Power-cycle drive before further use' in row for row in s.screen())
s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
print('PASS confirmed CIA timer test, banked payload, buffer guard and recovery warning')
s.m.m[lbl['testkey']] = ord('9')
s.m.step()
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

def validate_run(answer, allocated=0, status=b'00, OK,00,00\0', failure=None):
    s.m.m[lbl['testkey']] = ord('L')
    s.m.step()
    s.run_until(lbl['validate_confirm'], limit=s.m.cycles + 5_000_000)
    assert any('Validate changes the disk' in row for row in s.screen())
    s.m.m[lbl['testkey']] = answer
    calls = []
    end = s.m.cycles + 5_000_000
    while True:
        m = s.m
        if m.pc == lbl['drv_open15']:
            calls.append(('open', m.m[lbl['drv_dev']]))
            m.c = int(failure == 'open')
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert (addr, m.a) == (0x24f, 1)
            calls.append(('allocation',))
            m.m[lbl['drv_buf']] = allocated
            m.c = int(failure == 'read')
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_command']:
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
            calls.append(('command', m.m[lbl['drv_dev']], bytes(m.m[src:src + length])))
            m.c = int(failure == 'command')
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_wait_status']:
            calls.append(('status', m.a))
            m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
            m.c = int(failure == 'status')
            m.o_RTS('imp', None)
        else:
            m.step()
        if m.pc in (lbl['validate_wait'], lbl['menu_wait']):
            return calls
        if m.cycles > end:
            raise Halt('validate did not finish, pc=%04X' % m.pc)

assert validate_run(ord('N')) == []
assert validate_run(0x03) == []
calls = validate_run(ord('Y'))
assert calls == [('open', 9), ('allocation',), ('command', 9, b'V0'), ('status', 120)]
assert any('DOS status: 00, OK' in row for row in s.screen())
for allocated, status, failure, expected, last_call in (
    (1, b'00, OK,00,00\0', None, 'buffers in use', ('allocation',)),
    (0, b'26, WRITE PROTECT ON,00,00\0', None, '26, WRITE PROTECT', ('status', 120)),
    (0, b'00, OK,00,00\0', 'open', 'Communication failed', ('open', 9)),
    (0, b'00, OK,00,00\0', 'read', 'Communication failed', ('allocation',)),
    (0, b'00, OK,00,00\0', 'command', 'Communication failed', ('command', 9, b'V0')),
    (0, b'00, OK,00,00\0', 'status', 'Communication failed', ('status', 120)),
):
    s.m.m[lbl['testkey']] = 0x20
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    calls = validate_run(ord('Y'), allocated, status, failure)
    assert calls[-1] == last_call, calls
    assert any(expected in row for row in s.screen()), s.screen()

s.m.m[lbl['testkey']] = 0x20
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('L')
s.run_until(lbl['validate_confirm'], limit=s.m.cycles + 5_000_000)
s.m.m[lbl['testkey']] = ord('8')
s.m.step()
s.run_until(lbl['validate_confirm'], limit=s.m.cycles + 5_000_000)
assert s.m.m[lbl['drv_dev']] == 8
assert any('Y validates' in row for row in s.screen())
s.m.m[lbl['testkey']] = ord('N')
s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
print('PASS validate confirmation, selection, buffer guard and DOS/error status')

if True:  # the remaining checks cover the overlay-based screens
    bam = bytearray(256)
    bam[2] = 0x41
    bam[0xa2:0xa4] = b'DI'
    counts = [21 if t <= 17 else 19 if t <= 24 else 18 if t <= 30 else 17
              for t in range(1, 36)]
    for t, count in enumerate(counts, 1):
        mask = (1 << count) - 1
        if t == 1:
            mask = 1 | (1 << 20)
        i = 4 + 4 * (t - 1)
        bam[i] = mask.bit_count()
        bam[i + 1:i + 4] = mask.to_bytes(3, 'little')
    bam[4 + 4 * 19] = 0  # Deliberate stored-count mismatch on track 20.

    def run_disk_tool(targets, status=b'00, OK,00,00\0', allocated=0,
                      failure=None, job_result=1, data=None, fail_track=None,
                      cancel_after=None, switch_after=None, table_timeout=False,
                      table_values=None, observed_tracks=None):
        calls = []
        requested_track = None
        end = s.m.cycles + 50_000_000
        while True:
            m = s.m
            if m.pc == lbl['drv_open15']:
                calls.append(('open', m.m[lbl['drv_dev']]))
                m.c = int(failure == 'open')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_init_disk']:
                calls.append(('initialize',))
                m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
                m.c = int(failure == 'initialize')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_read']:
                addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
                calls.append(('read', addr, m.a))
                if addr == 0x24f:
                    m.m[lbl['drv_buf']] = allocated
                else:
                    assert addr in (0x300, 0x380)
                    source = bam if data is None else data
                    if isinstance(source, dict):
                        source = source[requested_track]
                    start = addr - 0x300
                    m.m[lbl['drv_buf']:lbl['drv_buf'] + 128] = source[start:start + 128]
                m.c = int(failure == 'read')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_write']:
                addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
                src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
                length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
                payload = bytes(m.m[src:src + length])
                calls.append(('write', addr, payload))
                if addr == 6 and len(payload) == 2:
                    requested_track = payload[0]
                m.c = int(failure == 'write')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_job']:
                calls.append(('job', m.a, m.x))
                m.m[lbl['job_res']] = 3 if requested_track == fail_track else job_result
                m.c = int(failure == 'job')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_run']:
                src = m.m[lbl['run_src']] | m.m[lbl['run_src'] + 1] << 8
                length = m.m[lbl['run_len']] | m.m[lbl['run_len'] + 1] << 8
                addr = m.m[lbl['run_addr']] | m.m[lbl['run_addr'] + 1] << 8
                calls.append(('run', addr, m.m[lbl['run_wait']], m.m[lbl['run_nres']],
                              bytes(m.m[src:src + length])))
                m.m[lbl['drv_buf'] + 17:lbl['drv_buf'] + 26] = bytes((7, 2, 4, 0, 1, 0, 8, 3, 8))
                m.m[lbl['drv_buf'] + 27:lbl['drv_buf'] + 30] = bytes((8, 3, 8))
                if table_values and requested_track in table_values:
                    center, center_candidates, between, between_candidates = table_values[requested_track]
                    m.m[lbl['drv_buf'] + 17] = center
                    m.m[lbl['drv_buf'] + 19] = between
                    m.m[lbl['drv_buf'] + 27] = center_candidates
                    m.m[lbl['drv_buf'] + 29] = between_candidates
                if table_timeout:
                    m.m[lbl['drv_buf'] + 20] = 1
                    m.m[lbl['drv_buf'] + 22] = 2
                m.m[lbl['drv_buf'] + 26] = (
                    observed_tracks.get(requested_track, requested_track)
                    if observed_tracks else requested_track)
                if requested_track == cancel_after:
                    m.m[lbl['testkey']] = ord('Q')
                if requested_track == switch_after:
                    m.m[lbl['testkey']] = ord('9')
                m.c = int(failure == 'run')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_command']:
                src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
                length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
                calls.append(('command', m.m[lbl['drv_dev']], bytes(m.m[src:src + length])))
                m.c = int(failure == 'command')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_wait_status']:
                calls.append(('status', m.a))
                m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
                m.c = int(failure == 'status')
                m.o_RTS('imp', None)
            else:
                m.step()
            if m.pc in targets:
                return calls
            if m.cycles > end:
                raise Halt('disk tool did not finish, pc=%04X' % m.pc)

    s.m.m[lbl['testkey']] = ord('M')
    s.m.step()
    calls = run_disk_tool({lbl['bam_loop']})
    assert calls == [('open', 8), ('read', 0x24f, 1), ('initialize',),
                     ('write', 6, b'\x12\x00'), ('job', 0x80, 0),
                     ('read', 0x300, 128), ('read', 0x380, 128)], calls
    assert any('  1   2  .###################.' in r for r in s.screen()), s.screen()
    assert any('16  21  .....................' in r for r in s.screen()), s.screen()
    assert any('N/P page' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('B')
    s.m.step()
    s.run_until(lbl['bam_loop'], limit=s.m.cycles + 5_000_000)
    assert any('not marked double-sided' in r for r in s.screen()), s.screen()
    for key, expected in ((ord('N'), '20   0  ...................!'),
                          (ord('N'), '35  17  .................'),
                          (ord('P'), '17  21  .....................')):
        s.m.m[lbl['testkey']] = key
        s.m.step()
        s.run_until(lbl['bam_loop'], limit=s.m.cycles + 5_000_000)
        assert any(expected in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('9')
    s.m.step()
    calls = run_disk_tool({lbl['bam_loop']})
    assert calls[0] == ('open', 9)
    assert any('  1   2  .###################.' in r for r in s.screen())
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    for options, message in (
        ({'allocated': 1}, 'buffers in use'),
        ({'status': b'74, DRIVE NOT READY,00,00\0'}, 'Disk initialization failed'),
        ({'failure': 'initialize'}, 'Communication failed'),
        ({'job_result': 3}, 'BAM read failed: job $03'),
        ({'data': bytes(256)}, 'Unsupported BAM format'),
    ):
        s.m.m[lbl['testkey']] = ord('M')
        s.m.step()
        run_disk_tool({lbl['bam_wait']}, **options)
        assert any(message in row for row in s.screen()), s.screen()
        s.m.m[lbl['testkey']] = ord('Q')
        s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    s.m.m[lbl['testkey']] = ord('I')
    s.run_until(lbl['initialize_loop'], limit=s.m.cycles + 5_000_000)
    assert any('I initializes' in row for row in s.screen())
    s.m.m[lbl['testkey']] = ord('8')
    s.m.step()
    s.run_until(lbl['initialize_loop'], limit=s.m.cycles + 5_000_000)
    assert s.m.m[lbl['drv_dev']] == 8
    s.m.m[lbl['testkey']] = ord('I')
    s.m.step()
    calls = run_disk_tool({lbl['initialize_loop']})
    assert calls == [('open', 8), ('read', 0x24f, 1), ('initialize',)], calls
    assert any('DOS status: 00, OK' in row for row in s.screen())
    s.m.m[lbl['testkey']] = ord('I')
    s.m.step()
    calls = run_disk_tool({lbl['initialize_loop']}, allocated=1)
    assert calls == [('open', 8), ('read', 0x24f, 1)], calls
    assert any('buffers in use' in row for row in s.screen())
    s.m.m[lbl['testkey']] = ord('I')
    s.m.step()
    calls = run_disk_tool({lbl['initialize_loop']}, status=b'74, DRIVE NOT READY,00,00\0')
    assert calls[-1] == ('initialize',)
    assert any('Disk initialization failed' in row for row in s.screen())
    s.m.m[lbl['testkey']] = ord('I')
    s.m.step()
    calls = run_disk_tool({lbl['initialize_loop']}, failure='open')
    assert calls == [('open', 8)]
    assert any('Communication failed' in row for row in s.screen())
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    print('PASS BAM bitmap, counts, paging, drive selection, errors and initialization')

    bam71 = bytearray(bam)
    bam71[3] = 0x80
    side2 = bytearray(256)
    for i, count in enumerate(counts):
        mask = (1 << count) - 1
        if i == 0:
            mask = 1 | (1 << 20)
        if i == 34:
            mask = 1
        bam71[0xdd + i] = mask.bit_count()
        side2[i * 3:i * 3 + 3] = mask.to_bytes(3, 'little')
    bam71[0xdd + 19] = 0
    both = {18: bam71, 53: side2}
    s.m.m[lbl['testkey']] = ord('M')
    s.m.step()
    run_disk_tool({lbl['bam_loop']}, data=both)
    s.m.m[lbl['testkey']] = ord('B')
    s.m.step()
    calls = run_disk_tool({lbl['bam_loop']}, data=both)
    assert calls == [('write', 6, b'\x35\x00'), ('job', 0x80, 0),
                     ('read', 0x300, 128), ('read', 0x380, 128)], calls
    assert any('36   2  .###################.' in r for r in s.screen()), s.screen()
    assert any('51  21  .....................' in r for r in s.screen()), s.screen()
    for key, expected in ((ord('N'), '55   0  ...................!'),
                          (ord('N'), '70   1  .################'),
                          (ord('P'), '52  21  .....................')):
        fast = s.m
        fast.m[lbl['testkey']] = key
        fast.step()
        s.run_until(lbl['bam_loop'], limit=fast.cycles + 5_000_000)
        assert any(expected in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('A')
    s.m.step()
    run_disk_tool({lbl['bam_loop']}, data=both)
    assert any('  1   2  .###################.' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('B')
    s.m.step()
    run_disk_tool({lbl['bam_loop']}, data=both)
    s.m.m[lbl['testkey']] = ord('9')
    s.m.step()
    calls = run_disk_tool({lbl['bam_loop']}, data=bam)
    assert calls[0] == ('open', 9)
    assert any('  1   2  .###################.' in r for r in s.screen()), s.screen()
    assert not any('36   2  .###################.' in r for r in s.screen())
    s.m.m[lbl['testkey']] = ord('8')
    s.m.step()
    run_disk_tool({lbl['bam_loop']}, data=both)
    s.m.m[lbl['testkey']] = ord('B')
    s.m.step()
    run_disk_tool({lbl['bam_wait']}, data=both, job_result=3)
    assert any('BAM read failed: job $03' in r for r in s.screen()), s.screen()
    assert not any('36   2  .###################.' in r for r in s.screen())
    s.m.m[lbl['testkey']] = ord('R')
    s.m.step()
    run_disk_tool({lbl['bam_loop']}, data=both)
    s.m.m[lbl['testkey']] = ord('B')
    s.m.step()
    run_disk_tool({lbl['bam_wait']}, data=both, failure='read')
    assert any('Communication failed' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    print('PASS 1571 BAM side selection, 70 tracks, mismatches and read failures')

    def fast_key(key, target):
        s.m.m[lbl['testkey']] = key
        s.m.step()
        s.run_until(lbl[target], limit=s.m.cycles + 5_000_000)

    def fast_entry(name, disk_id):
        s.m.m[lbl['testkey']] = ord('K')
        s.run_until(lbl['fast_name_loop'], limit=s.m.cycles + 5_000_000)
        for key in name:
            fast_key(key, 'fast_name_loop')
        fast_key(13, 'fast_id_loop')
        for key in disk_id:
            fast_key(key, 'fast_id_loop')
        fast_key(13, 'fast_confirm')

    def fast_literal(key, target):
        s.m.m[lbl['testkey']] = 0x86
        s.m.step()
        while s.m.m[lbl['testkey']]:
            s.m.step()
        s.run_until(lbl['key_wait'], limit=s.m.cycles + 5_000_000)
        s.m.m[lbl['testkey']] = key
        s.m.step()
        s.run_until(lbl[target], limit=s.m.cycles + 5_000_000)

    s.m.m[lbl['testkey']] = ord('K')
    s.run_until(lbl['fast_name_loop'], limit=s.m.cycles + 5_000_000)
    fast_key(13, 'fast_name_loop')
    for key in b',:*?':
        fast_key(key, 'fast_name_loop')
    fast_key(ord('A'), 'fast_name_loop')
    fast_key(20, 'fast_name_loop')
    for key in b'8901':
        fast_literal(key, 'fast_name_loop')
    fast_key(13, 'fast_id_loop')
    fast_key(13, 'fast_id_loop')
    fast_literal(ord('9'), 'fast_id_loop')
    fast_key(13, 'fast_id_loop')
    fast_key(20, 'fast_id_loop')
    fast_key(ord('Z'), 'fast_id_loop')
    fast_literal(ord('1'), 'fast_id_loop')
    fast_key(13, 'fast_confirm')
    s.m.m[lbl['testkey']] = ord('Y')
    s.m.step()
    calls = run_disk_tool({lbl['fast_wait']})
    assert ('command', 8, b'N:8901,Z1') in calls, calls
    fast_key(ord('Q'), 'menu_wait')

    for length in range(1, 17):
        name = b'A' * length
        fast_entry(name, b'XY')
        s.m.m[lbl['testkey']] = ord('Y')
        s.m.step()
        calls = run_disk_tool({lbl['fast_wait']})
        assert ('command', 8, b'N:' + name + b',XY') in calls, calls
        fast_key(ord('Q'), 'menu_wait')

    fast_entry(b'TEST', b'AB')
    assert any('All data on disk will be erased' in row for row in s.screen())
    fast_key(ord('N'), 'menu_wait')
    fast_entry(b'LONGNAMEABCDEFGHIJKLMNOP', b'ID')
    s.m.m[lbl['testkey']] = ord('Y')
    s.m.step()
    calls = run_disk_tool({lbl['fast_wait']})
    assert calls == [('open', 8), ('read', 0x24f, 1),
                     ('command', 8, b'N:LONGNAMEABCDEFGH,ID'), ('status', 120)], calls
    assert any('DOS status: 00, OK' in row for row in s.screen())
    fast_key(ord('Q'), 'menu_wait')

    for options, expected, last_call in (
        ({'allocated': 1}, 'buffers in use', ('read', 0x24f, 1)),
        ({'status': b'26, WRITE PROTECT ON,00,00\0'}, 'Format failed: 26, WRITE', ('status', 120)),
        ({'failure': 'command'}, 'Communication failed', ('command', 8, b'N:TEST,ID')),
        ({'failure': 'status'}, 'Communication failed', ('status', 120)),
        ({'failure': 'read'}, 'Communication failed', ('read', 0x24f, 1)),
        ({'failure': 'open'}, 'Communication failed', ('open', 8)),
    ):
        fast_entry(b'TEST', b'ID')
        s.m.m[lbl['testkey']] = ord('Y')
        s.m.step()
        calls = run_disk_tool({lbl['fast_wait']}, **options)
        assert calls[-1] == last_call, calls
        assert any(expected in row for row in s.screen()), s.screen()
        fast_key(ord('Q'), 'menu_wait')

    for stage in ('name', 'id', 'confirm'):
        s.m.m[lbl['testkey']] = ord('K')
        s.run_until(lbl['fast_name_loop'], limit=s.m.cycles + 5_000_000)
        fast_key(ord('T'), 'fast_name_loop')
        if stage != 'name':
            fast_key(13, 'fast_id_loop')
            fast_key(ord('I'), 'fast_id_loop')
        if stage == 'confirm':
            fast_key(ord('D'), 'fast_id_loop')
            fast_key(13, 'fast_confirm')
        fast_key(ord('9'), 'fast_name_loop')
        assert s.m.m[lbl['drv_dev']] == 9
        assert not any('Name: T' in row for row in s.screen())
        fast_key(13, 'fast_name_loop')
        fast_key(ord('B'), 'fast_name_loop')
        fast_key(13, 'fast_id_loop')
        fast_key(ord('X'), 'fast_id_loop')
        fast_key(ord('Y'), 'fast_id_loop')
        fast_key(13, 'fast_confirm')
        s.m.m[lbl['testkey']] = ord('Y')
        s.m.step()
        calls = run_disk_tool({lbl['fast_wait']})
        assert ('command', 9, b'N:B,XY') in calls, calls
        fast_key(ord('8'), 'fast_name_loop')
        assert s.m.m[lbl['drv_dev']] == 8
        fast_key(3, 'menu_wait')
    print('PASS DOS format name/ID, confirmation, drive changes and DOS failures')

    def align_start(**options):
        """Open the alignment check and stop it after the first track."""
        s.down = set()
        s.m.m[lbl['testkey']] = ord('A')
        options.setdefault('cancel_after', 1)
        return run_disk_tool({lbl['alignment_table_keys'], lbl['alignment_wait']}, **options)

    def cell(track):
        index = track - 1
        row, col = (2 + index, 0) if index < 18 else (2 + index - 18, 20)
        return s.screen()[row].ljust(40)[col:col + 15], row, col

    def fmt(track, read, on, between, on_mark=' ', between_mark=' '):
        return '%2d %s %s%s %s%s' % (
            track, '--' if read is None else '%2d' % read,
            '  -' if on is None else '%3d' % on, on_mark,
            '  -' if between is None else '%3d' % between, between_mark)

    def align_run(bad=(), bad_indices=(), allocated=0, status=b'00, OK,00,00\0',
                  failure=None, cancel_at=None):
        m = s.m
        m.m[lbl['testkey']] = ord('S')
        jobs = []
        calls = []
        header = None
        end = m.cycles + 100_000_000
        m.step()
        while m.pc not in (lbl['alignment_results'], lbl['alignment_wait']):
            if m.pc == lbl['drv_open15']:
                calls.append(('open', m.m[lbl['drv_dev']]))
                m.c = int(failure == 'open')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_read']:
                addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
                assert (addr, m.a) == (0x24f, 1)
                calls.append(('allocation',))
                m.m[lbl['drv_buf']] = allocated
                m.c = int(failure == 'read')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_init_disk']:
                calls.append(('initialize',))
                m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
                m.c = int(failure == 'initialize')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_write']:
                addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
                src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
                length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
                assert (addr, length) == (6, 2)
                header = tuple(m.m[src:src + 2])
                m.c = int(failure == 'write')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_job']:
                assert (m.a, m.x) == (0x80, 0)
                jobs.append(header)
                m.m[lbl['job_res']] = 3 if header in bad or len(jobs) in bad_indices else 1
                m.c = int(failure == 'job')
                if len(jobs) == cancel_at:
                    m.m[lbl['testkey']] = ord('Q')
                m.o_RTS('imp', None)
            elif m.pc == lbl['drv_command']:
                raise AssertionError('reference check must not send a write command')
            else:
                m.step()
            assert m.cycles < end, hex(m.pc)
        return jobs, calls

    align_start()
    assert s.screen()[0] == 'Alignment Check' and s.screen()[1].startswith('Tr Rd On%  Btw%     Tr Rd On%  Btw%')
    assert not any('known-good' in r or 'Success does not prove' in r for r in s.screen())
    assert any('H detail  S reads' in r for r in s.screen()), s.screen()
    assert cell(2)[0] == fmt(2, None, None, None) and cell(35)[0] == fmt(35, None, None, None), (cell(2), cell(35))
    assert cell(1)[0] == fmt(1, 1, 87, 50), cell(1)
    s.m.m[lbl['testkey']] = ord('S')
    jobs, calls = align_run(bad=((1, 0), (17, 20), (35, 16)), bad_indices=(2,))
    expected = [(t, sec) for t in range(1, 36)
                for _ in range(2)
                for sec in range(21 if t <= 17 else 19 if t <= 24 else 18 if t <= 30 else 17)]
    assert jobs == expected and calls == [('open', 8), ('allocation',), ('initialize',)]
    s.run_until(lbl['key_wait'], limit=s.m.cycles + 5_000_000)
    assert any('1  3 / 42' in r for r in s.screen()), s.screen()
    assert any('Errors: alignment or media/drive fault' in r for r in s.screen()), s.screen()
    for key, text in ((ord('N'), '17  2 / 42'), (ord('N'), '35  2 / 34'),
                      (ord('P'), '17  2 / 42')):
        s.m.m[lbl['testkey']] = key
        s.m.step()
        s.run_until(lbl['key_wait'], limit=s.m.cycles + 5_000_000)
        assert any(text in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    for opts, expected_text, count in (
        ({'allocated': 1}, 'buffers in use', 0),
        ({'status': b'74, DRIVE NOT READY,00,00\0'}, 'Disk initialization failed', 0),
        ({'failure': 'open'}, 'Communication failed', 0),
        ({'failure': 'read'}, 'Communication failed', 0),
        ({'failure': 'initialize'}, 'Communication failed', 0),
        ({'failure': 'write'}, 'Communication failed', 0),
        ({'failure': 'job'}, 'Communication failed', 1),
        ({'cancel_at': 3}, 'Check cancelled; no result', 3),
    ):
        align_start()
        s.m.m[lbl['testkey']] = ord('S')
        jobs, _ = align_run(**opts)
        assert len(jobs) == count
        assert any(expected_text in r for r in s.screen()), s.screen()
        s.m.m[lbl['testkey']] = ord('Q')
        s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    s.m.m[lbl['found']] &= ~1
    align_start()
    assert any('No drive at selected unit' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    s.m.m[lbl['found']] |= 1
    print('PASS reference disk assessment, two passes, paging, cancellation and errors')

    for key, track_number, count in ((ord('A'), 2, 21), (ord('B'), 18, 19),
                                      (ord('C'), 34, 17)):
        align_start()
        s.m.m[lbl['testkey']] = ord('H')
        s.run_until(lbl['alignment_half_keys'], limit=s.m.cycles + 5_000_000)
        s.m.m[lbl['testkey']] = key
        s.m.step()
        calls = run_disk_tool({lbl['alignment_half_wait']})
        assert ('write', 6, bytes((track_number, 0))) in calls, calls
        assert ('write', 0x770, bytes((count, track_number, ord('I'), ord('D')))) in calls, calls
        assert calls[-1] == ('run', 0x300, 40, 29,
                             open(os.path.join(ROOT, 'build/align.bin'), 'rb').read()), calls[-1]
        assert any('Center 7/8  timeout $00' in r for r in s.screen()), s.screen()
        assert any('Out    2/3  timeout $01' in r for r in s.screen()), s.screen()
        assert any('In     4/8  timeout $00' in r for r in s.screen()), s.screen()
        s.m.m[lbl['testkey']] = ord('Q')
        s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    for options, message in (
        ({'allocated': 1}, 'buffers in use'),
        ({'status': b'74, DRIVE NOT READY,00,00\0'}, 'Disk initialization failed'),
        ({'fail_track': 34}, 'Reference track read failed: job $03'),
        ({'failure': 'run'}, 'Head state unknown; power-cycle drive'),
    ):
        align_start()
        s.m.m[lbl['testkey']] = ord('H')
        s.run_until(lbl['alignment_half_keys'], limit=s.m.cycles + 5_000_000)
        s.m.m[lbl['testkey']] = ord('C')
        s.m.step()
        run_disk_tool({lbl['alignment_half_wait']}, **options)
        assert any(message in row for row in s.screen()), s.screen()
        s.m.m[lbl['testkey']] = ord('Q')
        s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    print('PASS half-track alignment menu, target, ID, timeout output and failures')

    # Full scan: every track is drawn first, then filled in; any key stops it.
    s.m.m[lbl['testkey']] = ord('A')
    calls = run_disk_tool({lbl['alignment_table_keys']}, fail_track=7,
                          observed_tracks={3: 4}, table_values={
        1: (8, 8, 0, 8), 2: (1, 3, 2, 3), 4: (4, 5, 4, 5),
        5: (12, 16, 13, 16), 6: (13, 16, 1, 16), 8: (0, 8, 0, 0),
    })
    jobs = [call for call in calls if call[0] == 'write' and call[1] == 6]
    assert [call[2] for call in jobs] == [b'\x12\x00'] + [
        bytes((track, 0)) for track in range(1, 36)
    ], jobs
    runs = [call for call in calls if call[0] == 'run']
    assert len(runs) == 34 and all(call[2:4] == (8, 29) for call in runs)
    assert any(' Done.' == r for r in s.screen()[20:21]), s.screen()
    expected_cells = {
        1: (fmt(1, 1, 100, 0), (5, 5, 5)),
        2: (fmt(2, 2, 33, 66), (5, 2, 7)),
        3: (fmt(3, 4, 87, 50), (2, 7, 7)),
        4: (fmt(4, 4, 80, 80), (5, 7, 7)),
        5: (fmt(5, 5, 75, 81), (5, 2, 2)),
        6: (fmt(6, 6, 81, 6), (5, 7, 7)),
        7: (fmt(7, None, None, None), None),
        8: (fmt(8, 8, 0, None), (5, 2, None)),
        18: (fmt(18, 18, 87, 50), (5, 7, 7)),
        19: (fmt(19, 19, 87, 50), (5, 7, 7)),
        35: (fmt(35, 35, 87, 50), (5, 7, 7)),
    }
    for track, (text, colors) in expected_cells.items():
        got, row, col = cell(track)
        assert got == text, (track, got, text)
        if colors:
            for offset, color in zip((3, 8, 13), colors):
                if color is not None:
                    assert s.m.m[0xd800 + row * 40 + col + offset] == color, (track, offset, s.screen())
    assert not any(r.strip() and r.startswith(' 7 ') and '-' not in r[:15] for r in s.screen())

    # Drive keys restart the scan on the new drive; H/S/other keys follow the prompt.
    s.m.m[lbl['testkey']] = ord('9')
    s.m.step()
    calls = run_disk_tool({lbl['alignment_table_next']})
    assert s.m.m[lbl['drv_dev']] == 9 and calls[0] == ('open', 9)
    s.m.m[lbl['testkey']] = 0x20
    run_disk_tool({lbl['alignment_table_keys']})
    s.m.m[lbl['testkey']] = ord('8')
    s.m.step()
    run_disk_tool({lbl['alignment_table_next']})
    assert s.m.m[lbl['drv_dev']] == 8
    s.m.m[lbl['testkey']] = 0x20
    run_disk_tool({lbl['alignment_table_keys']})
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    # Any key stops the scan; a timeout is marked with * in red.
    align_start(cancel_after=3, table_timeout=True)
    assert s.screen()[20] == ' Stopped.', s.screen()
    assert cell(3)[0] == fmt(3, 3, 87, 50, '*', '*'), cell(3)
    assert cell(4)[0] == fmt(4, None, None, None)
    got, row, col = cell(3)
    assert s.m.m[0xd800 + row * 40 + col + 9] == 2
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)

    for opts, message in (
        ({'allocated': 1}, 'buffers in use'),
        ({'status': b'74, DRIVE NOT READY,00,00\0'}, 'Disk initialization failed'),
        ({'failure': 'run'}, 'Head state unknown; power-cycle drive'),
    ):
        align_start(**opts)
        assert any(message in row for row in s.screen()), s.screen()
        s.m.m[lbl['testkey']] = ord('Q')
        s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    print('PASS full-disk alignment table, layout, any-key stop, unreadable track and errors')

    s.m.m[lbl['testkey']] = ord('W')
    s.run_until(lbl['fileperf_confirm'], limit=s.m.cycles + 5_000_000)
    assert any('File Performance Test' in r for r in s.screen()), s.screen()
    assert any('Deletes files with that exact name' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('F')
    s.m.step()
    s.run_until(lbl['fileperf_format_confirm'], limit=s.m.cycles + 5_000_000)
    assert any('All data on this disk will be lost' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('9')
    s.m.step()
    s.run_until(lbl['fileperf_confirm'], limit=s.m.cycles + 5_000_000)
    assert s.m.m[lbl['drv_dev']] == 9
    assert not any('ALL DATA ON THIS DISK' in r for r in s.screen()), s.screen()
    s.m.m[lbl['testkey']] = ord('8')
    s.m.step()
    s.run_until(lbl['fileperf_confirm'], limit=s.m.cycles + 5_000_000)
    s.m.m[lbl['testkey']] = ord('N')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    s.m.m[lbl['testkey']] = ord('M')
    s.m.step()
    calls = run_disk_tool({lbl['bam_loop']})
    assert calls[0] == ('open', 8)
    s.m.m[lbl['testkey']] = ord('Q')
    s.run_until(lbl['menu_wait'], limit=s.m.cycles + 5_000_000)
    print('PASS file-performance menu dispatch and overlay reload')
