#!/usr/bin/env python3
"""Make the README screenshots from a real run in VICE (x64sc, real 1541 ROM).

    python3 tools/screenshots.py [outdir [name...]]     (default: screenshots/, all)

Each page is reached the way test/vice_1541.py does it: a headless run with monitor
breakpoints and the `testkey` hook. At the page's final breakpoint the monitor saves
screen RAM, colour RAM and the border/background colours, and this script renders them
with VICE's character ROM (lower-case set) and the Colodore palette to a 384x272 PNG,
like a VICE screenshot. Needs the built 1541-diagnostic.crt, DRIVES/, VICE (x64sc, c1541) and
Pillow. Uses a temporary disk image only.
"""
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
ROM = ROOT / "DRIVES/dos1541-325302-01+901229-05.bin"
CHARGEN = next(p for p in (Path("/usr/share/vice/C64/chargen-901225-01.bin"),
                      Path("/usr/lib/vice/C64/chargen-901225-01.bin")) if p.exists())
labels = {}
for line in (ROOT / "build/diag.lbl").read_text().splitlines():
    fields = line.split()
    if len(fields) == 3:
        labels[fields[2].lstrip(".")] = int(fields[1], 16)

PALETTE = [(0, 0, 0), (255, 255, 255), (129, 51, 56), (117, 206, 200), (142, 60, 151),
           (86, 172, 77), (46, 44, 155), (237, 241, 113), (142, 80, 41), (85, 56, 0),
           (196, 108, 113), (74, 74, 74), (123, 123, 123), (169, 255, 159),
           (112, 109, 235), (178, 178, 178)]

# A finished page prints its prompt inside select_return_wait: stop again at key_wait.
END = [(None, "key_wait")]
F1, F5, F6, F7 = 0x85, 0x87, 0x8B, 0x88


def done(*steps):
    return list(steps) + END


# name, caption, then (key, label) steps from the menu: the key is poked into `testkey`
# and the run goes to the label; the last stop is where the page is complete
SHOTS = [
    ("menu", "Main menu", []),
    ("baseline", "B: baseline, no disk needed", done(("B", "bl_wait"))),
    ("baseline-disk", "R: baseline, disk required", done(("R", "bl_wait"))),
    ("head", "H: head exerciser", [("H", "head_loop")]),
    ("head-used", "H: after F1, F5, F7, F6", [("H", "head_loop"), (F1, "head_loop"),
                  (F5, "head_loop"), (F7, "head_loop"), (F6, "head_loop")]),
    ("head-knock", "H: K, reverse knock", [("H", "head_loop"), ("K", "head_loop")]),
    ("speed", "S: speed test", done(("S", "drv_run_exec"), (None, "drv_run_exec"),
                  (None, "drv_run_exec"), (None, "drv_run_exec"), (" ", "speed_keys"))),
    ("viewer", "V: sector viewer", [("V", "sector_loop"), ("R", "sector_loop")]),
    ("scan", "E: error scan", done(("E", "scan_wait"))),
    ("scan-1571", "G: 1571 scan, stopped early (on a 1541)",
                  done(("G", "scan_sector"), (" ", "scan_wait"))),
    ("timed", "T: timed disk read", done(("T", "performance_wait"))),
    ("directory", "D: directory", done(("D", "dir_wait"))),
    ("alignment", "A: alignment check", done(("A", "alignment_wait"))),
    ("file-confirm", "W: file performance", [("W", "fileperf_confirm")]),
    ("file-done", "W, Y: finished", done(("W", "fileperf_confirm"), ("Y", "fileperf_wait"))),
    ("stress-confirm", "W, F: stress test",
                  [("W", "fileperf_confirm"), ("F", "fileperf_format_confirm")]),
    ("stress-done", "W, F, Y: finished", done(("W", "fileperf_confirm"),
                  ("F", "fileperf_format_confirm"), ("Y", "fileperf_wait"))),
    ("bam", "M: disk BAM", [("M", "bam_loop")]),
    ("quick-confirm", "Q: quick format", [("Q", "fast_confirm")]),
    ("quick-done", "Q, Y: finished", done(("Q", "fast_confirm"), ("Y", "fast_wait"))),
    ("dos-confirm", "K: DOS format", [("K", "fast_confirm")]),
    ("dos-done", "K, Y: finished", done(("K", "fast_confirm"), ("Y", "fast_wait"))),
    ("slow-confirm", "F: slow format", [("F", "format_confirm")]),
    ("slow-done", "F, Y: finished", done(("F", "format_confirm"), ("Y", "format_wait"))),
    ("validate-confirm", "L: validate", [("L", "validate_confirm")]),
    ("validate-done", "L, Y: finished",
                  done(("L", "validate_confirm"), ("Y", "validate_wait"))),
    ("command", "C: DOS command", [("C", "command_loop")]),
    ("command-confirm", "C: I, RETURN", [("C", "command_loop"), ("I", "command_loop"),
                  (13, "command_confirm")]),
    ("command-done", "C: sent", done(("C", "command_loop"), ("I", "command_loop"),
                  (13, "command_confirm"), ("Y", "select_return_wait"))),
    ("mode1571", "7: 1571 mode and side (on a 1541)", [("7", "mode1571_loop")]),
    ("cia", "6: CIA timers (on a 1541)", done(("6", "cia_wait"))),
]


