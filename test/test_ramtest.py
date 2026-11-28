#!/usr/bin/env python3
"""Host unit test of drive/ramtest.s (both link copies) on the 6502 simulator,
including injected RAM faults. Run: python3 -I test/test_ramtest.py"""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine, Halt

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
DONE, RES = 0x077F, 0x0780
PARAM_LO, PARAM_HI = 0x0770, 0x07C0      # payload-private area (not preserved)

def run(copy, fault=None, seed=1, sp=0x45):
    base = {'a': 0x0300, 'b': 0x0500}[copy]
    code = open(os.path.join(ROOT, 'build', 'ramtest_%s.bin' % copy), 'rb').read()
    random.seed(seed)
    m = Machine()
    for a in range(0x800): m.m[a] = random.randrange(256)
    m.m[base:base+len(code)] = code
    m.sp = sp
    # fake "DOS call chain" on the stack above sp so the live stack is non-random
    for i in range(sp+1, 0x100): m.m[0x100+i] = 0xEE
    before = bytes(m.m[:0x800])
    if fault: fault(m)
    cyc = m.call(base)
    res = {'done': m.m[DONE], 'cnt': m.m[RES], 'addr': m.m[RES+1] | m.m[RES+2] << 8,
           'got': m.m[RES+3], 'exp': m.m[RES+4], 'phase': m.m[RES+5], 'cycles': cyc}
    after = bytes(m.m[:0x800])
    # non-destructive: only the payload's private area and (for the live stack) nothing else may change
    changed = [a for a in range(0x800) if before[a] != after[a]
               and not (PARAM_LO <= a < PARAM_HI)]
    # the code itself rewrites its own patched operands: ignore the code pages
    changed = [a for a in changed if not (base <= a < base + len(code))]
    # bytes below the live stack are the payload's own JSR scratch
    changed = [a for a in changed if not (0x100 + sp - 8 <= a <= 0x100 + sp)]
    res['changed'] = changed
    return res

def stuck_bit(addr, bit, val):
    """RAM cell whose data bit `bit` is stuck at `val`."""
    def f(m):
        m.read_hook = lambda a, v: ((v | (1 << bit)) if val else (v & ~(1 << bit))) & 0xFF if a == addr else v
    return f

def alias(a1, a2):
    """two address lines shorted: a1 and a2 are the same cell"""
    def f(m):
        store = {}
        def rh(a, v): return store.get(a2 if a == a1 else a, v) if a in (a1, a2) else v
        def wh(a, v):
            if a in (a1, a2): store[a2] = v; m.m[a1] = v; m.m[a2] = v
            return v
        m.read_hook = rh; m.write_hook = wh
    return f

ok = True
def check(name, cond, extra=''):
    global ok
    print(('PASS ' if cond else 'FAIL ') + name + (' ' + str(extra) if extra else ''))
    ok &= bool(cond)

for copy in 'ab':
    r = run(copy)
    print(copy, r['cycles'], 'cycles = %.2f s at 1 MHz' % (r['cycles'] / 1e6))
    check('copy %s healthy RAM: done, no failures' % copy, r['done'] == 0xA5 and r['phase'] == 0, r)
    check('copy %s non-destructive' % copy, not r['changed'], r['changed'][:8])

# fault injection (addresses chosen outside the pages each copy occupies)
tests = [
    ('a', 'stuck-at-1 bit3 @ $0612', stuck_bit(0x0612, 3, 1), 0x0612, 1),
    ('a', 'stuck-at-0 bit7 @ $0200', stuck_bit(0x0200, 7, 0), 0x0200, 1),
    ('a', 'stuck bit @ zero page $0033', stuck_bit(0x0033, 0, 1), 0x0033, 1),
    ('b', 'stuck-at-1 bit0 @ $0410 (copy b covers pages 3,4)', stuck_bit(0x0410, 0, 1), 0x0410, 1),
    ('b', 'stuck bit @ $0305', stuck_bit(0x0305, 5, 0), 0x0305, 1),
    ('a', 'stuck bit @ stack page $0120 (below live stack)', stuck_bit(0x0120, 2, 1), 0x0120, 1),
]
for copy, name, f, addr, ph in tests:
    r = run(copy, f)
    check('%s: detected at the right address' % name, r['phase'] == ph and r['addr'] == addr and r['cnt'] >= 1, r)
# address-line short: two cells that differ in one address bit become the same cell
for copy, a1, a2 in [('a', 0x0600, 0x0620), ('a', 0x0640, 0x0740), ('b', 0x0400, 0x0420)]:
    r = run(copy, alias(a1, a2))
    check('copy %s address short %04X~%04X detected' % (copy, a1, a2), r['phase'] in (1, 2) and r['cnt'] >= 1, r)
print('ALL PASS' if ok else 'SOME FAILED')
sys.exit(0 if ok else 1)
