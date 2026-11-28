#!/usr/bin/env python3
"""Minimal NMOS 6502 simulator (official opcodes) for unit-testing drive payloads
on the host, including fault injection that VICE cannot do.

Memory is a 64K bytearray; `Machine.faults` hooks let a test corrupt reads/writes
(stuck bits, shorted address lines). Cycle counts are the documented base cycles
(page-cross penalties are added for indexed reads and taken branches).
"""
import sys

class Halt(Exception): pass

OPS = {}
def op(code, name, mode, cyc): OPS[code] = (name, mode, cyc)

def _tbl():
    # (name, {mode: (opcode, cycles)})
    T = {
     'ADC':{'imm':(0x69,2),'zp':(0x65,3),'zpx':(0x75,4),'abs':(0x6D,4),'abx':(0x7D,4),'aby':(0x79,4),'izx':(0x61,6),'izy':(0x71,5)},
     'AND':{'imm':(0x29,2),'zp':(0x25,3),'zpx':(0x35,4),'abs':(0x2D,4),'abx':(0x3D,4),'aby':(0x39,4),'izx':(0x21,6),'izy':(0x31,5)},
     'ASL':{'acc':(0x0A,2),'zp':(0x06,5),'zpx':(0x16,6),'abs':(0x0E,6),'abx':(0x1E,7)},
     'BIT':{'zp':(0x24,3),'abs':(0x2C,4)},
     'CMP':{'imm':(0xC9,2),'zp':(0xC5,3),'zpx':(0xD5,4),'abs':(0xCD,4),'abx':(0xDD,4),'aby':(0xD9,4),'izx':(0xC1,6),'izy':(0xD1,5)},
     'CPX':{'imm':(0xE0,2),'zp':(0xE4,3),'abs':(0xEC,4)},
     'CPY':{'imm':(0xC0,2),'zp':(0xC4,3),'abs':(0xCC,4)},
     'DEC':{'zp':(0xC6,5),'zpx':(0xD6,6),'abs':(0xCE,6),'abx':(0xDE,7)},
     'EOR':{'imm':(0x49,2),'zp':(0x45,3),'zpx':(0x55,4),'abs':(0x4D,4),'abx':(0x5D,4),'aby':(0x59,4),'izx':(0x41,6),'izy':(0x51,5)},
     'INC':{'zp':(0xE6,5),'zpx':(0xF6,6),'abs':(0xEE,6),'abx':(0xFE,7)},
     'JMP':{'abs':(0x4C,3),'ind':(0x6C,5)},
     'JSR':{'abs':(0x20,6)},
     'LDA':{'imm':(0xA9,2),'zp':(0xA5,3),'zpx':(0xB5,4),'abs':(0xAD,4),'abx':(0xBD,4),'aby':(0xB9,4),'izx':(0xA1,6),'izy':(0xB1,5)},
     'LDX':{'imm':(0xA2,2),'zp':(0xA6,3),'zpy':(0xB6,4),'abs':(0xAE,4),'aby':(0xBE,4)},
     'LDY':{'imm':(0xA0,2),'zp':(0xA4,3),'zpx':(0xB4,4),'abs':(0xAC,4),'abx':(0xBC,4)},
     'LSR':{'acc':(0x4A,2),'zp':(0x46,5),'zpx':(0x56,6),'abs':(0x4E,6),'abx':(0x5E,7)},
     'ORA':{'imm':(0x09,2),'zp':(0x05,3),'zpx':(0x15,4),'abs':(0x0D,4),'abx':(0x1D,4),'aby':(0x19,4),'izx':(0x01,6),'izy':(0x11,5)},
     'ROL':{'acc':(0x2A,2),'zp':(0x26,5),'zpx':(0x36,6),'abs':(0x2E,6),'abx':(0x3E,7)},
     'ROR':{'acc':(0x6A,2),'zp':(0x66,5),'zpx':(0x76,6),'abs':(0x6E,6),'abx':(0x7E,7)},
     'SBC':{'imm':(0xE9,2),'zp':(0xE5,3),'zpx':(0xF5,4),'abs':(0xED,4),'abx':(0xFD,4),'aby':(0xF9,4),'izx':(0xE1,6),'izy':(0xF1,5)},
     'STA':{'zp':(0x85,3),'zpx':(0x95,4),'abs':(0x8D,4),'abx':(0x9D,5),'aby':(0x99,5),'izx':(0x81,6),'izy':(0x91,6)},
     'STX':{'zp':(0x86,3),'zpy':(0x96,4),'abs':(0x8E,4)},
     'STY':{'zp':(0x84,3),'zpx':(0x94,4),'abs':(0x8C,4)},
    }
    for n,c in dict(BPL=0x10,BMI=0x30,BVC=0x50,BVS=0x70,BCC=0x90,BCS=0xB0,BNE=0xD0,BEQ=0xF0).items():
        T[n]={'rel':(c,2)}
    for n,c in dict(CLC=0x18,SEC=0x38,CLI=0x58,SEI=0x78,CLV=0xB8,CLD=0xD8,SED=0xF8,
                    DEX=0xCA,DEY=0x88,INX=0xE8,INY=0xC8,NOP=0xEA,PHA=0x48,PLA=0x68,PHP=0x08,PLP=0x28,
                    RTS=0x60,RTI=0x40,TAX=0xAA,TAY=0xA8,TSX=0xBA,TXA=0x8A,TXS=0x9A,TYA=0x98,BRK=0x00).items():
        T[n]={'imp':(c,2)}
    for n,d in T.items():
        for m,(c,cy) in d.items(): OPS[c]=(n,m,cy)
    OPS[0x48]=('PHA','imp',3); OPS[0x08]=('PHP','imp',3); OPS[0x68]=('PLA','imp',4); OPS[0x28]=('PLP','imp',4)
    OPS[0x60]=('RTS','imp',6); OPS[0x40]=('RTI','imp',6); OPS[0x00]=('BRK','imp',7)
