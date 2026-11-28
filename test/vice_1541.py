#!/usr/bin/env python3
"""Headless EasyFlash/1541 integration tests; no screen capture."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
ROM = ROOT / "DRIVES/dos1541-325302-01+901229-05.bin"
labels = {}
for line in (ROOT / "build/diag.lbl").read_text().splitlines():
    fields = line.split()
    if len(fields) == 3:
        labels[fields[2].lstrip(".")] = int(fields[1], 16)


def digest(path):
    return hashlib.sha256(path.read_bytes()).digest()


def execute(tmp, name, steps, reads, image, timeout=180, drive_reads=None):
    lines = []
    number = 0

    def stop(symbol):
        nonlocal number
        number += 1
        lines.extend((f"break {labels[symbol]:04x}", "g", f"del {number}"))

    stop("menu_wait")
    for key, symbol in steps:
        if key is not None:
            addr = labels["testkey"]
            value = ord(key) if isinstance(key, str) else key
            lines.append(f"f {addr:04x} {addr:04x} {value:02x}")
        stop(symbol)
    for symbol, size in reads.items():
        addr = labels[symbol]
        lines.append(f'save "{tmp / (name + "-" + symbol)}" 0 {addr:04x} {addr + size - 1:04x}')
    for symbol, (addr, size) in (drive_reads or {}).items():
        lines.append(f'save "{tmp / (name + "-" + symbol)}" 0 8:{addr:04x} 8:{addr + size - 1:04x}')
    lines.append("quit")
    commands = tmp / f"{name}.mon"
    commands.write_text("\n".join(lines) + "\n")
    args = ["x64sc", "-console", "+sound", "-sounddev", "dummy", "-warp",
            "-drive8type", "1541", "-drive8truedrive", "-dos1541", str(ROM),
            "-cartcrt", str(ROOT / "diag.crt"), "-moncommands", str(commands),
            "-logfile", str(tmp / f"{name}.vice.log")]
    if image is not None:
        args.extend(("-8", str(image)))
    output = ""
    for attempt in range(12):
        try:
            proc = subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, timeout=timeout)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(f"{name}: VICE timed out after {timeout}s") from exc
        output = proc.stdout
        if proc.returncode == 0 or (proc.returncode in (-11, 139) and
                                    all((tmp / (name + "-" + symbol)).exists()
                                        for symbol in reads)):
            break
        if proc.returncode not in (-11, 139):
            raise RuntimeError(f"{name}: VICE exit {proc.returncode}\n{output[-4000:]}")
    else:
        raise RuntimeError(f"{name}: VICE crashed on all 12 attempts\n{output[-4000:]}")
    results = {}
    sizes = {**reads, **{symbol: size for symbol, (_, size) in (drive_reads or {}).items()}}
    for symbol, size in sizes.items():
        path = tmp / (name + "-" + symbol)
        if not path.exists():
            raise RuntimeError(f"{name}: missing {symbol} result\n{output[-4000:]}")
        data = path.read_bytes()
        if len(data) != size + 2:
            raise RuntimeError(f"{name}: unexpected {symbol} length {len(data)}")
        results[symbol] = data[2:]
    return results


def main():
    failures = []
    with tempfile.TemporaryDirectory(prefix="vice-1541-") as directory:
        tmp = Path(directory)
        image = tmp / "disk.d64"
        seed = tmp / "hello.prg"
        seed.write_bytes(b"\x01\x08\x07\x08\x0a\x00\x80\x00\x00\x00")
        subprocess.run(["c1541", "-format", "DIAGTEST,ID", "d64", str(image),
                        "-write", str(seed), "HELLO"], check=True, stdout=subprocess.PIPE)
        original = digest(image)

        result = execute(tmp, "baseline", [("B", "key_wait")],
                         {"nfail": 1, "easy_ram_ok": 1}, image)
        assert result["nfail"] == b"\0" and result["easy_ram_ok"] == b"\1", result
        print("PASS baseline: no failures, C64 RAM and drive tests completed", flush=True)

        result = execute(tmp, "baseline-no-disk", [("B", "key_wait")],
                         {"nfail": 1, "baseline_skipped": 1, "easy_ram_ok": 1}, None)
        assert result == {"nfail": b"\0", "baseline_skipped": b"\1",
                          "easy_ram_ok": b"\1"}, result
        print("PASS no-disk baseline: no failures, media-dependent check skipped", flush=True)

        result = execute(tmp, "manual",
                         [("H", "head_loop"), ("M", "manual_prompt"), ("S", "manual_loop"),
                          (0x85, "manual_loop"), (0x86, "manual_loop"), ("Q", "head_loop")],
                         {"manual_phase": 1, "job_res": 1}, image)
        assert result == {"manual_phase": b"\x22", "job_res": b"\1"}, result
        print("PASS manual head controls: out, in, and DOS recalibration", flush=True)

        result = execute(tmp, "viewer", [("V", "sector_loop"), ("R", "sector_loop")],
                         {"sector_state": 1, "sector_data": 256}, image)
        assert result["sector_state"] == b"\1", result["sector_state"]
        assert result["sector_data"] == image.read_bytes()[91392:91392 + 256]
        print("PASS viewer: track 18 sector 0 matches all 256 disk bytes", flush=True)

        result = execute(tmp, "directory", [("D", "key_wait")],
                         {"dir_bad": 1, "dir_opened": 1, "dir_eof": 1,
                          "dir_count": 1, "iec_err": 1, "drv_stat": 40}, image)
        assert result["dir_bad"] == b"\0" and result["dir_opened"] == b"\0", result
        assert result["dir_eof"] != b"\0", result
        assert result["dir_count"][0] >= 2, result
        assert digest(image) == original
        print("PASS directory: completed and closed; disk image unchanged", flush=True)

        result = execute(tmp, "no-disk", [("E", "scan_wait")],
                         {"sector_state": 1, "drv_stat": 40}, None)
        assert result["sector_state"] == b"\4", result
        assert result["drv_stat"].startswith(b"21,"), result
        print("PASS scan: no disk reports a DOS read error", flush=True)

        error_image = tmp / "error.d64"
        error_image.write_bytes(image.read_bytes() + b"\x02" + b"\x01" * 682)
        result = execute(tmp, "scan-error", [("E", "scan_sector"), ("Q", "scan_wait")],
                         {"track": 1, "badlo": 1, "badhi": 1}, error_image, timeout=90)
        assert result == {"track": b"\1", "badlo": b"\1", "badhi": b"\0"}, result
        print("PASS scan: injected track 1 sector 0 error counted and cancelled", flush=True)

        perf_image = tmp / "performance.d64"
        perf_image.write_bytes(image.read_bytes())
        result = execute(tmp, "performance",
                         [("W", "fileperf_confirm"), ("Y", "fp_outer"),
                          (None, "fileperf_wait")],
                         {"fp_failed": 1, "fp_owned": 1, "fp_channel": 1,
                          "fp_page": 1, "fp_index": 1, "track": 1, "sector": 1,
                          "drv_stat": 40, "iec_err": 1, "sector_state": 1,
                          "drv_buf": 1}, perf_image,
                         timeout=90)
        assert result["fp_failed"] == b"\0", result
        listing = subprocess.run(["c1541", "-attach", str(perf_image), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert "DIAG-PERF" not in listing and "HELLO" in listing, listing
        print("PASS file performance: 1024-byte write, read verification and deletion", flush=True)
        if result["track"] != b"\x23" or result["sector"] != b"\x11":
            failures.append("file-performance outer reads did not finish: " + repr(result))
            print("FAIL file-performance outer reads:", result, flush=True)
        else:
            print("PASS file-performance outer-track reads", flush=True)

        format_image = tmp / "format.d64"
        format_image.write_bytes(image.read_bytes())
        result = execute(tmp, "format",
                         [("F", "format_confirm"), ("Y", "format_sector"),
                          ("Q", "format_cancel_after")],
                         {"track": 1, "sector": 1, "job_res": 1}, format_image,
                         timeout=180)
        assert result == {"track": b"\1", "sector": b"\0", "job_res": b"\1"}, result
        listing = subprocess.run(["c1541", "-attach", str(format_image), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert "DIAGNOSTIC" in listing.upper() and "HELLO" not in listing.upper(), listing
        print("PASS slow format: disposable disk formatted; first sector read/write/verified",
              flush=True)

        result = execute(tmp, "scan", [("E", "scan_wait")],
                         {"track": 1, "badlo": 1, "badhi": 1}, image, timeout=300)
        assert result == {"track": b"\x24", "badlo": b"\0", "badhi": b"\0"}, result
        assert digest(image) == original
        print("PASS scan: all 683 sectors, no errors; disk image unchanged", flush=True)

        result = execute(tmp, "alignment",
                         [("A", "alignment_prompt"), (" ", "alignment_table"),
                          ("Q", "alignment_table_results")],
                         {"align_done": 1, "align_read_track": 1,
                          "align_center": 1, "align_center_attempts": 1,
                          "align_between": 1, "align_between_attempts": 1,
                          "drv_buf": 30},
                         image, timeout=180)
        assert result["align_done"] == b"\1", result
        assert result["align_read_track"] == b"\1", result
        print("PASS alignment: first track sampled and cancellation honored:",
              {key: value[0] for key, value in result.items()}, flush=True)
        assert digest(image) == original
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    os.chdir(ROOT)
    main()
