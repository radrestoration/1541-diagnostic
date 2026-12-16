#!/usr/bin/env python3
"""Build the 16 KB ROM image: pack the program (rad-tools pack/lzrep.py) behind the boot stub.

Output: 8 KB for $A000-$BFFF followed by 8 KB for $E000-$FFFF, plus the two halves
as separate files (name-a000.bin, name-e000.bin)."""
import os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import radtools                     # rad-tools: pack/lzrep.py, the packer (src/rom/unpack.inc unpacks it)
from lzrep import pack

if len(sys.argv) != 9:
    raise SystemExit("usage: mkrom16.py boot.bin app.bin map overlay file speed ramtests.bin... out")
boot, app, mapfile, overlay, fileov, speed, ramtests, out = sys.argv[1:]


def read(name):
    with open(name, "rb") as f:
        return f.read()


segments = {}
for line in open(mapfile):
    p = line.split()
    if len(p) == 5 and len(p[1]) == 6:
        segments[p[0]] = (int(p[1], 16), int(p[3], 16))


def used(data, segment):
    return data[:segments[segment][1]]


end = segments["DRVCODE"][0] + segments["DRVCODE"][1]
chunks = [read(app)[:end - 0x8000], used(read(overlay), "OVERLAY"),
          used(read(fileov), "FILEOVERLAY"), used(read(speed), "SPEEDOVERLAY"), read(ramtests)]
names = ["resident", "main", "file", "speed", "ramtests"]
packed = [pack(c) for c in chunks]

stub = read(boot)
code, top = stub[:-16], bytearray(stub[-16:])
low, high = bytearray(), bytearray(code)          # $A000 and $E000 windows
for index in sorted(range(len(packed)), key=lambda i: (i != 0, -len(packed[i]))):
    data = packed[index]
    # the resident part must be in the $E000 window: BASIC's is switched out to unpack it
    if len(high) + len(data) <= 0x1FF0 and (index == 0 or len(low) + len(data) > 0x2000):
        address, window = 0xE000 + len(high), high
    elif index != 0 and len(low) + len(data) <= 0x2000:
        address, window = 0xA000 + len(low), low
    else:
        raise SystemExit("16 KB ROM full: no room for %s (%d bytes; %d and %d free)" % (
            names[index], len(data), 0x2000 - len(low), 0x1FF0 - len(high)))
    window += data
    top[index * 2] = address & 255
    top[index * 2 + 1] = address >> 8
for name, c, p in zip(names, chunks, packed):
    print("  %-9s %6d -> %5d" % (name, len(c), len(p)))
print("  free: %d bytes at $A000, %d at $E000" % (0x2000 - len(low), 0x1FF0 - len(high)))
low += b"\xff" * (0x2000 - len(low))
high += b"\xff" * (0x1FF0 - len(high)) + top
base = out[:-4]
for name, data in ((out, low + high), (base + "-a000.bin", low), (base + "-e000.bin", high)):
    with open(name, "wb") as f:
        f.write(data)
