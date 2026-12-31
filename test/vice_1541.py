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


def execute(tmp, name, steps, reads, image, timeout=180, drive_reads=None, extra=(),
            program=("-cartcrt", str(ROOT / "1541-diagnostic.crt"))):
    lines = []
    number = 0

    def stop(symbol):
        nonlocal number
        number += 1
        lines.extend((f"break {labels[symbol]:04x}", "g", f"del {number}"))

    stop("menu_wait")
    for key, symbol in steps:
        if isinstance(key, tuple):              # a raw monitor line
            lines.append(key[0])
            continue
        elif key is not None:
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
            *program, "-moncommands", str(commands),
            "-logfile", str(tmp / f"{name}.vice.log")]
    args.extend(extra)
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

        labels["charset"] = 0x3800
        result = execute(tmp, "baseline", [("B", "bl_wait")],
                         {"nfail": 1, "easy_ram_ok": 1, "charset": 2048}, image)
        assert result["nfail"] == b"\0" and result["easy_ram_ok"] == b"\1", result
        # the RAM test overwrites $3800: the RAM character set must have been rebuilt
        cs = result["charset"]
        assert cs[0x20 * 8:0x21 * 8] == bytes(8) and cs[0x5C * 8:0x5D * 8] == bytes.fromhex("0040201008040200"), cs[:64]
        print("PASS baseline: no failures, C64 RAM and drive tests completed", flush=True)

        result = execute(tmp, "baseline-disk", [("R", "bl_wait")],
                         {"nfail": 1, "sector_state": 1}, image)
        assert result == {"nfail": b"\0", "sector_state": b"\1"}, result
        print("PASS disk baseline: init, 18/0, seeks and half-steps with no failures", flush=True)

        result = execute(tmp, "baseline-disk-none", [("R", "bl_wait")],
                         {"nfail": 1, "sector_state": 1}, None)
        assert result == {"nfail": b"\1", "sector_state": b"\4"}, result
        print("PASS disk baseline without a disk fails at initialization", flush=True)

        result = execute(tmp, "baseline-no-disk", [("B", "bl_wait")],
                         {"nfail": 1, "baseline_skipped": 1, "easy_ram_ok": 1}, None)
        assert result == {"nfail": b"\0", "baseline_skipped": b"\0",
                          "easy_ram_ok": b"\1"}, result
        print("PASS no-disk baseline: no failures without a disk", flush=True)

        result = execute(tmp, "alignment", [("A", "alignment_wait")],
                         {"align_done": 1, "align_read_track": 35, "align_center": 35},
                         image, timeout=600)
        assert result["align_done"] == b"\x23", result
        assert list(result["align_read_track"]) == list(range(1, 36)), result
        assert all(value >= 14 for value in result["align_center"]), result
        print("PASS alignment table: all 35 tracks read and centered", flush=True)

        speed_reads = {"ev_count": 1, "ev_rpm_lo": 32, "ev_rpm_hi": 32,
                       "sector_state": 1, "sector_data": 256, "n_rel": 1, "tot_valid": 2,
                       "tot_sync": 2}
        # The drive's speed zone follows DOS's last seek, and a reset leaves it at 3 whatever
        # track the head is on: put in what DOS would have set for track 18 (zone 2) once the first payload
        # is about to run (a poke at start-up can be overwritten by the drive's own boot).
        run_a_while = [("S", "drv_run_exec"), (("f 8:1c00 8:1c00 44",), None)] + [(None, "drv_run_exec")] * 5 + [(" ", "speed_keys")]
        for rpm in (30000, 27000, 31400):
            result = execute(tmp, "speed-%d" % rpm,
                             run_a_while + [("Q", "menu_wait"), ("V", "sector_loop"),
                                            ("R", "sector_loop")],
                             speed_reads, image, timeout=300, extra=("-drive8rpm", str(rpm)))
            count = result["ev_count"][0]
            readings = [result["ev_rpm_hi"][i] << 8 | result["ev_rpm_lo"][i] for i in range(count)]
            target = rpm // 10
            assert count >= 10, (rpm, count)         # about two readings a burst
            assert all(abs(value - target) <= 10 for value in readings), (rpm, readings)
            assert result["n_rel"][0] == 10, result
            # DOS is intact afterwards: a normal sector read still matches the image.
            assert result["sector_state"] == b"\1", result
            assert result["sector_data"] == image.read_bytes()[91392:91392 + 256]
            print("PASS speed test at %.1f RPM: %d readings, min %.1f max %.1f" % (
                target / 10, count, min(readings) / 10, max(readings) / 10), flush=True)
            assert digest(image) == original

        result = execute(tmp, "speed-no-disk",
                         [("S", "drv_run_exec")] + [(None, "drv_run_exec")] * 2 + [(" ", "speed_keys")],
                         {"ev_count": 1, "burst_no": 1, "tot_valid": 2, "tot_sync": 2}, None,
                         timeout=300)
        assert result["ev_count"] == b"\0" and result["burst_no"][0] >= 3, result
        assert result["tot_valid"] == b"\0\0" and result["tot_sync"] != b"\0\0", result
        print("PASS speed test without a disk: keeps trying, no revolutions, no sync reported", flush=True)

        result = execute(tmp, "half-steps",
                         [("H", "head_loop"), (0x88, "head_loop"), (0x8B, "head_loop"),
                          (0x88, "head_loop"), (0x85, "head_loop")],
                         {"step_phase": 1, "step_active": 1, "job_res": 1}, image)
        assert result == {"step_phase": b"\x21", "step_active": b"\0", "job_res": b"\1"}, result
        print("PASS head exerciser half-steps: out, in, out, then bump recalibrates", flush=True)

        result = execute(tmp, "viewer", [("V", "sector_loop"), ("R", "sector_loop")],
                         {"sector_state": 1, "sector_data": 256}, image)
        assert result["sector_state"] == b"\1", result["sector_state"]
        assert result["sector_data"] == image.read_bytes()[91392:91392 + 256]
        print("PASS viewer: track 18 sector 0 matches all 256 disk bytes", flush=True)

        result = execute(tmp, "directory", [("D", "dir_wait")],
                         {"dir_bad": 1, "dir_opened": 1, "dir_eof": 1,
                          "dir_count": 1, "iec_err": 1, "drv_stat": 40}, image)
        assert result["dir_bad"] == b"\0" and result["dir_opened"] == b"\0", result
        assert result["dir_eof"] != b"\0", result
        assert result["dir_count"][0] >= 2, result
        assert digest(image) == original
        print("PASS directory: completed and closed; disk image unchanged", flush=True)

        # The drive on unit 9 alone: it is the one selected, and the tools use it.
        unit9 = ("-drive8type", "0", "-drive9type", "1541", "-drive9truedrive",
                 "-9", str(image))
        result = execute(tmp, "unit9", [("D", "dir_wait"), ("Q", "menu_wait"),
                                        ("V", "sector_loop"), ("R", "sector_loop")],
                         {"drv_dev": 1, "found": 1, "dir_count": 1, "dir_bad": 1,
                          "sector_state": 1, "sector_data": 256}, None, extra=unit9)
        assert result["drv_dev"] == b"\x09" and result["found"] == b"\x02", result
        assert result["dir_count"][0] >= 2 and result["dir_bad"] == b"\0", result
        assert result["sector_state"] == b"\1", result
        assert result["sector_data"] == image.read_bytes()[91392:91392 + 256]
        print("PASS unit 9 alone: selected at start; directory and viewer use it", flush=True)

        # A DOS command that fails keeps a buffer (DOS 2.6 does not give it back);
        # the next tool closes everything, frees it and runs.
        def command(text):
            return ([("C", "command_loop")] + [(c, "command_loop") for c in text] +
                    [(0x0D, "command_confirm"), ("Y", "select_return_wait"),
                     ("Q", "menu_wait")])
        result = execute(tmp, "leak", command("C:COPY=NOPE") +
                         [("V", "sector_loop"), ("R", "sector_loop")],
                         {"sector_state": 1, "sector_data": 256}, image,
                         drive_reads={"bufuse": (0x024F, 1)})
        assert result["sector_state"] == b"\1", result
        assert result["sector_data"] == image.read_bytes()[91392:91392 + 256]
        assert result["bufuse"][0] & 0x0F == 0, result
        assert digest(image) == original
        print("PASS buffer DOS kept after a failed command is freed; viewer runs", flush=True)

        # The payloads' parameter and result block lies in DOS's BAM buffer: after the
        # baseline, a scratch must not write that back as the disk's BAM.
        scratch_image = tmp / "scratch.d64"
        scratch_image.write_bytes(image.read_bytes())
        result = execute(tmp, "bam", [("D", "dir_wait"), ("Q", "menu_wait"),
                                      ("B", "bl_wait"), ("Q", "menu_wait")] +
                         command("S:*"), {"nfail": 1, "drv_stat": 40}, scratch_image,
                         timeout=300)
        assert result["nfail"] == b"\0", result
        assert result["drv_stat"].startswith(b"01, FILES SCRATCHED,01"), result
        listing = subprocess.run(["c1541", "-attach", str(scratch_image), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert '"diagtest' in listing.lower() and " id 2a" in listing.lower(), listing
        assert "664 blocks free" in listing.lower(), listing
        print("PASS baseline then scratch: DOS rereads the BAM; name, ID and free count intact",
              flush=True)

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

        stress_image = tmp / "stress.d64"
        stress_image.write_bytes(image.read_bytes())
        labels["screen"] = 0x400
        result = execute(tmp, "stress",
                         [("W", "fileperf_confirm"), ("Y", "fileperf_wait")],
                         {"fp_pass": 1, "fp_failed": 1, "screen": 880}, stress_image,
                         timeout=900)
        shown = "".join(chr(c + 96 if 1 <= c <= 26 else c) for c in
                        (b & 127 for b in result["screen"]))
        shown = "\n".join(shown[i:i + 40].rstrip() for i in range(0, 880, 40))
        print(shown, flush=True)
        assert "Read track 35" in shown and "Pass 2 of 2 verify" in shown, shown
        assert result["fp_pass"] == b"\x03" and result["fp_failed"] == b"\0", shown
        listing = subprocess.run(["c1541", "-attach", str(stress_image), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert "diag-perf" in listing.lower() and "664 blocks free" in listing.lower(), listing
        assert listing.count('"') == 2, listing          # the disk name only: no file left
        data = stress_image.read_bytes()
        for track, offset in ((1, 0), (35, 666 * 256)):
            assert data[offset:offset + 256] == bytes(i ^ track for i in range(256)), track
        print("PASS stress test: format, 32 KB file, two passes on tracks 35, 18 and 1",
              flush=True)

        # Our own format, on a disk that has never been formatted: every track must
        # verify, and DOS must then see an empty 1541 disk with the ID we wrote.
        blank = tmp / "blank.d64"
        blank.write_bytes(bytes(174848))
        result = execute(tmp, "fmt", [("F", "fmt_confirm"), ("Y", "fmt_wait")],
                         {"fmt_bad": 1}, blank, timeout=900)
        assert result == {"fmt_bad": b"\0"}, result
        listing = subprocess.run(["c1541", "-attach", str(blank), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert '"diagnostic' in listing.lower() and " di 2a" in listing.lower(), listing
        assert "664 blocks free" in listing.lower(), listing
        print("PASS F format: blank disk, 35 tracks verified, empty directory with ID DI",
              flush=True)

        again = tmp / "again.d64"
        again.write_bytes(image.read_bytes())
        result = execute(tmp, "fmt2", [("F", "fmt_confirm"), ("Y", "fmt_wait")],
                         {"fmt_bad": 1}, again, timeout=900)
        listing = subprocess.run(["c1541", "-attach", str(again), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert result == {"fmt_bad": b"\0"} and "HELLO" not in listing.upper(), (result, listing)
        assert "664 blocks free" in listing.lower(), listing
        print("PASS F format: a used disk is erased", flush=True)

        locked = tmp / "locked.d64"
        locked.write_bytes(image.read_bytes())
        before = digest(locked)
        result = execute(tmp, "fmt3", [("F", "fmt_confirm"), ("Y", "fmt_wait")],
                         {"fmt_bad": 1, "fmt_first": 1, "fmt_stat": 1}, None,
                         timeout=300, extra=("-attach8ro", str(locked)))
        assert result == {"fmt_bad": b"\1", "fmt_first": b"\1", "fmt_stat": b"\2"}, result
        assert digest(locked) == before
        print("PASS F format: write-protected disk stops on track 1, disk untouched", flush=True)

        format_image = tmp / "format.d64"
        format_image.write_bytes(image.read_bytes())
        result = execute(tmp, "format",
                         [("Z", "format_confirm"), ("Y", "format_sector"),
                          ("Q", "format_cancel_after")],
                         {"track": 1, "sector": 1, "job_res": 1}, format_image,
                         timeout=180)
        assert result == {"track": b"\1", "sector": b"\0", "job_res": b"\1"}, result
        listing = subprocess.run(["c1541", "-attach", str(format_image), "-list"],
                                 check=True, stdout=subprocess.PIPE, text=True).stdout
        assert "DIAGNOSTIC" in listing.upper() and "HELLO" not in listing.upper(), listing
        print("PASS slow format: disposable disk formatted; first sector read back",
              flush=True)

        result = execute(tmp, "scan", [("E", "scan_wait")],
                         {"track": 1, "badlo": 1, "badhi": 1}, image, timeout=300)
        assert result == {"track": b"\x24", "badlo": b"\0", "badhi": b"\0"}, result
        assert digest(image) == original
        print("PASS scan: all 683 sectors, no errors; disk image unchanged", flush=True)

        assert digest(image) == original
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    os.chdir(ROOT)
    main()
