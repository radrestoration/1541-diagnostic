#!/usr/bin/env python3
"""Speed test UI on the host simulator: stubbed drive transport, real screen code."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine, Halt

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
rom = open(os.path.join(root, 'build/diag.bin'), 'rb').read()
overlay = open(os.path.join(root, 'build/speedoverlay.bin'), 'rb').read()
speed_payload = open(os.path.join(root, 'build/speed.bin'), 'rb').read()
lbl = {}
for line in open(os.path.join(root, 'build/diag.lbl')):
    parts = line.split()
    if len(parts) == 3:
        lbl[parts[2][1:]] = int(parts[1], 16)

NOMINAL = 200_000


def screen(m):
    rows = []
    for row in range(25):
        text = ''
        for b in m.m[0x400 + row * 40:0x400 + (row + 1) * 40]:
            c = b & 0x7f
            text += '@' if c == 0 else chr(0x60 + c) if 1 <= c <= 26 else chr(c) if 32 <= c < 0x60 else '?'
        rows.append(text.rstrip())
    return rows


def rd16(m, name):
    return m.m[lbl[name]] | m.m[lbl[name] + 1] << 8


def burst_data(rpm_list, flags=0, valid=None, sync=0, byte=0, bad=0, first=None,
               start_time=0, track=18):
    """Summary and event bytes the payload would return for the given RPM tenths."""
    events = bytearray()
    t = start_time
    for rpm in rpm_list:
        period = round(600_000_000 / rpm)
        t += period
        events += period.to_bytes(3, 'little') + t.to_bytes(3, 'little')
    first_t = 0xffffff if first is None else first
    summary = bytes((len(rpm_list), flags, min(255, valid if valid is not None else len(rpm_list) * 19),
                     sync, byte, bad, 0, 0)) + first_t.to_bytes(3, 'little') + t.to_bytes(3, 'little') + bytes((track,))
    return summary, bytes(events)


def run(bursts, buffers=None, unit=8, present=True, stop_after=None, comm_fail_at=None,
        keys=(), status=b'21, READ ERROR,18,00\0', until='speed_keys', resync=None,
        position=None):
    """bursts: list of (rpm tenths list, kwargs). Returns (machine, calls)."""
    m = Machine()
    m.m[0x8000:0xc000] = rom
    m.m[0x1000:0x1000 + len(overlay)] = overlay
    m.call(lbl['vid_init'])
    m.m[lbl['drv_dev']] = unit
    m.m[lbl['found']] = (1 << (unit - 8)) if present else 0
    m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
    m.read_hook = lambda a, v: 0xff if a == 0xdc01 else v
    m.pc = lbl['speed_test']
    m.push(0x1f)
    m.push(0xff)
    calls = []
    bursts = list(bursts)
    state = {'burst': 0, 'events': b'', 'keys': list(keys), 'inits': 0}
    end = m.cycles + 400_000_000

    def finish_burst(resume):
        index = state['burst']
        rpms, kw = bursts[index] if index < len(bursts) else ([], {})
        summary, events = burst_data(rpms, **kw)
        state['events'] = events
        m.m[lbl['drv_buf']] = 0xa5
        m.m[lbl['drv_buf'] + 17:lbl['drv_buf'] + 17 + len(summary)] = summary
        state['burst'] += 1
        calls.append(('run' if not resume else 'exec', m.m[lbl['run_wait']], m.m[lbl['run_nres']]))
        if stop_after is not None and state['burst'] == stop_after:
            m.m[lbl['testkey']] = ord(' ')
        m.c = int(comm_fail_at == state['burst'])
        if m.c:
            m.m[lbl['iec_err']] = 2
        m.o_RTS('imp', None)

    while True:
        if m.pc == lbl['sector_check_buffers']:
            calls.append(('check',))
            if buffers:
                m.m[lbl['sector_state']] = buffers
                if buffers == 3:
                    m.m[lbl['iec_err']] = 2
            m.c = int(bool(buffers))
            m.o_RTS('imp', None)
        elif m.pc == lbl['sector_init']:
            calls.append(('init',))
            failure = position if state['inits'] == 0 else resync
            state['inits'] += 1
            if failure:
                m.m[lbl['sector_state']] = failure
                m.m[lbl['drv_stat']:lbl['drv_stat'] + len(status)] = status
                if failure == 3:
                    m.m[lbl['iec_err']] = 2
            m.c = int(bool(failure))
            m.o_RTS('imp', None)
        elif m.pc == lbl['sector_fetch']:
            calls.append(('fetch', m.m[lbl['track']], m.m[lbl['sector']]))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_write']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            src = m.m[lbl['drv_src']] | m.m[lbl['drv_src'] + 1] << 8
            length = m.m[lbl['drv_len']] | m.m[lbl['drv_len'] + 1] << 8
            calls.append(('write', addr, bytes(m.m[src:src + length])))
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['drv_run']:
            src = m.m[lbl['run_src']] | m.m[lbl['run_src'] + 1] << 8
            length = m.m[lbl['run_len']] | m.m[lbl['run_len'] + 1] << 8
            assert bytes(m.m[src:src + length]) == speed_payload
            assert m.m[lbl['run_addr']] | m.m[lbl['run_addr'] + 1] << 8 == 0x300
            finish_burst(False)
        elif m.pc == lbl['drv_run_exec']:
            finish_burst(True)
        elif m.pc == lbl['drv_read']:
            addr = m.m[lbl['drv_addr']] | m.m[lbl['drv_addr'] + 1] << 8
            assert addr == 0x700 and m.a <= 108
            calls.append(('read', addr, m.a))
            events = state['events']
            assert m.a == len(events), (m.a, len(events))
            m.m[lbl['drv_buf']:lbl['drv_buf'] + len(events)] = events
            m.c = 0
            m.o_RTS('imp', None)
        elif m.pc == lbl['key_wait'] and state['keys']:
            m.m[lbl['testkey']] = state['keys'].pop(0)
            m.step()
        else:
            m.step()
        if m.pc == lbl[until] and until != 'speed_keys' or (
                until == 'speed_keys' and m.pc == lbl['key_wait'] and not state['keys']):
            return m, calls
        if m.pc == 0x2000:
            return m, calls
        if m.cycles > end:
            raise Halt('speed test did not finish, pc=%04X' % m.pc)


def rows_with(m, text):
    return [r for r in screen(m) if text in r]


def steady(n, rpm=3000):
    return [rpm + (i % 3) - 1 for i in range(n)]


# --- print_tenths: five columns, blanks for leading zeros.
m = Machine()
m.m[0x8000:0xc000] = rom
m.m[0x1000:0x1000 + len(overlay)] = overlay
m.call(lbl['vid_init'])
for value, text in ((0, '  0.0'), (5, '  0.5'), (99, '  9.9'), (100, ' 10.0'), (999, ' 99.9'),
                    (1000, '100.0'), (2998, '299.8'), (3000, '300.0'), (9999, '999.9')):
    m.m[lbl['vid_row']] = 3
    m.m[lbl['vid_col']] = 0
    m.m[lbl['pv']] = value & 0xff
    m.m[lbl['pv'] + 1] = value >> 8
    m.call(lbl['print_tenths'])
    assert screen(m)[3] == text.rstrip() or screen(m)[3] == text, (value, screen(m)[3])
    for i in range(40):
        m.m[0x400 + 3 * 40 + i] = 0x20
print('PASS tenths formatting')

# --- Healthy drive: stops on a key press, then re-initializes DOS.
m, calls = run([(steady(18), dict(first=1_400_000)), (steady(18), {}), (steady(18), {})],
               stop_after=2)
rows = screen(m)
assert rows[0] == 'Speed Test'
assert rows[1] == ' Limits 295.0 to 305.0 RPM', rows[:3]
assert any('Speed OK: all revolutions in limits' in r for r in rows), rows
assert any('Turns    36' in r for r in rows) and any('Average  300.0' in r for r in rows), rows
assert any('Min      299.9' in r for r in rows) and any('Max      300.1' in r for r in rows), rows
assert not any('First header' in r or 'Wobble' in r for r in rows), rows
assert [c[0] for c in calls].count('run') == 1 and [c[0] for c in calls].count('exec') == 1
assert calls[:3] == [('check',), ('init',), ('fetch', 18, 0)] and calls[-1] == ('init',)
writes = [c for c in calls if c[0] == 'write']
assert writes[0] == ('write', 0x7c0, bytes((1, 92, 56))), writes[0]
assert writes[1] == ('write', 0x7c0, bytes((0, 92, 56))), writes[1]
runs = [c for c in calls if c[0] in ('run', 'exec')]
assert runs == [('run', 40, 31), ('exec', 16, 31)], runs
assert m.m[lbl['ev_count']] == 36 and m.m[lbl['burst_no']] == 2
assert screen(m)[23].startswith('Drive 0(8)')
assert any('R again; other key exits.' in r for r in rows)
assert any(r.endswith('........!.*!........') for r in rows), rows
print('PASS healthy trace, parameters, bursts, report and DOS re-initialization')

# --- The latest reading is green in limits, red outside, grey when too slow to trust.
for last, color in ((3000, 5), (3100, 2), (2900, 2), (1500, 15)):
    m, calls = run([([3000, 3000, 3000, last], dict(first=10_000))], stop_after=1)
    rows = screen(m)
    r = next(i for i, row in enumerate(rows) if row.startswith(' Now'))
    assert m.m[0xd800 + r * 40 + 10] & 15 == color, (last, color, m.m[0xd800 + r * 40 + 10])
print('PASS latest reading color')

# --- Statistics start at the first reading within the limits.
quick = [2300, 2600, 2800, 2920, 2990, 3002, 3001, 3000, 2999, 3000, 3001, 3000]
m, calls = run([(quick, dict(first=1_500_000))], stop_after=1)
rows = screen(m)
assert any('Turns    8' in r for r in rows), rows
assert any('Speed OK' in r for r in rows), rows
assert not any('In limits at' in r or 'Slow spin-up' in r for r in rows), rows
print('PASS spin-up readings excluded')

# --- Verdicts.
for readings, text in (([2800, 2805, 2795, 2800], 'Too slow'),
                       ([3200, 3205, 3195, 3200], 'Too fast'),
                       ([2800, 3200, 2800, 3200], 'Unstable'),
                       ([3000, 3001, 3000, 3300, 3000], 'Drifts out of limits: 1 of 5'),
                       ([3000, 3000], 'Too few revolutions'),
                       ([1500, 1600, 1800, 1900], 'Only slow readings')):
    m, calls = run([(readings, dict(first=10_000))], stop_after=1)
    assert any(text in r for r in screen(m)), (text, screen(m))
print('PASS verdicts')

# --- Nothing readable: patient, then a distinct verdict with counters.
m, calls = run([([], dict(valid=0, sync=0, bad=60))] * 7)
rows = screen(m)
assert [c[0] for c in calls].count('run') + [c[0] for c in calls].count('exec') == 6, calls
assert any('No revolutions measured' in r for r in rows), rows
assert any('Sync but no valid header' in r for r in rows), rows
assert any('Headers 0  No sync 0  Bad 255' in r or 'Bad ' in r for r in rows), rows
m, calls = run([([], dict(valid=0, sync=200, bad=2))] * 7)
assert any('No sync: no disk, motor not turning' in r for r in screen(m)), screen(m)
m, calls = run([([], dict(valid=30, sync=1, bad=0))] * 7)
assert any('Headers read, but never a full turn' in r for r in screen(m)), screen(m)
print('PASS no readable headers: patience and distinct messages')

# --- Preconditions: open drive files or a silent drive stop the test before any payload.
for opts, text in ((dict(buffers=5), 'Drive buffers in use'), (dict(buffers=3), 'Communication failed')):
    m, calls = run([], **opts)
    assert any(text in r for r in screen(m)), screen(m)
    assert calls == [('check',)], calls
m, calls = run([], present=False)
assert any('No drive at selected unit' in r for r in screen(m))
assert calls == []
# A disk DOS cannot initialize afterwards is a note on the report, not a failure.
m, calls = run([(steady(18), dict(first=1_000_000))], stop_after=1, resync=4)
rows = screen(m)
assert any('Speed OK' in r for r in rows) and any('DOS after test: 21, READ ERROR,18,00' in r for r in rows), rows
# DOS unable to position the head does not stop the test: the drive may be what is wrong.
m, calls = run([(steady(18), dict(first=1_000_000))], stop_after=1, position=4)
assert any(c[0] == 'run' for c in calls) and ('fetch', 18, 0) not in calls
m2, calls2 = run([], position=4)         # (report rows are redrawn; the run itself proceeded)
assert any(c[0] == 'run' for c in calls2)
m3, calls3 = run([], position=3)
assert not any(c[0] == 'run' for c in calls3)
assert any('Communication failed' in r for r in screen(m3)), screen(m3)
print('PASS preconditions and DOS note')

# --- Communication failure: reported, and DOS re-initialization still attempted.
m, calls = run([(steady(18), dict(first=10_000))] * 3, comm_fail_at=2)
rows = screen(m)
assert any('Communication failed' in r for r in rows), rows
assert any('Power-cycle the drive' in r for r in rows), rows
assert calls[-1] == ('init',)
m, calls = run([(steady(18), dict(first=10_000))], stop_after=1, resync=3)
rows = screen(m)
assert any('Drive did not re-initialize' in r for r in rows), rows
assert any('Communication failed' in r for r in rows), rows
print('PASS communication failures')

# --- Event table limit and drive change.
m, calls = run([(steady(18), dict(first=10_000))] * 15)
assert m.m[lbl['ev_count']] >= 182 and m.m[lbl['ev_count']] <= 200
m, calls = run([(steady(18), dict(first=10_000))], stop_after=1, keys=[ord('9')], unit=8,
               until='speed_keys')
assert m.m[lbl['drv_dev']] == 9, m.m[lbl['drv_dev']]
print('PASS event limit and drive selection restart')
