# Drive Diagnostic Cartridge (1541 / 1570 / 1571)

A clean-room diagnostic cartridge for Commodore 1541, 1570 and 1571 disk drives,
run from a C64 (EasyFlash image, e.g. on a Kung Fu Flash). It tests a drive's
electronics and mechanics, reads disks without relying on a working drive DOS where
it can, and reports what it finds in plain language.

It is written in ca65 assembly. The C64 side never calls the KERNAL: it has its own
screen, keyboard and bit-banged IEC code, so a damaged KERNAL cannot hide a drive
fault. Small 6502 programs ("payloads") are sent into the drive's RAM, run there,
and their results read back.

> **Status: work in progress, mostly untested on real drives.** The code is covered by
> a host 6502 simulator and, for the 1541, by headless VICE with the real drive ROM.
> Real-drive testing has only just begun. See [Verification status](#verification-status).
> Several functions write to disks or stress the mechanism; see [Safety](#safety).

The project is clean-room. Nothing is copied from World of Jani's 1541 Diagnostic
Cartridge, Zibri's speed test, Commodore code or magazine listings; behaviour comes
from public documentation and from reading the drive and KERNAL ROMs to learn the
protocols. A `LICENSE` file (MIT is intended) has not been added yet.

## Requirements and build

- cc65 (`ca65`, `ld65`); set `CC65_HOME` if it is not at `~/retro/emulators/cc65`.
- Python 3, and `cartconv` from VICE to make the CRT.
- For emulator runs and the VICE tests: VICE (`x64sc`, `c1541`).

```
make             # build diag.crt (EasyFlash)
make test        # host tests on the 6502 simulator; no emulator needed
make vice-test   # headless VICE 1541 integration run on temporary disk images
make clean
```

`DRIVES/` (reference drive ROM images) and `orig/` (the Jani cartridge, as a
behaviour reference) are local, git-ignored material. `DRIVES/` is needed to
regenerate the ROM checksums (`tools/mkrefs.py` makes `src/refs.inc`) and as the
emulator's drive ROMs. No ROM bytes are embedded in the cartridge.

## Running

On hardware, write `diag.crt` to an EasyFlash-compatible cartridge, connect the
drive(s), and power the C64 on. Units 8-11 are probed at start-up.

In VICE: `./run.sh [1541|1542|1570|1571]` starts VICE with true-drive emulation and
the real ROMs. It creates `diagnostic-test.d64` once (with a `HELLO` entry) and
attaches it read/write to unit 8; pass `-8 other.d64` to use another image (a 1571
needs a D71 for two-sided tests).

## Using it

```
Rad Restoration 1541 Diagnostic v0.1
                                         <- main menu: one line per tool
 B  Baseline (no disk needed)
 ...
Drive 0(8)  0(9)  1(0)  1(1)  (P)robe    <- row 23: drive selector (fixed)
00, OK,00,00                             <- row 24: last DOS status of that drive
```

- **Pages** have the topic as their title; only the main menu shows the cartridge
  title. Rows 23 and 24 never scroll.
- **Drive selection:** the keys **8 9 0 1** select unit 8, 9, 10, 11 wherever a page
  is waiting for a key. White = answered the probe, dark = absent, reverse = selected.
  **P** (main menu) probes the four units again.
- **Function keys:** the C64's F2/F4/F6/F8 are Shift+F1/F3/F5/F7; the head exerciser
  lists them by their F-number.
- Results use **OK / Fail / Skipped / Done** in a fixed column. *Done* means a command
  was sent but only an observer can tell whether the drive did it (LED, head, motor).
- Errors keep the drive's own codes (DOS status, job result `$xx`, IEC error) and add
  a hint; a read error is not assumed to mean "no disk".
- Tools refuse to run while DOS buffers are allocated (open files).

## Tools

| Key | Tool | Needs disk | Writes disk |
|-----|------|:----------:|:-----------:|
| B | Baseline (no disk needed) | no | no |
| R | Baseline (disk required) | yes | no |
| H | Head exerciser | partly | no |
| S | Speed test | helps | no |
| V | Sector viewer | yes | no |
| E | Scan disk for errors (1541) | yes | no |
| G | Scan 1571 two-sided disk | yes | no |
| T | Timed disk read | yes | no |
| D | Directory | yes | no |
| A | Alignment check | yes (reference disk) | no |
| W | File performance test | yes | **yes** |
| M | Show disk BAM | yes | no |
| I | Initialize disk | yes | no |
| K | DOS format | yes | **erases** |
| L | Validate disk | yes | **changes** |
| C | Send DOS command | yes | **possibly** |
| F | Slow format | yes | **erases** |
| 7 | 1571 mode and side | no | no |
| 6 | 1570/1571 CIA timers (passive; `T` then runs an active test) | no | no |

**Baseline (B).** C64 RAM test; IEC bus idle levels; drive DOS status (00, 73 and 74
accepted); ROM checksum per 2 KB block against known images, with a damaged-block map
(both halves for 32 KB ROMs); drive RAM test (non-destructive pattern and address-line
test, two copies so each tests the pages the other occupies); both VIAs (timers,
shift register, stuck data bus); a head bump; a 2 s on / 2 s off LED pulse (you
observe it); the raw write-protect and sync sensor bits.

**Baseline with disk (R).** DOS initialize, a read of track 18 sector 0 (checks the
1541 format byte), seeks to tracks 18, 35 and 1, half-steps in both directions, and
the sensors. Every failure counts, since a readable disk is expected.

**Head exerciser (H).** F1 bump, F3/F4 seek track 18/35, F5 LED pulse, F7 and F6
half-step out/in and return, F2 motor pulse, **K** reverse knock (seeks track 35, steps
inward against the stop 20 times, has DOS recalibrate: it deliberately stresses the
mechanism and runs without confirmation), **M** manual half-track stepping (F1/F3
step, F5/F7 motor, Q recalibrates and leaves). Switching drives updates the footer
without redrawing the page.

**Speed test (S).** Stops the spindle, waits about 6 s, restarts it and prints one
line per measured revolution from motor-on: time, RPM, a flag and a bar showing the
reading against the limits (green within, red outside, grey slow). A 1541 has no
index sensor, so a revolution is the interval between two sightings of the same
sector header with every other sector of the track seen exactly once in between; a
missed or duplicate header restarts the attempt rather than being reported as a
revolution. Readings below 200 RPM are shown with `?` and left out of the figures.
It needs no working DOS (DOS is only asked to park the head on track 18, and if it
cannot read the disk the test goes on). The report gives revolutions, average, min,
max, wobble, time of the first header and of the first in-limits reading (slow
spin-up is flagged above 3.0 s), and a verdict: Speed OK, Too slow, Too fast,
Unstable, Drifts out of limits, too few revolutions or only slow readings. With nothing
readable it keeps trying for about 25 s, then reports header, no-sync and bad counts
with a hint (no sync suggests no disk, a stopped motor or a read-electronics fault).
Limits default to 295.0-305.0 RPM; F1/F3 move the lower limit and F5/F7 the upper
one, 1 RPM per press, and the report redraws. Any key stops the trace; R repeats. The
trace arrives in bursts of a few seconds (the drive cannot talk while a burst runs);
only the first burst is timed from motor-on, later ones are marked `+`.

**Alignment check (A).** Needs a known-good 1541 disk formatted on an aligned drive.
Starts at once, drawing all 35 tracks in two columns (`Tr Rd On% Btw%`) and filling
each row in as it is read; any key stops it. *Rd* is the track whose header was
actually read (green when it matches); *On%* is valid headers among candidate headers
at the track centre; *Btw%* the same half a track inward (best near 0). `*` marks a
capture timeout, `-` no candidates. Afterwards **H** gives a detailed centre / out /
in comparison on tracks 2, 18 and 34 and **S** a two-pass DOS read check of every
sector. These are observations, not calibrated alignment limits; the colours are
display thresholds. Read errors can have causes other than alignment.

**Disk tools.** *V* views all 256 bytes of a sector (T/U track, S/A sector, N/P page,
M 35/70-track layout). *E* and *G* read every sector (683 / 1366) and count errors;
Q or RUN/STOP cancels between sectors. *T* times DOS reads of track 18 (includes IEC
and DOS overhead; not RPM). *D* lists the directory 21 lines per page through DOS
channel 0, without sending an initialize or raw jobs. *M* shows the BAM (`.` free,
`#` used, `!` count mismatch; A/B side; N/P pages). *I* sends a DOS initialize.
1571 two-sided operations need the drive already in 1571 mode; `7` sends the mode and
side commands (A-D).

**Destructive tools.** *K* is a DOS format with an editable name and ID. *F* is a slow
format: DOS format, then reads, rewrites and verifies every sector (683 or 1366),
stopping on the first failure. *L* is DOS validate. *W* writes a 1,024-byte file
(`DIAG-PERF`), reads it back, verifies it and scratches it (the scratch removes every
file with that exact name), optionally after formatting first (`F`), then times DOS
reads on tracks 1 and 35. *C* sends any DOS command you type (up to 32 characters; F3
then 8/9/0/1 types that digit). Each of these asks for explicit confirmation. Use
disposable disks.

**1570/1571 CIA (6).** Identifies known 1570 / standalone 1571 ROMs (not the 1571CR),
then shows two snapshots of each CIA timer about 31,000 cycles apart and the control
registers. `T` offers an active test of timer counting, underflow, one-shot stop,
cascade and interrupt-status/mask. The active test cannot restore the timer latches
and interrupt mask, so **power-cycle the drive afterwards**. It does not test the IRQ
line, ports, TOD or serial I/O.

## Safety

- **Erase/overwrite:** K, F, W (with F), L and any command typed into C. A disk you
  care about must not be in the drive.
- **Mechanical stress:** reverse knock steps against the inner stop; the head state is
  uncertain if it is interrupted, and the screen says to power-cycle then.
- **Payload runs:** while a payload runs the drive does not answer the bus. If
  communication fails after one started, the head or timers may be in an unknown
  state; power-cycle the drive.
- Tests that need a disk say so and stop with the drive's own error if it cannot be
  read.

## Verification status

"Host" = 6502 simulator tests (`make test`). "VICE" = headless x64sc with the real 1541
ROM on temporary disks (`make vice-test`). Emulator success does not prove hardware
success, and VICE cannot inject faults.

| Area | Host | VICE (1541) | Real drive |
|------|:----:|:-----------:|:----------:|
| Boot, probe, drive selection, footer | yes | yes | yes |
| Baseline B | yes | yes | run; a "Drive DOS" check reported FAIL on a good drive, cause unknown |
| Baseline R | yes | yes | not reported |
| Head bump, seeks | yes | yes | bump OK without a disk; seeks fail as expected without one |
| Half-steps, motor pulse, LED | yes | manual stepping yes | not reported |
| Reverse knock | yes | no | no |
| Speed test | yes | yes (270, 300, 314 RPM) | no |
| Alignment table | yes | all 35 tracks read | no |
| Alignment detail (H) | yes | between-track sample timed out | no |
| Sector viewer, error scan | yes | yes | no |
| Directory | yes | yes | no |
| Timed read, BAM, initialize | yes | no | no |
| File performance | yes | write/read/scratch yes; outer-track reads fail (see below) | no |
| Slow format | yes | first sector only | no |
| DOS format, validate, command console | yes | no | no |
| 1570/1571 features, CIA tests | yes | no | no |

## Known issues

- **File performance, outer-track reads (VICE):** after the file is scratched, the
  buffer-in-use guard sees DOS allocation byte `$024F = $F8` (buffer 3 allocated), so
  the timed reads on tracks 1 and 35 do not start. The guard has deliberately not been
  bypassed; the owner of buffer 3 is not understood. `make vice-test` reports this as a
  failure.
- **Startup probe hang on a C128 (reported):** with no drive and with one drive on unit
  9. Not reproduced in x128 (`-go64`). All CIA1 timer waits now have a software bound,
  startup warns if the timer never counts, and the probe shows progress dots; the
  cause is unconfirmed.
- **"Drive DOS" baseline failure on a real drive:** the failing status code was not
  visible. The baseline now keeps it for the final summary; run again and note it.
- **Persistent motor-on** is not reliable: DOS stops an idle motor on its own timer.

## Remaining work

Not yet implemented:

1. **Accelerated formatter.** `K` is a standard DOS format and `F` is DOS format plus
   verification; a genuinely faster formatter is not written.
2. **Reliable motor-on control** in the head exerciser (see above).
3. **1570/1571 specifics:** MFM and burst-mode tests, a second-head alignment check,
   a full 6526 test (IRQ line, ports, TOD, serial), 1571CR support, and checking
   side-2 handling on real D71 media. The 1571 pages are host-simulated only.
4. **C128-native version.** One image cannot carry both C64 and C128 cartridge headers
   (their signatures clash at `$8007`), so this would be a separate image.
5. **LICENSE** (MIT intended; the copyright holder's name is needed).
6. **Persisting reference data** for the alignment check, so one drive can be compared
   with another.

Decided but waiting:

7. **Head exerciser tidy-up.** Drop the separate manual half-step page and use F6/F7
   for in/out half-steps without the return on the main page. Deferred by the user.
8. **UI pass** after real-hardware use: wording, key layout and workflow ordering.

To validate on hardware (everything marked "no" above), in this order: baseline B and R
on a good drive with a disk, speed test, alignment, then the same on the problem drive;
destructive tools only with disposable disks.

To investigate: the file-performance buffer-3 issue; the C128 probe hang; the real
"Drive DOS" status; whether the 6 s spindle rest before the speed test is long enough
on a real drive; the 200 RPM reliability floor and the default speed limits; whether
the alignment percentages need calibration against known-good and known-bad drives.

## Repository layout

```
src/        C64 side (ca65): main, sector, fileperf, headmanual, reverse, speed,
            iec, drv, video, keys, c64test, rpm_math, easyboot; refs.inc (generated)
drive/      payloads that run inside the drive, and shared capture/decoder includes
inc/        shared constants (hw.inc for the C64, drive.inc for drive RAM)
tools/      mkeasy.py (CRT packaging), mkrefs.py (ROM checksum table)
test/       sim6502.py (host 6502 simulator), test_*.py, vice_1541.py (VICE harness)
cart.cfg    link map for the cartridge
run.sh      launch in VICE
NOTES.md    developer notes: architecture, protocol facts, internals, testing
```

See [NOTES.md](NOTES.md) for how it works and for the hard-won protocol facts.