_tbl()

class Machine:
    def __init__(self):
        self.m = bytearray(65536)
        self.a=self.x=self.y=0; self.sp=0xFF; self.pc=0
        self.n=self.v=self.d=self.i=self.z=self.c=0
        self.cycles=0
        self.read_hook=None    # f(addr, value) -> value
        self.write_hook=None   # f(addr, value) -> value actually stored (or None to drop)
        self.step_hook=None    # f(machine), before each instruction
        self.io=None
    def rd(self,a):
        a&=0xFFFF
        v=self.m[a]
        if self.read_hook: v=self.read_hook(a,v)
        return v
    def wr(self,a,v):
        a&=0xFFFF; v&=0xFF
        if self.write_hook:
            v=self.write_hook(a,v)
            if v is None: return
        self.m[a]=v
    def push(self,v): self.m[0x100+self.sp]=v&0xFF; self.sp=(self.sp-1)&0xFF
    def pull(self): self.sp=(self.sp+1)&0xFF; return self.m[0x100+self.sp]
    def nz(self,v): self.z=int(v&0xFF==0); self.n=int(v&0x80!=0)
    def flags(self): return self.n<<7|self.v<<6|0x20|self.d<<3|self.i<<2|self.z<<1|self.c
    def setflags(self,f): self.n=f>>7&1; self.v=f>>6&1; self.d=f>>3&1; self.i=f>>2&1; self.z=f>>1&1; self.c=f&1
    def fetch(self):
        v=self.m[self.pc&0xFFFF]; self.pc=(self.pc+1)&0xFFFF; return v
    def fetch16(self): lo=self.fetch(); return lo|self.fetch()<<8
    def ea(self,mode):
        """return (address, page_crossed)"""
        if mode=='zp': return self.fetch(),0
        if mode=='zpx': return (self.fetch()+self.x)&0xFF,0
        if mode=='zpy': return (self.fetch()+self.y)&0xFF,0
        if mode=='abs': return self.fetch16(),0
        if mode=='abx':
            b=self.fetch16(); a=(b+self.x)&0xFFFF; return a,int((b^a)&0xFF00!=0)
        if mode=='aby':
            b=self.fetch16(); a=(b+self.y)&0xFFFF; return a,int((b^a)&0xFF00!=0)
        if mode=='izx':
            z=(self.fetch()+self.x)&0xFF; return self.m[z]|self.m[(z+1)&0xFF]<<8,0
        if mode=='izy':
            z=self.fetch(); b=self.m[z]|self.m[(z+1)&0xFF]<<8; a=(b+self.y)&0xFFFF; return a,int((b^a)&0xFF00!=0)
        raise Exception(mode)
    def step(self):
        if self.step_hook: self.step_hook(self)
        code=self.fetch()
        if code not in OPS: raise Halt("bad opcode %02X at %04X"%(code,self.pc-1))
        name,mode,cyc=OPS[code]
        self.cycles+=cyc
        if mode in('imp','acc'): addr=None
        elif mode=='imm': addr=self.pc; self.pc=(self.pc+1)&0xFFFF
        elif mode=='rel':
            off=self.fetch(); addr=(self.pc+(off-256 if off&0x80 else off))&0xFFFF
        elif mode=='ind':
            p=self.fetch16(); addr=self.m[p]|self.m[(p&0xFF00)|((p+1)&0xFF)]<<8
        else:
            addr,cross=self.ea(mode)
            if cross and name not in('STA','INC','DEC','ASL','LSR','ROL','ROR') : self.cycles+=1
        g=getattr(self,'o_'+name)
        g(mode,addr)
    # --- instructions
    def val(self,mode,addr): return self.a if mode=='acc' else self.rd(addr)
    def put(self,mode,addr,v):
        if mode=='acc': self.a=v&0xFF
        else: self.wr(addr,v)
    def o_LDA(s,m,a): s.a=s.rd(a); s.nz(s.a)
    def o_LDX(s,m,a): s.x=s.rd(a); s.nz(s.x)
    def o_LDY(s,m,a): s.y=s.rd(a); s.nz(s.y)
    def o_STA(s,m,a): s.wr(a,s.a)
    def o_STX(s,m,a): s.wr(a,s.x)
    def o_STY(s,m,a): s.wr(a,s.y)
    def o_TAX(s,m,a): s.x=s.a; s.nz(s.x)
    def o_TAY(s,m,a): s.y=s.a; s.nz(s.y)
    def o_TXA(s,m,a): s.a=s.x; s.nz(s.a)
    def o_TYA(s,m,a): s.a=s.y; s.nz(s.a)
    def o_TSX(s,m,a): s.x=s.sp; s.nz(s.x)
    def o_TXS(s,m,a): s.sp=s.x
    def o_AND(s,m,a): s.a&=s.rd(a); s.nz(s.a)
    def o_ORA(s,m,a): s.a|=s.rd(a); s.nz(s.a)
    def o_EOR(s,m,a): s.a^=s.rd(a); s.nz(s.a)
    def o_ADC(s,m,a):
        v=s.rd(a); r=s.a+v+s.c
        s.v=int((~(s.a^v)&(s.a^r)&0x80)!=0); s.c=int(r>0xFF); s.a=r&0xFF; s.nz(s.a)
    def o_SBC(s,m,a):
        v=s.rd(a)^0xFF; r=s.a+v+s.c
        s.v=int((~(s.a^v)&(s.a^r)&0x80)!=0); s.c=int(r>0xFF); s.a=r&0xFF; s.nz(s.a)
    def cmp(s,r,v): t=r-v; s.c=int(r>=v); s.nz(t&0xFF)
    def o_CMP(s,m,a): s.cmp(s.a,s.rd(a))
    def o_CPX(s,m,a): s.cmp(s.x,s.rd(a))
    def o_CPY(s,m,a): s.cmp(s.y,s.rd(a))
    def o_BIT(s,m,a): v=s.rd(a); s.z=int(s.a&v==0); s.n=v>>7&1; s.v=v>>6&1
    def o_INC(s,m,a): v=(s.rd(a)+1)&0xFF; s.wr(a,v); s.nz(v)
    def o_DEC(s,m,a): v=(s.rd(a)-1)&0xFF; s.wr(a,v); s.nz(v)
    def o_INX(s,m,a): s.x=(s.x+1)&0xFF; s.nz(s.x)
    def o_INY(s,m,a): s.y=(s.y+1)&0xFF; s.nz(s.y)
    def o_DEX(s,m,a): s.x=(s.x-1)&0xFF; s.nz(s.x)
    def o_DEY(s,m,a): s.y=(s.y-1)&0xFF; s.nz(s.y)
    def o_ASL(s,m,a): v=s.val(m,a); s.c=v>>7; v=(v<<1)&0xFF; s.put(m,a,v); s.nz(v)
    def o_LSR(s,m,a): v=s.val(m,a); s.c=v&1; v>>=1; s.put(m,a,v); s.nz(v)
    def o_ROL(s,m,a): v=s.val(m,a); c=s.c; s.c=v>>7; v=((v<<1)|c)&0xFF; s.put(m,a,v); s.nz(v)
    def o_ROR(s,m,a): v=s.val(m,a); c=s.c; s.c=v&1; v=(v>>1)|(c<<7); s.put(m,a,v); s.nz(v)
    def br(s,cond,a):
        if cond:
            s.cycles+=1+int((s.pc^a)&0xFF00!=0); s.pc=a
    def o_BPL(s,m,a): s.br(not s.n,a)
    def o_BMI(s,m,a): s.br(s.n,a)
    def o_BVC(s,m,a): s.br(not s.v,a)
    def o_BVS(s,m,a): s.br(s.v,a)
    def o_BCC(s,m,a): s.br(not s.c,a)
    def o_BCS(s,m,a): s.br(s.c,a)
    def o_BNE(s,m,a): s.br(not s.z,a)
    def o_BEQ(s,m,a): s.br(s.z,a)
    def o_JMP(s,m,a): s.pc=a
    def o_JSR(s,m,a): r=(s.pc-1)&0xFFFF; s.push(r>>8); s.push(r&0xFF); s.pc=a
    def o_RTS(s,m,a): lo=s.pull(); hi=s.pull(); s.pc=((hi<<8|lo)+1)&0xFFFF
    def o_RTI(s,m,a): s.setflags(s.pull()); lo=s.pull(); hi=s.pull(); s.pc=hi<<8|lo
    def o_PHA(s,m,a): s.push(s.a)
    def o_PLA(s,m,a): s.a=s.pull(); s.nz(s.a)
    def o_PHP(s,m,a): s.push(s.flags()|0x10)
    def o_PLP(s,m,a): s.setflags(s.pull())
    def o_CLC(s,m,a): s.c=0
    def o_SEC(s,m,a): s.c=1
    def o_CLI(s,m,a): s.i=0
    def o_SEI(s,m,a): s.i=1
    def o_CLD(s,m,a): s.d=0
    def o_SED(s,m,a): s.d=1
    def o_CLV(s,m,a): s.v=0
    def o_NOP(s,m,a): pass
    def o_BRK(s,m,a): raise Halt("BRK at %04X"%(s.pc-1))

    def call(self, addr, max_cycles=50_000_000, sentinel=0xFFF0):
        """JSR-like: run code at addr until it RTSes to the sentinel."""
        self.push((sentinel-1)>>8); self.push((sentinel-1)&0xFF)
        self.pc=addr
        while self.pc!=sentinel:
            self.step()
            if self.cycles>max_cycles: raise Halt("cycle limit %d exceeded (hang?) pc=%04X"%(max_cycles,self.pc))
        return self.cycles
