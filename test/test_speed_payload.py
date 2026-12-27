#!/usr/bin/env python3
"""Run the drive-side speed payload against a simulated spinning track 18."""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
payload = open(os.path.join(root, 'build/speed.bin'), 'rb').read()
codes = (10, 11, 18, 19, 14, 15, 22, 23, 9, 25, 26, 27, 13, 29, 30, 21)
NOMINAL = 200_000                                         # cycles per revolution at 300 RPM


def order(count):
    step = next(s for s in range(2, count) if math.gcd(s, count) == 1)
    return [(k * step) % count for k in range(count)]      # physical slot -> sector


def block(sector, kind=8, track=18, id2=0x49, id1=0x44, corrupt=False):
    checksum = sector ^ track ^ id2 ^ id1 ^ int(corrupt)
    bits = 0
    for byte in (kind, checksum, sector, track, id2, id1):
        bits = bits << 5 | codes[byte >> 4]
        bits = bits << 5 | codes[byte & 15]
    return (bits << 4).to_bytes(8, 'big')


class Drive:
    """Rotating track: header sync and bytes per slot, a data block later in the slot."""

    def __init__(self, m, period=lambda t: NOMINAL, rest_after_motor_off=False,
                 readable=lambda t, speed: True, drop=lambda rev, k: False,
                 corrupt=lambda rev, k: False, sync=True, track=18, other_track=None,
                 foreign=False):
        self.m = m
        self.track = track
        self.other_track = other_track
        self.count = {t: c for t, c in ((1, 21), (18, 19), (25, 18), (31, 17))}.get(track, 19)
        self.order = order(self.count)
        self.period = period
        self.readable = readable
        self.drop = drop
        self.corrupt = corrupt
        self.sync_present = sync
        self.foreign = foreign
        self.phase = 0.0
        self.last = m.cycles
        self.motor_on_at = None if not (m.m[0x1c00] & 4) else m.cycles
        self.motor_cycles = 0 if self.motor_on_at is not None else None
        self.ready = False
        self.latch = 0
        self.sent = set()
        self.t0 = 0
        self.latch_value = 0
        self.acr = 0
        self.port_writes = []
        self.reg_writes = []

    def motor_time(self):
        return None if self.motor_on_at is None else self.m.cycles - self.motor_on_at

    def speed(self):
        t = self.motor_time()
        return 0.0 if t is None else NOMINAL / self.period(t)

    def advance(self, machine):
        now = machine.cycles
        dt = now - self.last
        self.last = now
        t = self.motor_time()
        if t is None or dt <= 0:
            return
        self.phase += dt / self.period(t)
        slots = self.phase * self.count
        rev = int(self.phase)
        slot = int(slots) % self.count
        frac = slots - int(slots)
        slot_cycles = self.period(t) / self.count
        usable = self.sync_present and self.readable(t, self.speed()) is not False
        if not usable:
            return
        rev_slot = int(slots)
        kind = None
        if 0.02 <= frac < 0.05:
            self.sync = True
        elif 0.40 <= frac < 0.43:
            self.sync = True
        else:
            self.sync = False
        if not self.sync_present:
            self.sync = False
        for start, data in ((0.05, False), (0.43, True)):
            if frac >= start:
                index = int((frac - start) * slot_cycles // 32) - 1
                if 0 <= index < 8 and (rev_slot, data, index) not in self.sent and not self.drop(rev, slot):
                    sector = self.order[slot]
                    track = self.track
                    if self.other_track and slot % 2:
                        track = self.other_track
                    raw = block(sector, 7 if data else 8, track=track,
                                corrupt=self.corrupt(rev, slot) and not data)
                    if self.foreign:        # sync and eight bytes, but never a 1541 header
                        raw = bytes((0xd5, 0xaa, 0xad if data else 0x96, sector, track,
                                     sector ^ 0x55, 0xfe, 0xeb))
                        if self.foreign == 3 and slot in (0, 5) and not data:  # alike
                            raw = bytes((0xd5, 0xaa, 0x96, 3, track, 3 ^ 0x55, 0xfe, 0xeb))
                        if data and self.foreign == 2:      # blank sectors: identical
                            raw = bytes((0xd5, 0xaa, 0xad, 0x96, 0x96, 0x96, 0x96, 0x96))
                    if not self.readable(t, self.speed()):
                        raw = bytes(8)
                    self.latch = raw[index]
                    self.sent.add((rev_slot, data, index))
                    self.ready = True
                    machine.v = 1

    sync = False

    def read(self, addr, value):
        m = self.m
        if addr == 0x1c00:
            return (value & 0x7f) | (0 if self.sync else 0x80)
        if addr == 0x1c01:
            self.ready = False
            return self.latch
        if addr == 0x1c0d:
            return 2 if self.ready else 0
        if addr in (0x1804, 0x1805):
            period = (self.latch_value & 0xffff) + 2
            counter = (self.latch_value - (m.cycles - self.t0)) % period
            return counter & 0xff if addr == 0x1804 else counter >> 8
        if addr in (0x1806, 0x1807):
            return self.latch_value >> (8 if addr == 0x1807 else 0) & 0xff
        return value

    def write(self, addr, value):
        m = self.m
        if addr == 0x1c00:
            was = self.motor_on_at is not None
            if value & 4 and not was:
                self.motor_on_at = m.cycles
                self.phase = 0.0
                self.sent.clear()
            elif not value & 4 and was:
                self.motor_on_at = None
            self.port_writes.append(value)
        elif 0x1800 <= addr <= 0x1fff:
            self.reg_writes.append((addr, value))
            if addr == 0x1806:
                self.latch_value = self.latch_value & 0xff00 | value
            elif addr == 0x1807:
                self.latch_value = self.latch_value & 0xff | value << 8
            elif addr == 0x1805:
                self.t0 = m.cycles
            elif addr == 0x180b:
                self.acr = value
        return value


def run(limit=70, mode=0, rest=2, irq=0, port=0x54, dos_track=0, zone=0, **kwargs):
    m = Machine()
    m.m[0x22] = dos_track                    # DOS's idea of the track the head is on
    m.m[0x300:0x300 + len(payload)] = payload
    m.m[0x7c0:0x7c4] = bytes((mode, rest, limit, zone))
    m.m[0x1c00] = port
    m.m[0x1c0c] = 0xa2
    m.m[0x180b] = 0x41
    m.m[0x1806:0x1808] = bytes((0x34, 0x12))
    m.i = irq
    drive = Drive(m, **kwargs)
    drive.latch_value = 0x1234
    m.read_hook = drive.read
    m.write_hook = drive.write
    m.step_hook = drive.advance
    m.call(0x300, max_cycles=60_000_000)
    assert m.m[0x77f] == 0xa5 and m.i == irq
    return m, drive


def summary(m):
    s = m.m[0x790:0x79f]
    return dict(events=s[0], flags=s[1], valid=s[2], sync=s[3], byte=s[4], bad=s[5],
                dup=s[6], inc=s[7], first=s[8] | s[9] << 8 | s[10] << 16,
                end=s[11] | s[12] << 8 | s[13] << 16, track=s[14])


def events(m):
    out = []
    for i in range(m.m[0x790]):
        e = m.m[0x7c4 + i * 6:0x7ca + i * 6]
        out.append((e[0] | e[1] << 8 | e[2] << 16, e[3] | e[4] << 8 | e[5] << 16))
    return out


# --- Steady speeds: every event is one revolution of the actual period.
for period in (200_000, 222_222, 190_000, 210_526):
    for irq in (0, 1):
        m, d = run(period=lambda t, p=period: p, port=0x54, irq=irq)
        s, ev = summary(m), events(m)
        assert s['events'] == 10, s
        assert all(abs(p - period) <= 300 for p, _ in ev), (period, ev[:3])
        assert all(ev[i + 1][1] - ev[i][1] == ev[i + 1][0] for i in range(len(ev) - 1))
        assert s['flags'] == 4 and s['dup'] == 0 and s['inc'] == 0, s
        # Hardware state is restored; the motor stays on.
        assert m.m[0x1c0c] == 0xa2 and m.m[0x180b] == 0x41
        assert m.m[0x1806:0x1808] == bytes((0x34, 0x12))
        assert m.m[0x1c00] & 4 and (m.m[0x1c00] & 0x7b) == (0x54 & 0x7b)  # bit 7 is the SYNC input
        assert (0x180d, 0x40) in d.reg_writes
print('PASS steady 285-316 RPM revolutions and register restoration')

# --- The track is learned from the first good header, whatever the head is over.
for track, count in ((1, 21), (18, 19), (25, 18), (31, 17)):
    m, d = run(track=track)
    s, ev = summary(m), events(m)
    assert s['track'] == track and s['events'] == 10, (track, s)
    assert all(abs(p - NOMINAL) <= 300 for p, _ in ev), (track, ev[:3])
# Headers from two different tracks are not mixed into one revolution.
m, d = run(limit=120, other_track=17)
s, ev = summary(m), events(m)
assert not ev and s['bad'] > 10 and s['track'] in (17, 18), s
print('PASS track and sector count are learned; foreign tracks are ignored')

# --- Speed wobble is visible and still measured one revolution at a time.
period = lambda t: NOMINAL * (1 + 0.01 * math.sin(t / 700_000))
m, d = run(period=period)
ev = events(m)
assert len(ev) == 10
lo, hi = min(p for p, _ in ev), max(p for p, _ in ev)
assert hi - lo > 1500 and 190_000 < lo < hi < 210_000, (lo, hi)
print('PASS wobble: min %d max %d cycles' % (lo, hi))

# --- Missing or damaged headers never turn into multi-revolution intervals.
rng = random.Random(5)
dropped = {(r, k) for r in range(40) for k in range(19) if rng.random() < 0.08}
m, d = run(limit=120, drop=lambda r, k: (r, k) in dropped)
ev, s = events(m), summary(m)
assert ev and all(abs(p - NOMINAL) <= 300 for p, _ in ev), ev
assert s['dup'] + s['inc'] > 0, s
m, d = run(limit=120, corrupt=lambda r, k: k == 4)
ev, s = events(m), summary(m)
assert not ev and s['bad'] > 0 and s['valid'] > 0 and s['inc'] > 0, s
print('PASS dropped and corrupt headers restart the attempt')

# --- No disk, wrong ID, absent byte-ready.
m, d = run(limit=20, sync=False)
s = summary(m)
assert s['events'] == 0 and s['valid'] == 0 and s['sync'] > 5, s
assert s['track'] == 0
assert s['end'] >= 20 * 65536
print('PASS no disk reports distinct counters and ends on time')

# --- The motor was already running or was started by the payload.
m, d = run(port=0x50)
assert summary(m)['flags'] == 0
m, d = run(port=0x54)
assert summary(m)['flags'] == 4
print('PASS motor entry flag')

# --- A burst is bounded by its length even when nothing can be read.
m, d = run(limit=5, readable=lambda t, speed: False)
s = summary(m)
assert s['events'] == 0 and 5 * 65536 <= s['end'] < 7 * 65536, s
print('PASS burst length bound')

# --- The speed zone: asked for by the host, else taken from the track DOS says the head is on.
def zone_bits(**kw):
    m, d = run(limit=1, readable=lambda t, speed: False, **kw)
    return m.m[0x1c00] & 0x60
for track, bits in ((1, 0x60), (17, 0x60), (18, 0x40), (24, 0x40), (25, 0x20), (30, 0x20), (31, 0), (35, 0)):
    assert zone_bits(dos_track=track, port=0x14) == bits, track
assert zone_bits(dos_track=0, port=0x74) == 0x60 and zone_bits(dos_track=0, port=0x14) == 0   # unknown: unchanged
for zone, bits in ((1, 0), (2, 0x20), (3, 0x40), (4, 0x60)):
    assert zone_bits(dos_track=1, zone=zone) == bits, zone                                  # the host's choice wins
print('PASS speed zone from the host or the track DOS reports')

# --- A disk with sync but no 1541 headers (an Apple II disk, say): each block's raw
# bytes identify it, and one turn is the return of the same bytes after the others.
for period in (200_000, 222_222, 190_000):
    m, d = run(period=lambda t, p=period: p, foreign=True, limit=40)
    s, ev = summary(m), events(m)
    assert s['valid'] == 0 and s['bad'] > 50, s
    assert len(ev) >= 5 and all(abs(p - period) <= 300 for p, _ in ev), (period, s, ev)
# A blank disk: every data field the same, only the address fields differ.
for foreign in (2,):
    m, d = run(foreign=foreign, limit=40)
    s, ev = summary(m), events(m)
    assert s['valid'] == 0 and len(ev) >= 5 and all(abs(p - NOMINAL) <= 300 for p, _ in ev), (s, ev)
# Two address fields that look alike part-way round the turn do not give a short reading.
m, d = run(foreign=3, limit=60)
s, ev = summary(m), events(m)
assert len(ev) >= 5 and all(abs(p - NOMINAL) <= 300 for p, _ in ev), (s, ev)
# Blocks that go missing are not mistaken for a longer turn.
rng = random.Random(7)
lost = {(r, k) for r in range(60) for k in range(19) if rng.random() < 0.08}
m, d = run(limit=120, foreign=True, drop=lambda r, k: (r, k) in lost)
s, ev = summary(m), events(m)
assert len(ev) >= 3 and all(abs(p - NOMINAL) <= 300 for p, _ in ev), (s, ev)   # never two turns
# An unreadable disk (identical blocks) and a formatted one never use this.
m, d = run(limit=5, readable=lambda t, speed: False)
assert summary(m)['events'] == 0
print('PASS raw-block timing on a disk without valid headers')
