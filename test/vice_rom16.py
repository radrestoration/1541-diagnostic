#!/usr/bin/env python3
"""Headless smoke test of the 16 KB ROM build: x64sc boots it as BASIC and KERNAL."""
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vice_1541 as v  # noqa: E402

R = v.ROOT / "build"
v.labels.clear()
for line in (R / "rom/diag.lbl").read_text().splitlines():
    fields = line.split()
    if len(fields) == 3:
        v.labels[fields[2].lstrip(".")] = int(fields[1], 16)
ROM = ("-basic", str(R / "1541-diagnostic-a000.bin"), "-kernal", str(R / "1541-diagnostic-e000.bin"))

with tempfile.TemporaryDirectory(prefix="vice-rom16-") as directory:
    tmp = Path(directory)
    image = tmp / "disk.d64"
    subprocess.run(["c1541", "-format", "DIAGTEST,ID", "d64", str(image)], check=True,
                   stdout=subprocess.PIPE)

    def run(name, steps, reads, timeout=300):
        return v.execute(tmp, name, steps, reads, image, timeout=timeout, program=ROM)

    # baseline: boot, resident unpacked, C64 RAM test, RAM-test chunk, drive checks
    v.labels["charset"] = 0x3800
    r = run("baseline", [("B", "bl_wait")], {"nfail": 1, "easy_ram_ok": 1, "charset": 2048})
    assert r["nfail"] == b"\0" and r["easy_ram_ok"] == b"\1", r
    cs = r["charset"]   # the RAM test overwrites $3800: the RAM character set must be rebuilt
    assert cs[0x20 * 8:0x21 * 8] == bytes(8) and cs[0x5C * 8:0x5D * 8] == bytes.fromhex("0040201008040200"), cs[:64]
    print("PASS 16 KB ROM: boot and no-disk baseline", flush=True)
    # main overlay
    r = run("alignment", [("A", "alignment_wait")], {"align_done": 1}, timeout=600)
    assert r["align_done"] == b"\x23", r
    print("PASS 16 KB ROM: main overlay, alignment table", flush=True)
    # speed overlay
    r = run("speed", [("S", "drv_run_exec"), (None, "drv_run_exec"), (None, "drv_run_exec"),
                      (" ", "speed_keys")], {"ev_count": 1})
    assert r["ev_count"][0] >= 3, r
    print("PASS 16 KB ROM: speed overlay, readings", flush=True)
    # file overlay
    r = run("file", [("W", "fileperf_confirm"), ("Y", "fileperf_wait")], {"fp_failed": 1})
    assert r["fp_failed"] == b"\0", r
    print("PASS 16 KB ROM: file overlay, stress test", flush=True)
    # the 1570/1571 pages are not in this build: not on the menu, and their keys do nothing
    v.labels["screen"] = 0x400
    r = run("menu", [("6", "menu_wait"), ("7", "menu_wait"), ("G", "menu_wait")], {"screen": 1000})
    shown = "".join(chr(c + 96 if 1 <= c <= 26 else c) for c in (b & 127 for b in r["screen"]))
    assert "aseline (no disk needed)" in shown and "1571" not in shown and "CIA" not in shown, shown
    print("PASS 16 KB ROM: no 1570/1571 pages", flush=True)