def capture(tmp, image, name, steps):
    lines = [f"break {labels['menu_wait']:04x}", "g", "del 1"]
    number = 1
    for key, symbol in steps:
        if key is not None:
            addr = labels["testkey"]
            value = ord(key) if isinstance(key, str) else key
            lines.append(f"f {addr:04x} {addr:04x} {value:02x}")
        number += 1
        lines.extend((f"break {labels[symbol]:04x}", "g", f"del {number}"))
    for part, start, end in (("screen", 0x400, 0x7E7), ("color", 0xD800, 0xDBE7),
                             ("border", 0xD020, 0xD021)):
        lines.append(f'save "{tmp / (name + "-" + part)}" 0 {start:04x} {end:04x}')
    lines.append("quit")
    commands = tmp / (name + ".mon")
    commands.write_text("\n".join(lines) + "\n")
    args = ["x64sc", "-console", "+sound", "-sounddev", "dummy", "-warp",
            "-drive8type", "1541", "-drive8truedrive", "-dos1541", str(ROM),
            "-cartcrt", str(ROOT / "1541-diagnostic.crt"), "-moncommands", str(commands),
            "-8", str(image), "-logfile", str(tmp / (name + ".log"))]
    for attempt in range(12):  # VICE's console mode sometimes crashes at start-up
        for part in ("screen", "color", "border"):
            (tmp / (name + "-" + part)).unlink(missing_ok=True)
        proc = subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, timeout=1500)
        if all((tmp / (name + "-" + part)).exists() for part in ("screen", "color", "border")):
            return [(tmp / (name + "-" + part)).read_bytes()[2:]
                    for part in ("screen", "color", "border")]
    raise RuntimeError(f"{name}: no result from VICE (exit {proc.returncode})")


def render(screen, color, border, path):
    chargen = CHARGEN.read_bytes()[2048:]          # lower-case set; codes 128+ are reversed
    background, frame = PALETTE[border[1] & 15], PALETTE[border[0] & 15]
    picture = Image.new("RGB", (384, 272), frame)
    pixels = picture.load()
    for cell in range(1000):
        code, fore = screen[cell], PALETTE[color[cell] & 15]
        x0, y0 = 32 + cell % 40 * 8, 36 + cell // 40 * 8
        for row in range(8):
            bits = chargen[code * 8 + row]
            for col in range(8):
                pixels[x0 + col, y0 + row] = fore if bits & (0x80 >> col) else background
    picture.save(path)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / "screenshots").resolve()
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="shots-") as directory:
        tmp = Path(directory)
        image = tmp / "disk.d64"
        subprocess.run(["c1541", "-format", "diagtest,id", "d64", str(image)],
                       check=True, stdout=subprocess.PIPE)
        for name in ("HELLO", "DEMO", "GAME", "UTILS", "NOTES"):
            prg = tmp / (name + ".prg")
            prg.write_bytes(b"\x01\x08\x07\x08\x0a\x00\x80\x00\x00\x00" + bytes(300))
            subprocess.run(["c1541", "-attach", str(image), "-write", str(prg), name.lower()],
                           check=True, stdout=subprocess.PIPE)
        only = sys.argv[2:]
        for name, _, steps in SHOTS:
            if only and name not in only:
                continue
            work = tmp / "work.d64"             # some pages format or write the disk
            work.write_bytes(image.read_bytes())
            screen, color, border = capture(tmp, work, name, steps)
            render(screen, color, border, out / (name + ".png"))
            print("wrote", out / (name + ".png"), flush=True)
    gallery = ["# All screens", "", "Generated by `tools/screenshots.py` from VICE with a "
               "real 1541 ROM.", ""]
    for first in range(0, len(SHOTS), 3):
        row = SHOTS[first:first + 3]
        gallery.append("| " + " | ".join(caption for _, caption, _ in row) + " |")
        gallery.append("|" + "---|" * len(row))
        gallery.append("| " + " | ".join(f"![{name}]({name}.png)" for name, _, _ in row)
                       + " |")
        gallery.append("")
    (out / "GALLERY.md").write_text("\n".join(gallery))


if __name__ == "__main__":
    main()
