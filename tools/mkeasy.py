#!/usr/bin/env python3
"""Package the EasyFlash application, reset code and banked RAM-test payloads."""
import pathlib
import sys

if len(sys.argv) != 9:
    raise SystemExit("usage: mkeasy.py app.bin easyboot.bin ramtest_a.bin ramtest_b.bin overlay.bin fileoverlay.bin speedoverlay.bin output.bin")

bank = bytearray(pathlib.Path(sys.argv[1]).read_bytes())
boot = pathlib.Path(sys.argv[2]).read_bytes()
payloads = [pathlib.Path(name).read_bytes() for name in sys.argv[3:5]]
overlay = pathlib.Path(sys.argv[5]).read_bytes()
fileoverlay = pathlib.Path(sys.argv[6]).read_bytes()
speedoverlay = pathlib.Path(sys.argv[7]).read_bytes()
if len(bank) != 0x4000 or len(boot) != 0x28:
    raise SystemExit("Unexpected cartridge or boot size")
if any(len(payload) != 508 for payload in payloads):
    raise SystemExit("Unexpected RAM-test payload size")
if len(overlay) != 0x1e00:
    raise SystemExit("Unexpected overlay size")
if len(fileoverlay) != 0x1000:
    raise SystemExit("Unexpected file overlay size")
if len(speedoverlay) != 0x2000:
    raise SystemExit("Unexpected speed overlay size")
if bank[-len(boot):] != bytes([0xff]) * len(boot):
    raise SystemExit("EasyFlash reset area overlaps the cartridge image")
bank[-len(boot):] = boot
bank1 = bank[:0x2000] + b"".join(payloads) + bytes([0xff]) * 8 + bytes([0xff]) * 0x0c00 + fileoverlay
bank1 += bytes([0xff]) * (0x4000 - len(bank1))
bank2 = bank[:0x2000] + overlay + bytes([0xff]) * (0x2000 - len(overlay))
bank3 = bank[:0x2000] + speedoverlay
image = bank + bank1 + bank2 + bank3
pathlib.Path(sys.argv[8]).write_bytes(image + bytes([0xff]) * (0x100000 - len(image)))
