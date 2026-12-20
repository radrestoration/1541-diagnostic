#!/usr/bin/env python3
"""Host test of src/keys.s: simulate the C64 keyboard matrix on CIA1 and check that
key_get decodes keys (B, D, R, ...), shift, and edge-detects (one code per press)."""
import os, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim6502 import Machine
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
import toolcfg                                   # (stand-in for rad-tools common/toolcfg.py: CC65_HOME / tools.cfg, else PATH)
CA65, LD65 = toolcfg.tool('CA65'), toolcfg.tool('LD65')
def sh(*a): subprocess.run(a, check=True, cwd=ROOT)
sh(CA65, '-I', '.', '-o', 'build/keys_t.o', 'src/keys.s')
sh(CA65, '-o', 'build/keys_stub.o', 'test/keys_stub.s')
sh(LD65, '-C', 'test/keys_test.cfg', '-o', 'build/keys_t.bin', '-Ln', 'build/keys_t.lbl', 'build/keys_t.o', 'build/keys_stub.o')
lbl = {}
for l in open(os.path.join(ROOT, 'build/keys_t.lbl')):
    p = l.split()
    if len(p) == 3: lbl[p[2][1:]] = int(p[1], 16)
code = open(os.path.join(ROOT, 'build/keys_t.bin'), 'rb').read()

# matrix[col][row] of the real C64 (column = PA bit written low, row = PB bit read low)
NAMES = [
 ['DEL','RET','CRSR>','F7','F1','F3','F5','CRSR_DN'],
 ['3','W','A','4','Z','S','E','LSHIFT'],
 ['5','R','D','6','C','F','T','X'],
 ['7','Y','G','8','B','H','U','V'],
 ['9','I','J','0','M','K','O','N'],
 ['+','P','L','-','.',':','@',','],
 ['GBP','*',';','HOME','RSHIFT','=','^','/'],
 ['1','<-','CTRL','2','SPACE','C=','Q','STOP']]
POS = {n:(c,r) for c,row in enumerate(NAMES) for r,n in enumerate(row)}

class Kbd:
    def __init__(self): self.down=set(); self.pa=0xFF
    def hook_w(self,a,v):
        if a==0xDC00: self.pa=v
        return v
    def hook_r(self,a,v):
        if a==0xDC01:
            r=0xFF
            for n in self.down:
                c,row=POS[n]
                if not (self.pa>>c)&1: r&=~(1<<row)
            return r
        return v

def make(kbd):
    m=Machine(); m.m[0x800:0x800+len(code)]=code
    m.write_hook=kbd.hook_w; m.read_hook=kbd.hook_r
    return m
ok = True
def getkey(m):
    m.sp=0xFF; m.call(lbl['key_get'])
    # callers branch on Z (BEQ): it must agree with A
    global ok
    if bool(m.z) != (m.a == 0):
        ok = False; print('FAIL Z flag (%d) does not match A=%02X' % (m.z, m.a))
    return m.a

def check(name,got,want):
    global ok
    good = got==want; ok&=good
    print(('PASS ' if good else 'FAIL ')+name+('' if good else ' got %02X want %02X'%(got,want)))

ok=True
kb=Kbd(); m=make(kb)
check('no key -> 0', getkey(m), 0)
for name,want in [('B',0x42),('D',0x44),('R',0x52),('RET',0x0D),('SPACE',0x20),('F1',0x85),('F3',0x86),('F7',0x88),('CRSR_DN',0x11)]:
    kb.down={name}
    check('press %s -> %02X'%(name,want), getkey(m), want)
    check('  still held -> 0 (edge detect)', getkey(m), 0)
    kb.down=set(); getkey(m)
kb.down={'LSHIFT','F1'};  check('shift+F1 -> F2', getkey(m), 0x89)
kb.down=set(); getkey(m)
kb.down={'LSHIFT','F3'};  check('shift+F3 -> F4', getkey(m), 0x8A)
kb.down=set(); getkey(m)
kb.down={'LSHIFT','F7'};  check('shift+F7 -> F8', getkey(m), 0x8C)
kb.down=set(); getkey(m)
kb.down={'LSHIFT'}; check('shift alone -> 0', getkey(m), 0)
kb.down={'LSHIFT','B'}; check('shift+B -> B', getkey(m), 0x42)
kb.down=set(); getkey(m)
kb.down={'RSHIFT','CRSR_DN'}; check('rshift+crsr down -> up', getkey(m), 0x91)
kb.down=set(); getkey(m)
for key, expected in zip('123456789', '!\"#$%&\'()'):
    for modifier in ('LSHIFT', 'RSHIFT'):
        kb.down={modifier,key}; check(modifier+'+'+key, getkey(m), ord(expected))
        kb.down=set(); getkey(m)
for key, expected in ((',', '<'), ('.', '>'), ('/', '?')):
    kb.down={'LSHIFT',key}; check('shift+'+key, getkey(m), ord(expected))
    kb.down=set(); getkey(m)
print('ALL PASS' if ok else 'SOME FAILED'); sys.exit(0 if ok else 1)
