#!/usr/bin/env python3
"""The tests' 6502: rad-tools' shared common/sim6502.py (documented opcodes, base cycles plus page-cross and branch
penalties), with what these tests add on top of it:

  read_hook(addr, value) -> value     a data read (not an opcode, operand or pointer fetch): fault injection, VIA/CIA registers
  write_hook(addr, value) -> value    the value a write stores, or None to drop it
  step_hook(machine)                  called before each instruction
  io                                  free for a test's own device model
  call(addr, max_cycles, sentinel)    JSR-like: run until the code returns to the sentinel; Halt if it takes too long
  Halt                                raised on BRK, an unknown opcode or the cycle limit

The NMOS decimal mode the shared core has is not used by the drive code (it never sets D).
"""
import importlib.util, os, sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import radtools                     # finds rad-tools (RAD_TOOLS, tools.cfg, or a tools/rad-tools folder beside the ports)

_spec = importlib.util.spec_from_file_location('sim6502_shared', radtools.path('common', 'sim6502.py'))
_core = importlib.util.module_from_spec(_spec)
sys.modules[_spec.name] = _core
_spec.loader.exec_module(_core)
OPS = _core.MODES


class Halt(Exception): pass


class Machine(_core.CPU):
    def __init__(self):
        super().__init__()
        self.read_hook = None
        self.write_hook = None
        self.step_hook = None
        self.io = None
        self._fetch = False          # True while the core fetches the opcode, operands and pointers: those skip read_hook

    def rd(self, a):
        a &= 0xFFFF
        v = self.m[a]
        if self.read_hook and not self._fetch: v = self.read_hook(a, v)
        return v

    def wr(self, a, v):
        a &= 0xFFFF; v &= 0xFF
        if self.write_hook:
            v = self.write_hook(a, v)
            if v is None: return
        self.m[a] = v

    def addr(self, mode):
        try: return super().addr(mode)
        finally: self._fetch = False

    def step(self):
        if self.step_hook: self.step_hook(self)
        code = self.m[self.pc & 0xFFFF]
        if code not in OPS: raise Halt("bad opcode %02X at %04X" % (code, self.pc))
        self._fetch = True
        try: super().step()
        finally: self._fetch = False

    def op_BRK(self, a, m): raise Halt("BRK at %04X" % (self.pc - 1))
    def o_RTS(self, mode, addr): self.rts()          # (the tests return from a stubbed ROM routine with it)

    def flags(self): return self.p() & 0xEF
    def setflags(self, f): self.setp(f)

    def call(self, addr, max_cycles=50_000_000, sentinel=0xFFF0):
        """JSR-like: run code at addr until it RTSes to the sentinel."""
        self.push((sentinel - 1) >> 8); self.push((sentinel - 1) & 0xFF)
        self.pc = addr
        while self.pc != sentinel:
            self.step()
            if self.cycles > max_cycles: raise Halt("cycle limit %d exceeded (hang?) pc=%04X" % (max_cycles, self.pc))
        return self.cycles
