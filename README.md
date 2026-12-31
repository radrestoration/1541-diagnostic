# Drive Diagnostic Cartridge (1541 / 1570 / 1571)

A clean-room diagnostic cartridge for Commodore 1541, 1570 and 1571 disk drives,
run from a C64 (EasyFlash image, e.g. on a Kung Fu Flash). It tests a drive's
electronics and mechanics, reads disks without relying on a working drive DOS where
it can, and reports what it finds in plain language.

It is written in ca65 assembly. The C64 side never calls the KERNAL: it has its own
screen, keyboard and bit-banged IEC code, so a damaged KERNAL cannot hide a drive
fault. Small 6502 programs ("payloads") are sent into the drive's RAM, run there,
and their results read back.

> **Status: test version (v0.5).** The code is covered by
> a host 6502 simulator and, for the 1541, by headless VICE with the real drive ROM.
> Real-drive testing has only just begun. See [Verification status](#verification-status).
> Several functions write to disks or stress the mechanism; see [Safety](#safety).
>
> This is a test version - there is a lot of checking to do still with functions, 
> user interface consistency and so forth. This code "works" as it stands but double
> check any finding with other tools. 

The project is clean-room. Although heavily inspired by, no code is copied from 
World of Jani's 1541 Diagnostic Cartridge, Zibri's speed test, Commodore code or 
magazine listings; behaviour comes from public documentation and from reading the 
drive and KERNAL ROMs to learn the protocols. 

Released under the [MIT License](LICENSE).

<p align="center">
  <img src="screenshots/menu.png" alt="The main menu" width="30%">
  <img src="screenshots/baseline.png" alt="Baseline tests" width="30%">
  <img src="screenshots/speed.png" alt="Speed test" width="30%">
</p>
<p align="center">
  <img src="screenshots/alignment.png" alt="Alignment check" width="30%">
  <img src="screenshots/scan.png" alt="Disk error scan" width="30%">
  <img src="screenshots/viewer.png" alt="Sector viewer" width="30%">
</p>

The pictures in `screenshots/` come from real runs in VICE with the real 1541 ROM
(`python3 tools/screenshots.py`). Every screen is shown in
[screenshots/GALLERY.md](screenshots/GALLERY.md).

## Requirements and build

- cc65 (`ca65`, `ld65`); set `CC65_HOME` if it is not at `~/retro/emulators/cc65`.
- Python 3, and `cartconv` from VICE to make the CRT.
- For emulator runs and the VICE tests: VICE (`x64sc`, `c1541`).

```
make             # build 1541-diagnostic.crt (EasyFlash)
make test        # host tests on the 6502 simulator; no emulator needed
make vice-test   # headless VICE 1541 integration run on temporary disk images
make clean
make release     # versioned zip + SHA256SUMS in build/release/ (committed tree only)
make publish TAG=v0.5.0   # tag, push, GitHub release (gh); notes come from CHANGELOG.md; DRY=1 previews
```

`DRIVES/` (reference drive ROM images) is local, git-ignored material. It is needed to
regenerate the ROM checksums (`tools/mkrefs.py` makes `src/refs.inc`) and as the
emulator's drive ROMs. No ROM bytes are embedded in the cartridge.

## Running

On hardware, write `1541-diagnostic.crt` to an EasyFlash-compatible cartridge, connect the
drive(s), and power the C64 on. Units 8-11 are probed at start-up.

In VICE: `./run.sh [1541|1542|1570|1571]` starts VICE with true-drive emulation and
the real ROMs. It creates `diagnostic-test.d64` once (with a `HELLO` entry) and
attaches it read/write to unit 8; pass `-8 other.d64` to use another image (a 1571
needs a D71 for two-sided tests).

## Using it

```
Rad Restoration 1541 Diagnostic v0.5
                                         <- main menu: one line per tool
 B  Baseline (no disk needed)
 ...
Drive  08   09   10   11   Probe       <- row 23: drive selector (fixed)
00, OK,00,00                             <- row 24: last DOS status of that drive
```

- **Pages** have the topic as their title; only the main menu shows the cartridge
  title. Rows 23 and 24 never scroll.
- **Drive selection:** the keys **8 9 0 1** select unit 8, 9, 10, 11 wherever a page
  is waiting for a key. Each unit (08-11) sits on a background: green if the drive answered the probe, dark grey if not. The key digit is brighter, and yellow on the selected drive. `Probe` always has a light grey background. The menu is drawn first, so you see *Scanning units 8-11* and the drives light up as they answer.
  **P** probes the four units again, on any page that is waiting for a key (not while typing a DOS command), keeping the selected drive if it still answers. While a probe runs, row 24 shows
  *Scanning units 8-11* (drives light up as they answer); the selected drive's status appears when it is done.
- **Leaving a page:** the third line from the bottom says what to do. A finished page:
  **Q** exits, **Space** runs it again; a drive key only changes the drive. A page with
  its own keys: **Q** exits. Destructive tools act only on **Y**. While a test runs, any
  key stops it. The DOS command console's entry line keeps STOP as its exit.
- **Function keys:** the C64's F2/F4/F6/F8 are Shift+F1/F3/F5/F7; the head exerciser
  lists them by their F-number.
- A small spinner turns while the drive is busy and is erased when the result prints.
- Confirmation pages have a red warning and a white *Y to start* (or *Y to send*) line.
- A test or action ends with one line: **Passed**, **Done**, **Failed** or **Stopped**.
- Step results use **OK / Fail / Skipped / Done** in a fixed column. *Done* means a command
  was sent but only an observer can tell whether the drive did it (LED, head, motor).
- Errors keep the drive's own codes (DOS status, job result `$xx`, IEC error) and add
  a hint; a read error is not assumed to mean "no disk".
- Before a tool uses drive RAM it closes any drive file left open (as CLOSE 15 does) and
  frees buffers DOS kept after a file write or a failed command. It refuses only if a
  file stays open; reset the drive then.

## Tools

| Key | Tool | Needs disk | Writes disk |
|-----|------|:----------:|:-----------:|
| B | Baseline (no disk needed) | no | no |
| R | Baseline (disk required) | yes | no |
| H | Head exerciser | partly | no |
| S | Speed test | helps | no |
| V | Sector viewer | yes | no |
| E | Disk error scan (1541) | yes | no |
| G | Scan 1571 two-sided disk | yes | no |
| T | Timed disk read | yes | no |
| D | Directory | yes | no |
| A | Alignment check | yes (reference disk) | no |
| W | Write stress test | yes | **erases** |
| M | Disk BAM | yes | no |
| F | Format: writes and reads back every track | no | **erases** |
| L | Validate disk | yes | **changes** |
| C | Send DOS command | yes | **possibly** |
| 7 | 1571 mode and side | no | no |
| 6 | 1570/1571 CIA timers (passive; `T` then runs an active test) | no | no |

**Baseline (B).** C64 RAM test; IEC bus idle levels; that the drive responds (any status reply
counts); ROM checksum per 2 KB block against known images, with a damaged-block map
(both halves for 32 KB ROMs); drive RAM test (non-destructive pattern and address-line
test, two copies so each tests the pages the other occupies); both VIAs (timers,
shift register, stuck data bus); a head bump; a 2 s on / 2 s off LED pulse (you
observe it); the raw write-protect and sync sensor bits.

**Baseline with disk (R).** DOS initialize, a read of track 18 sector 0 (checks the
1541 format byte: if it is wrong, a yellow *No 1541 directory* warning, not a failure), seeks to tracks 18, 35 and 1, half-steps in both directions, and
the sensors. Every failure counts, since a readable disk is expected.

**Head exerciser (H).** F1 bump, F2 motor pulse, F3/F4 seek track 18/35, F5 LED
pulse, F6 and F7 half-step in/out and leave the head there (the first step parks it on
track 18 through DOS, so it needs a readable disk; the position is shown as T17.5 and so
on; any key other than F2/F5/F6/F7 has DOS recalibrate first), **K** reverse knock (seeks
track 35, steps inward against the stop 20 times, has DOS recalibrate: it deliberately
stresses the mechanism and runs without confirmation). Switching drives updates the footer
without redrawing the page.

**Speed test (S).** Shows the speed straight away and keeps measuring until a key is
pressed: the latest reading in RPM (green within the limits, red outside, grey if too
slow to trust), then the average, minimum and maximum of
the last ten readings, the number of turns, and a verdict from the third reading on:
Speed OK, Too slow, Too fast, Unstable, too few revolutions or only slow readings. The
motor is not stopped first, so a drive that is still spinning up shows its low readings
rather than being given up on. A 1541 has no index sensor, so a revolution is the
interval between two sightings of the same sector header with every other sector of the
track seen exactly once in between; a missed or duplicate header restarts the attempt.
Readings below 200 RPM are left out of the figures. On a disk with sync marks but no 1541
headers (an Apple II disk, say) it times a turn from the return of the same raw block and says
so ("Timed from raw blocks, no headers"); a blank or
unformatted disk with no sync at all still cannot be measured. It sends the drive no DOS commands: it
starts the motor itself, measures whatever track the head is on and switches the motor
off at the end, so a disk DOS cannot read does not matter. While
nothing can be measured it shows header, no-sync and bad-block counts with a hint (no
sync suggests no disk, a stopped motor or a read-electronics fault). The limits are
fixed at 295.0-305.0 RPM.
The drive cannot talk while a burst of measurements
runs, so the display refreshes about once a second.

**Alignment check (A).** Needs a known-good 1541 disk formatted on an aligned drive,
with a readable track 18. Starts at once, drawing all 35 tracks in two columns
(`Tr Rd On% Btw%`) and filling each row in as it is read; any key stops it. DOS only
reads track 18: after that the cartridge steps the head itself, so unreadable tracks do
not lose the position. The head returns to track 18 at the end. Positions are counted from where
DOS found track 18, so a head that is a whole track out is not shown by this table. *Rd* is the track number
in the headers found there, of any disk ID (green when it matches); *On%* is headers
with the right track and this disk's ID among candidate headers at the track centre;
*Btw%* the same half a track inward (best near 0; nothing readable there counts as 0).
Where no track number can be read the row says `no sync`, `no header` or `bad header`.
`*` marks a capture timeout at the centre. A track is bad if its number is wrong or no
header of this disk is there; any bad track ends the check with a count and `Failed`.
These are observations, not calibrated alignment limits; the colours are display
thresholds, and a bad track can have causes other than alignment.

**Disk tools.** *V* views all 256 bytes of a sector (T/U track, S/A sector, N/- page,
M 35/70-track layout). *E* and *G* read every sector (683 / 1366) and show a table with one cell per
track (OK, or its bad-sector count) and the first bad sector's job code; any key stops. *T* times DOS reads of track 18 (includes IEC
and DOS overhead; not RPM). *D* lists the directory 21 lines per page through DOS
channel 0, without sending an initialize or raw jobs. *M* shows the BAM (`.` free,
`#` used, `!` count mismatch; A/B side; N/- pages).
1571 two-sided operations need the drive already in 1571 mode; `7` sends the mode and
side commands (A-D).

**Destructive tools.** *F* is our own format. The drive code in `drive/format.s` writes
every track (sector headers, empty data, gaps) and reads it back, one track per run, so
the page shows each track turning OK as it goes and says why one failed (no sync, sector 0
not found, bad header, bad data, or write protected). It carries on after a bad track,
ends with a count and `Failed`, and stops at once on a write-protected disk. It works on a
blank or foreign disk; when every track verifies, DOS writes the empty directory
(`DIAGNOSTIC`, ID `DI`). There are no retries: a marginal track is reported, not hidden.
It takes about a minute. 35 tracks only, and the 16 KB ROM does not have it (there `F` is the slow
format). Two more formats are not in the menu: *K* is a full DOS format with the fixed name `DIAGNOSTIC` (ID `DI`), **Y** confirms and **Q** exits. *Z* is the slow
format: DOS format, then reads every sector back, **Y** for 35 tracks
(683 sectors) or **B** for 70 (1366, 1571). The read pass shows the error scan's track grid,
each track turning OK as it passes; it stops on the first failure (marked `!!`). *L* is DOS validate. *W* is the *stress test*, which takes several
minutes and erases the disk: a full format; a 32 KB file (`DIAG-PERF`) written, read back, compared and
scratched (the scratch removes every file with that exact name); DOS reads timed on tracks 1 and 35; then two passes ("Pass 1 of 2", write then verify, with a spinner showing it is still working) that write every sector of tracks 35, 18 (not its BAM and
first directory sector) and 1, read them back and compare. It stops at the first failure.
The disk is formatted by the drive under test, so a misaligned drive can still pass: check
alignment separately (A). *C* sends any DOS command you type (up to 32 characters; F3
then 8/9/0/1 types that digit). Each of these asks for explicit confirmation. Use
disposable disks.

**1570/1571 CIA (6).** Identifies known 1570 / standalone 1571 ROMs (not the 1571CR),
then shows two snapshots of each CIA timer about 31,000 cycles apart and the control
registers. `T` offers an active test of timer counting, underflow, one-shot stop,
cascade and interrupt-status/mask. The active test cannot restore the timer latches
and interrupt mask, so **power-cycle the drive afterwards**. It does not test the IRQ
line, ports, TOD or serial I/O.

## Safety

- **Erase/overwrite:** K, Q, F, W (with F), L and any command typed into C. A disk you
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
| Baseline B | yes | yes | run (an earlier status-code check failed a good drive; since removed) |
| Baseline R | yes | yes | not reported |
| Head bump, seeks | yes | yes | bump OK without a disk; seeks fail as expected without one |
| Half-steps, motor pulse, LED | yes | half-steps only | not reported |
| Reverse knock | yes | no | no |
| Speed test | yes | yes (270, 300, 314 RPM) | no |
| Alignment table | yes | all 35 tracks read | no |
| Sector viewer, error scan | yes | yes | no |
| Directory | yes | yes | no |
| Timed read, BAM | yes | no | no |
| Stress test (W) | yes | format, 32 KB file write/read/scratch, outer reads, track passes | no |
| Format (F) | yes | all 35 tracks: blank, used and write-protected disks | no |
| Slow format (Z) | yes | first sector only | no |
| DOS format, validate, command console | yes | no | no |
| 1570/1571 features, CIA tests | yes | no | no |

## Known issues

- **Persistent motor-on** is not reliable: DOS stops an idle motor on its own timer.

## Remaining work

Not yet implemented:

1. **Reliable motor-on control** in the head exerciser (see above).
2. **1570/1571 specifics:** MFM and burst-mode tests, a second-head alignment check,
   a full 6526 test (IRQ line, ports, TOD, serial), 1571CR support, and checking
   side-2 handling on real D71 media. The 1571 pages are host-simulated only.
3. **C128-native version.** One image cannot carry both C64 and C128 cartridge headers
   (their signatures clash at `$8007`), so this would be a separate image.
4. **Persisting reference data** for the alignment check, so one drive can be compared
   with another.

Decided but waiting:

7. **UI pass** after real-hardware use: wording, key layout and workflow ordering.
8. **DOS and slow format (K, Z)** are not on the main menu: keep or drop them
   now that `F` is our own format. Format timing and the 2% allowance for a fast motor
   need real drives.
9. **Finished pages** still show *Y to start* above the result.

To validate on hardware (everything marked "no" above), in this order: baseline B and R
on a good drive with a disk, speed test, alignment, then the same on the problem drive;
destructive tools only with disposable disks.

To investigate: the 200 RPM reliability floor and the default speed limits; whether the
alignment percentages need calibration against known-good and known-bad drives.

## Repository layout

```
src/        C64 side (ca65): main, sector, fileperf, headmanual, reverse, speed,
            iec, drv, video, keys, c64test, rpm_math, easyboot; refs.inc (generated)
drive/      payloads that run inside the drive, and shared capture/decoder includes
inc/        shared constants (hw.inc for the C64, drive.inc for drive RAM)
tools/      mkeasy.py (CRT packaging), mkrefs.py (ROM checksum table),
            screenshots.py (README and gallery pictures from VICE)
test/       sim6502.py (host 6502 simulator), test_*.py, vice_1541.py (VICE harness)
screenshots/ README and gallery pictures (generated)
cart.cfg    link map for the cartridge
run.sh      launch in VICE
NOTES.md    developer notes: architecture, protocol facts, internals, testing
```

See [NOTES.md](NOTES.md) for how it works and for the hard-won protocol facts.

## 16 KB ROM build

`make rom16` builds a version to run from the C64's ROM sockets, for example on a One ROM,
instead of from a cartridge. It has the features of the EasyFlash cartridge except the
1570/1571 pages (6, 7, G), the 70-track slow format and the viewer's 1571 layout, and F is the
slow format (see Format).

| File | Replaces |
|---|---|
| `build/1541-diagnostic.bin` (16 KB) | a combined BASIC + KERNAL ROM (BASIC half first) |
| `build/1541-diagnostic-a000.bin` (8 KB) | the BASIC ROM |
| `build/1541-diagnostic-e000.bin` (8 KB) | the KERNAL ROM |

The release zip includes all three. Both halves are needed. The C64 starts straight into the diagnostic; BASIC and the KERNAL
are not available while it is installed. Tested in VICE only (`make rom16-test`), not on
hardware. The program is packed with our own format (rad-tools `pack/lzrep.py`, unpacked by
`src/rom/unpack.inc`); no extra tools are needed.
