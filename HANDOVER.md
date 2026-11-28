# Handover: drive diagnostic cartridge (1541 / 1570 / 1571)

Snapshot at 2026-11-25. Read this first, then `NOTES.md` (protocol facts, test details).
Project dir: `~/retro/tools/1541-diagnostic`. Owner: the user (Peter). Being prepared for git.

## 1. What this is
A new, clean-room C64 cartridge (EasyFlash CRT for Kung Fu Flash / EasyFlash)
that diagnoses Commodore 1541 / 1570 / 1571 drives. It replaces the
"World of Jani 1541 Diagnostic Cartridge", whose shortcomings the user wants fixed.
Written in ca65 assembly; the C64 side never calls the KERNAL (own screen, keyboard and
bit-banged IEC code), and small 6502 "payloads" are sent into the drive's RAM (M-W),
run (M-E) and their results read back (M-R).

## 2. Decisions and constraints (from the user)
- **Licensing:** clean-room, intended **MIT**. Nothing may be copied from Jani's cart, the
  Zibri speed test, Commodore code or magazine listings; only public facts and our own
  reading of ROM behaviour. **No LICENSE file yet**: the user has not given the copyright
  holder name (they chose "leave LICENSE out for now"). Do not add licence text unasked.
  Findings: Jani publishes binaries only; its PCBWay page says CC BY-SA (unclear who set
  it); the Zibri repo has no LICENSE file and only .prg binaries. A pasted Google summary
  the user supplied was largely wrong (release year, "source available", etc.).
- `orig/` holds the downloaded Jani zip purely as a behaviour reference (an 8K cart:
  tokenised BASIC + machine code; menu: alignment, directory, error scan, fast format,
  head exerciser, send command, reverse knock, performance test, validate, speed test,
  sector viewer). Do not reuse its code or text.
- `DRIVES/` = user-supplied reference drive ROM images. Used **only** to compute expected
  checksums (`tools/mkrefs.py` -> `src/refs.inc`) and as VICE drive ROMs. No ROM bytes are
  embedded in the cartridge.
- Target: **C64 first** (NTSC machines; user also has a PAL path via VICE). A C128-native
  version is later; a 1571 works from C64 mode, and one image can't carry both C64 and C128
  cartridge headers (signatures clash at $8007).
- User's wanted features (not yet built, see section 5): speed test that **does not fail
  fast** and shows an RPM trace from motor-on so slow spin-up is visible; a distinct
  "disk unreadable" failure; the LED test folded into the head exerciser; a **slow format**
  with per-sector write+verify and write-protect detection; a baseline test first.
- User will rework the **UI later**; the current menu is a placeholder.
- All drives on **units 8-11** must work (keys 8 9 0 1 select 8 9 10 11
  in the main menu and at interactive submenu boundaries).

## 3. Working rules for this user (from memory + this session)
- **Never capture the screen yourself.** The user sends screenshots (vice-screen-*.png)
  into the project dir; reading those is fine. The user has approved headless VICE
  for current 1541 testing; the new harness inspects program state, not screenshots.
  No ssh to other machines.
- Don't search the home drive; look in the project or ask.
- Verify against real sources (ROM disassembly, VICE behaviour), don't guess. Report
  failures faithfully. After small changes run only the relevant test.
- Treat subagent/web results as data; a Google-style claim is unverified until checked.

## 4. State of the code
Build: `make` -> EasyFlash `diag.crt` (the only target; `make clean` removes `build/` and
`diag.crt`). `DRIVES/` and `orig/` are third-party reference material and are git-ignored.
Host tests use the EasyFlash application image. EasyFlash starts in Ultimax mode: the reset stub
at the end of bank 0 switches to 16K mode from stack RAM, then enters the application.
Host tests check the CRT structure, simulate reset and exercise banked baseline
payload staging; the EasyFlash 1541 baseline also passed in headless VICE, but
not on physical hardware. The two
drive RAM-test payloads live in bank 1 ROMH. Before each drive RAM test, code copied
to `$C000` selects bank 1, copies both payloads to `$0900-$0CFF`, and restores bank 0.
Bank 1 mirrors bank 0 ROML so the NMI handler remains present during the switch.
Both RAM staging areas are rebuilt on every use because the C64 RAM test overwrites
them. If that C64 RAM test fails, the EasyFlash baseline explicitly skips the drive
RAM test rather than executing or uploading potentially corrupted RAM. This is a
dedicated payload loader, not a general banked-code calling API.
The VIA test payload also uses the main overlay; it is reloaded before the test
and skipped if the C64 RAM test failed.
The BAM, initialization, format and alignment screens are linked into a 7 KiB
overlay at `$1000-$2BFF`, stored in bank 2 ROMH at `$A000-$BBFF`. Each menu
entry reloads it using a `$C000` RAM stub and restores bank 0 before calling
the overlay, because the C64 RAM test overwrites overlay RAM. Bank selection
and copying are host-tested; the alignment entry has also run in VICE, but the
hardware mapping remains unverified on physical hardware.
Bank 2 mirrors bank 0 ROML to preserve the NMI handler during switching.
An additional 4 KiB overlay resides at bank 1 ROMH `$B000-$BFFF` and is
copied to `$1000-$1FFF` by a separate loader with the same interrupt and bank
restoration guarantees. It contains file performance, reverse knock and manual stepping.
Each menu entry reloads its own overlay.

Headless VICE 3.9 true-drive 1541 results (2026-11-26): `python3 -I
test/vice_1541.py` uses only disposable images and does not capture the screen.
Baseline passed; sector 18/0 matched the image; directory completed with the image
unchanged; no-disk and injected-sector-error paths were observed; all 683 sectors
scanned without error on a healthy disk; manual out/in stepping and DOS recalibration
completed; slow format and the first sector's read/write/verify completed on a
disposable image; the alignment table read track 1 (16/16 centered headers).
The between-track sample timed out in VICE and is not validated. The full alignment
table and complete slow-format verification have not been tested in VICE.

VICE exposed and helped fix IEC busy handling in directory and file performance,
and alignment byte capture (SO signaling and timing). File performance now writes,
verifies and scratches its 1,024-byte file in VICE, but its follow-up outer-track
read stops at the buffer-in-use guard: DOS allocation byte `$024F` is `$F8`.
The guard has not been bypassed; ownership of buffer 3 needs investigation.
The VICE script reports this as a failure and exits nonzero. No new physical-drive
testing was performed. The older generic-build VICE helper scripts were removed;
`make vice-test` runs the current harness.
Needs cc65 at `~/retro/emulators/cc65`
(`CC65_HOME`), `cartconv` and `c1541` from VICE. Run interactively: `./run.sh [1541|1542|
1570|1571]` (opens VICE with true-drive emulation and the real ROMs in `DRIVES/`).
The launcher creates `diagnostic-test.d64` once if absent, with a `HELLO` test
entry, and attaches it read/write to unit 8; existing contents are preserved.
Pass `-8 path/to/disk.d64` to use another image. VICE options after the drive type,
including `-attach8ro`, are passed through. The default D64 is single-sided even
when using a 1571; attach an appropriate D71 image for two-sided tests.

```
src/main.s     header, boot, menu, probe/scan, drive selector header, baseline, ROM identify
src/iec.s      bit-banged IEC bus (listen/talk/out/in, EOI send, timeouts via CIA1 timer B)
src/drv.s      OPEN ch15, M-W / M-E / M-R, status, drv_run (payload runner), drv_job (DOS jobs)
src/video.s    40x25 text, reverse video flag (vid_rev), vid_dec8/hex
src/keys.s     keyboard matrix scan (key_get sets Z to match A)
src/c64test.s  C64 RAM test
src/refs.inc   GENERATED expected CRC-16 per 2K block for 7 known ROMs
drive/*.s      payloads linked at $0300 (romcrc, viatest, ramtest x2 copies at $0300/$0500)
inc/, cart.cfg, drive/*.cfg   shared constants and link maps
test/          sim6502.py (host 6502 simulator), test_*.py, VICE harness scripts
```

**Previously VICE-verified:** boot to menu; probe of units 8-11 (stable-set polling, because
drives start at different times); drive selector row (light = answered, dark = absent,
reverse = selected), last DOS status of selected drive (cached per drive); baseline test
(`B`): C64 RAM, bus idle, DOS status, ROM CRC with damaged-block map (both halves for
32K drives), drive RAM (non-destructive pattern + address-line test), both VIAs (timers +
shift register), a head bump via a DOS job, raw WP/sync sensor bits, progress dots and
elapsed time. The baseline also runs an LED pulse and asks the user to observe it; it
cannot electrically verify the LED. The pulse is about two seconds on and two
seconds off; the operator must observe it. The baseline reports skipped half-step
checks rather than calling them a complete pass, and reports sensor communication
failures. Disk read/seek errors retain their codes and suggest checking the disk
without claiming a missing disk is the only possible cause. The `H` menu labels
the shifted function keys F2/F4/F6/F8. The standalone `H` menu supports a bump, LED pulse,
and DOS header-seek jobs to tracks 18 and 35 (the seeks require a readable disk).
The main menu alone has the cartridge title; subpages use their topic as the
title. Rows 23 and 24 (zero-based) are a fixed drive selector (`0(8)` through
`1(1)`) and last cached DOS status, outside the scrolling content area. A missing
selected drive is reported in the status row. On the head exerciser, selecting a
drive updates the footer without clearing the page. The baseline preserves an
initial failing DOS status code in its final summary, since later operations can
replace the last status. A real drive reported a DOS failure; its status code
and cause have not yet been established. The user deferred changes to the
half-step controls and manual menu.
After these changes the full host suite passed, and a headless 1541 no-disk
baseline and error scan passed. A subsequent full VICE run reproduced the known
file-performance buffer failure and timed out during the full disk scan; it did
not complete. The changed LED timing has not yet been checked on physical hardware.
F7 and Shift-F5 seek to track 18, command one outward/inward half-step and return
to the original phase; Shift-F1 briefly forces the motor on and restores the port.
These remain momentary exercises. The head and motor operations are host-simulated
only, not tested with an emulator or drive. The
baseline also attempts both half-step exercises, skips them on unreadable-media seek
errors, and counts other job, communication and buffer errors. Actual physical movement
is not sensed and still requires observation.

`H` then `M` opens persistent half-track stepping. `S` checks buffers and seeks
readable track 18. F1 steps outward, F3 inward, within the track 1-35 range; F5
and F7 request motor on and off. DOS can still stop the motor while idle, so the
on setting is not guaranteed persistent. The screen reports a half-track index
from track 1. Q/STOP or selecting another drive first turns the motor on and runs
the DOS head recalibration job. A drive switch occurs only after successful
recalibration. Communication or recalibration failure reports unknown head state
and requires a power cycle. Host-simulated only, not tested on hardware.

On EasyFlash, `H` then `K` offers reverse knock. It requires Y confirmation, checks
buffers, and seeks a readable track 35 before issuing 20 inward half-steps. This
intentionally stresses the inner stop; travel and impact vary between mechanisms.
The drive then runs the DOS head-recalibration job. The tool preserves the drive
parameter area it uses on normal completion, and warns to power-cycle if the
movement or recalibration cannot be confirmed. It is not a permanent alignment
repair. Only host-simulated; mechanics and DOS interaction have not been verified
on a drive or in VICE.

`D` opens `$` on DOS channel 0 and displays its BASIC-format listing, up to eight
lines per page, including disk header, block counts, names and file types. N
advances and Q or RUN/STOP exits. It closes the channel on exit and before a
drive change. It checks the drive buffer allocation map before opening; it does
not send an explicit initialize command or issue raw sector jobs. Malformed or
truncated listings and communication errors are reported. Characters outside
the supported printable set appear as `?`. `C` is a DOS command console; DEL edits, RETURN requests
confirmation, Y sends, N resumes editing and RUN/STOP cancels. F1 enters `>`; to
type a literal 8, 9, 0 or 1, press F3 followed by that digit (otherwise it selects a
drive). It shows the returned DOS
status and waits for long-running commands. **DOS commands can change or erase disks**;
confirmation does not make them safe. The console accepts up to 32 characters from the
current keyboard mapping; shifted 1-9, comma, period and slash enter the usual
ASCII punctuation, and F1 also enters `>`.

On EasyFlash, `M` displays the standard 1541/1571 BAM.
Each track shows its stored free count and sector bits in ascending order (`.` free,
`#` allocated); `!` marks a mismatch between the stored count and the visible
bitmap. A selects tracks 1-35; B loads tracks 36-70 only when the double-sided
flag is set, using counts from 18/0 and bitmaps from 53/0. A 1571 must already be
in 1571 mode for side 2. N/P pages, R reloads, Q exits, and changing the drive
reloads its BAM. It checks the BAM DOS version byte (`$41`), but does not validate
file chains. Initialization and sector-read failures are shown.
`I` opens a dedicated disk initialization screen, with a second I to issue the
DOS initialize command and show its status. Both use the existing buffer guard
and honor drive selection. They have host-simulator coverage only, not VICE or
hardware validation.

EasyFlash `K` offers a separate DOS format with an editable 1-16 character name
and mandatory two-character ID. F3 then 8/9/0/1 enters a literal selection digit;
otherwise those keys select a drive and restart the entire operation. After entering
the name and ID, Y is required to send `N:name,id`. It checks buffer allocation,
reports the DOS status and reports nonzero status as a failure. The DOS mode selects
the formatted geometry. It erases the disk, does not verify its sectors, and is
host-simulated only. With an ID this is a full, standard-speed DOS format, not a
fast formatter. The existing slow formatter is still separate; accelerated
formatting remains a feature gap.

EasyFlash `W` times a 1,024-byte IEC file write and verified read, then scratches
the test file. Y runs without formatting. F offers a separate, explicitly confirmed
standard DOS format of the entire disk as `DIAG-PERF,DP` before the file test; this
erases all data, and the drive's current DOS mode determines its geometry. A drive
change cancels that confirmation, and an uncertain format stops the test. The file
test uses `DIAG-PERF` without the DOS overwrite
modifier; a DOS file-exists error stops without scratching. Cleanup sends
`S0:DIAG-PERF`, which can remove **all files with that exact name**, regardless of
type on a malformed or duplicate-name disk; the screen warns of this before
confirmation. Use disposable media and ensure no files with that name are wanted.
It reports DOS/IEC failures, data or EOI mismatch, and uncertain or failed cleanup;
inspect the disk after errors. Transfers are not cancellable mid-file. Reported
times include IEC and DOS overhead, not RPM. After successful cleanup, it also
times DOS reads of all sectors on tracks 1 and 35; Q/STOP cancels between jobs
and a drive change restarts the confirmation. It does not calculate byte rates.
File write/read/scratch has been checked on a disposable disk in VICE; the
subsequent outer-track read is blocked by the buffer guard as described above.
No physical-drive validation.

`A`, then SPACE runs the alignment table on tracks 1-35 using a known-good 1541
disk formatted on a properly aligned drive. It shows the requested track, the last
valid same-disk track header observed at the center, and sampled-header percentages
at the center and the inward half-track. Each percentage is valid matching headers
divided by candidate headers in up to 16 sync captures. Recognizable data blocks are
excluded; invalid or unrecognizable blocks are counted as failed candidates. At the
half-track, valid same-ID headers from any standard track count. This is a sampled
header metric, not a sector-data-read percentage or an exact reproduction of Jani's
measurement. `*` marks a capture timeout and `-` means no candidate headers were
sampled, including when the DOS positioning read failed. The table updates during
the scan; Q/STOP stops between tracks, and N/P pages the completed or interrupted
results. The observed-track number is green when it matches the requested track
and red otherwise. Center percentages are green at 100, yellow at 80-99, and red
below 80; between-track percentages are green at 0, yellow at 1-80, and red above
80. These colors are presentation thresholds for the sampled metric, not calibrated
alignment limits. R returns to the start.
Changing drives stops the scan and clears the display. No reference data is saved
or supplied separately. A readable BAM and a successful sector-0 DOS read at each
track are required; this can prevent observing a badly misaligned track.

The `H` option still provides a detailed comparison on tracks 2/18/34, including
both half-track directions and timeout codes. The payload restores the original
stepper phase and port before DOS resumes. It disables drive interrupts for a
bounded operation and the host waits roughly 10 seconds per track; do not address
the drive during sampling. If communication fails after execution begins, power-cycle
the drive because head state is unknown. The results are not calibrated and cannot
establish a pass/fail verdict or adjustment direction. These features have only host
simulator coverage, not VICE or hardware validation.

`S` retains the separate reference-disk read assessment: it issues two DOS read
jobs for every sector on tracks 1-35 and shows failed jobs per track. DOS may retry
internally; results are not raw read margin. The buffer guard, initialization,
communication failures, paging, cancellation and drive selection are covered by
host tests.

The user reported that the directory command appeared to format a disk. The earlier
implementation explicitly sent DOS `I` and issued raw read jobs. The revised
implementation uses the normal `$` directory channel instead, without sending `I`,
format commands or raw sector jobs. Host tests exercise the channel protocol and
error paths; the revised directory now completes in VICE without changing the
test image, but the reported symptom is not yet verified resolved on hardware.
Drive DOS may itself perform
media initialization and head motion while opening the directory.

The user's screenshot `vice-screen-2026112607420715.png` shows the drive answering
and then DOS `21, READ ERROR,18,00` from directory initialization. The old
`run.sh` did not attach a disk image by default; that is a plausible cause, not
proof that no disk was attached in that run. The new persistent writable disk
provides a known formatted image for the user's next test.

The header does not display a "no drive answered" message. Keys 8, 9, 0 and 1 select
units 8-11 in menus and at safe interactive boundaries. Changing units clears old results or reloads
the directory; scan, baseline and CIA result screens require an explicit key to start a
new test. A unit change at the formatter restarts its warning and confirmation, and a
change in the DOS console cancels pending confirmation. Formatter verification uses
A/B for 35/70 tracks; the 1571 mode/side submenu uses A-D. A selection does not
interrupt an active disk job or format; drive presence reflects the last probe.

`L` validates a disk with the DOS `V0` command. This is **not read-only**: it changes
disk allocation information and may remove unclosed files. It warns and requires Y,
refuses to proceed while buffers 0-3 are allocated, and displays the returned DOS
status without assuming success. Changing units restarts confirmation. Host simulator
tests cover the command and failure paths; it has not been tested in VICE or on a drive.

`T` times DOS reads of the 19 sectors on track 18. It initializes the disk and checks
drive buffer allocation first, then reports completed sector count and approximate
elapsed time (minutes, seconds and tenths), with errors and Q/STOP cancellation.
Timing starts after initialization, includes command/job polling and IEC overhead, and
ends at the last job result. Data remains in the drive buffer: this is **not** a
measurement of IEC payload throughput, spindle RPM, or a full-disk performance test.
This feature is host-simulated only, not tested in VICE or on hardware.

`V` is a read-only sector viewer for 1541 single-sided or 1571 two-sided disk layouts.
T/U change tracks, S/A change sectors, R initializes the disk and reads the sector,
N/P page through all 256 bytes, M switches layout, and Q exits. `E` scans all 683
single-sided sectors; `G` scans all 1,366 two-sided sectors. The tools report DOS job
errors and accept Q or RUN/STOP between scan sectors. Both use the selected unit and initialize DOS
before reading; an unreadable BAM prevents initialization and is reported as an error.
Before initializing, both refuse to proceed if the DOS allocation map shows that drive
buffers 0-3 are in use; close open drive files first.
1571 two-sided operations require a 1571 already in 1571 mode; `7` offers explicit
mode and head-side commands, checking for allocated buffers first. The disk tools do
not change the mode themselves. The controls and side-2 DOS job addressing
have only been host-simulated and must be tested on a disposable disk later. Nonstandard
track layouts are not supported.

`6` observes the CIA timers on known-ROM 1570 and standalone 1571 drives.
It checks both 16K ROM halves and refuses unknown ROMs and 1571CR before accessing
the CIA. It prints two timer snapshots about 31,000 drive CPU cycles apart and the
control registers; bit 0 means the timer is enabled. A short summary shows each timer as
stopped, changed, unchanged, or control changed between observations. These are
observations, not pass/fail diagnoses. The last control samples also indicate each
timer's selected clock: CPU, CNT, timer-A underflow, or timer-A underflow while
CNT is high (as applicable). This is only the selected source at the last sample,
not proof that pulses arrived or that the setting stayed fixed. The passive observation
does not program the CIA or read the interrupt-control register. A stopped or unchanged timer is inconclusive,
not a failure or a pass. Buffer availability, ROM gating, accesses, timing, result
layout and errors are host-simulated only; this is not a full 6526 test and has not
been verified in VICE or on hardware.

After that observation, `T` and a separate Y confirmation run a bounded active
timer check. The timer failure byte uses bits $01/$02 for timer A count/underflow
timeout and $04/$08 for timer B count/underflow timeout. The control failure byte
uses $01/$02 for missing A/B enabled IRQ status, $04/$08 for one-shot stop,
$10/$20 for flag clearing, $40 for timer B clocked by A underflow, and $80 for
masked IRQ status. Zero in both bytes means these checks passed. This checks the
ICR status bit, not the physical IRQ line or actual interrupt servicing.
It masks CIA interrupts, clears pending
flags and leaves timers stopped; the old latches and interrupt mask cannot be
restored from register reads. The user must power-cycle the drive after any active
test, including an IEC failure. The screen warns before and afterward. This is
host-simulated only; IEC after testing and physical recovery remain unverified.
It does not test IRQ assertion, ports, TOD, serial or all timer modes.

The earlier baseline (before the new LED pulse), both head seeks, and 256-byte reads were checked in VICE on all
four drive types (1541, 1541-II, 1570, 1571); the viewer was also checked on units
8-11. The scan's complete
geometry and error counting are covered by the host simulator. VICE also exercised a
complete healthy 1541 scan, cancellation, an injected sector error and the no-disk path.
The directory and command console were added after those VICE runs. They have host
simulator coverage, but **have not yet been tested in VICE or on real hardware**; the user
asked to defer VICE testing.

**Not verified / known gaps:** nothing has been run on real hardware by me. The user runs
`./run.sh` and reports. The VIA test and the head test have only seen healthy emulated drives
(VICE cannot inject faults). The RAM test's fault paths are unit-tested on the host simulator.
Drive RAM $0770-$07BF (payload variables) is not tested. The 1541 has **no track-0 sensor**
(DOS relies on the head stop) so none is tested. `$DC0E` TOD rate is kept from the KERNAL
(PAL/NTSC); elapsed time is approximate.

## 5. Remaining work
The user wants the remaining features completed without stopping after each item;
the RPM trace is explicitly last. Reverse knock and a format-first performance
option are implemented as described above; neither has hardware validation.

1. Finish the head exerciser: reliable persistent motor-on control despite the DOS
   idle timer. Manual half-track stepping and explicit motor controls have been
   added but still require real-drive testing.
2. The active 6526 timer/interrupt-status test is ready for host-simulated
   evaluation only; its explicit power-cycle recovery and post-test IEC communication
   need real-drive validation. It cannot restore unreadable timer latches and masks,
   and does not check the physical IRQ line, ports, TOD or serial I/O.
3. Implement a genuinely accelerated formatter, not a standard DOS format under a
   different name. Continue UI and 1571-specific work. A C128-native version is later.
4. **Last: speed test**: continuous RPM trace from motor-on, patient
   timeout, thresholds adjustable, distinct "no readable disk". VICE has
   `-drive8rpm` and `-drive8wobblefrequency/amplitude` for testing it.
   `src/rpm_math.s` converts a 24-bit revolution period in 1 MHz drive CPU cycles
   to RPM tenths, rounded to nearest, and compares inclusive configurable limits.
   Host tests cover invalid inputs, rounding, edge limits and randomized periods.
   This is an isolated arithmetic building block, not yet called by any menu or
   acquisition code. A 1541 has no index sensor: detecting arbitrary sync pulses alone
   does not establish a revolution. Identify and time matching readable sector headers
   or another demonstrably unique read-only landmark; do not infer RPM from sync count.
   `drive/rpm_header_impl.inc` contains a host-tested GCR header matcher for a chosen
   track, sector and disk ID, including legal-symbol and XOR-checksum validation.
   `drive/rpm_capture_impl.inc` waits for a complete SYNC, then captures eight GCR bytes
   through VIA2 byte-ready with bounded timeouts and no hardware-register writes.
   Synthetic signal tests cover 28-32 CPU-cycle byte intervals at varying phase,
   missing/stuck sync, missing byte-ready and invalid GCR; these are not hardware or
   VICE tests. `drive/rpm_header.s` and `drive/rpm_capture.s` are test harnesses, not
   cartridge payloads. Capturing and matching a single header is not yet a speed test:
   nothing timestamps the sync event or starts the motor. A matching sector number is not necessarily unique on a
   damaged or nonstandard track; repeated or missed headers require explicit handling.
   The matcher ignores the final four unused GCR bits and header padding. Simulator
   tests cover invalid GCR symbols, wrong IDs, checksum failures and randomized headers.
   `drive/rpm_sequence.s` is a host-only bounded acquisition prototype: it collects
   up to 32 validated sector numbers, in order, filtering wrong track/ID, bad GCR
   and checksum, and out-of-range sectors. It reports partial results on signal
   timeout and stops after 96 attempts. Synthetic tests cover all standard track
   geometries, damaged blocks, absent sync/byte-ready and partial acquisition.
   It neither timestamps nor starts/stops the motor, establishes header uniqueness,
   communicates live, or measures RPM; it is not included in the cartridge.
   `src/rpm_revolution.s` tracks timestamped sector numbers for standard tracks and
   emits candidate 24-bit intervals only after all distinct sectors are observed;
   it reports incomplete sets, duplicates and invalid input, and feeds the existing
   RPM arithmetic. Host tests exercise standard geometries, counter wrap and
   threshold classification. This is not yet connected to disk capture or the UI.
   A complete observed set does **not** prove a single revolution: missed headers
   on successive turns could form a full set over multiple turns. The caller must
   address this ambiguity and timestamp overflow before using candidates as RPM.
   The arithmetic and tracker are linked into `build/rpm_test.bin` for host tests,
   not the cartridge. EasyFlash has a RAM overlay loader; RPM code and acquisition
   still need integration.
   Live trace requires a safe protocol for exchanging samples while drive code runs:
   the existing `drv_run` waits until an interrupt-disabled payload finishes.
Additional head-exerciser context:
   Momentary half-step-and-return and motor-on pulses are implemented but not
   drive-tested. They save and restore the port; the step routines first perform a
   track-18 header seek and refuse to move if it fails. F5 runs an
   on/off LED pulse and the baseline runs the same exercise, requiring visual inspection.
   The drive-side pulse preserves port B and interrupt state; the host checks buffer
   allocation and waits before readdressing the drive. This is **host-tested only**.
   Slow format is implemented but **experimental and not drive-tested**. `F` warns and
   requires Y before issuing DOS `N:DIAGNOSTIC,DI`; DOS reports write protection. The
   current DOS mode decides the format; select verification of tracks 1-35 (683 sectors)
   or 1-70 (1,366 sectors, requires 1571 mode). It stops on the first failure, or Q/STOP between sector
   verifications; cancellation cannot undo the initial format. It refuses to run if
   buffers are allocated. All data on the disk is destroyed by the DOS command.
   The two-sided format and verification have not been tested on an actual drive;
   do not use valuable media.
Add a LICENSE file once the copyright holder name is known.

## 6. Testing
- `make test` (host, no emulator): `test_ramtest.py` (RAM test healthy + injected faults, 6502
  simulator), `test_keys.py` (real key scan against a simulated matrix, incl. Z flag),
  `test_menu.py` (menu, head, disk tools, directory, validation, command console),
  `test_performance.py` (timed track-18 reads, cancellation and errors), and
  `test_command.py` (command IEC transport and status retries), and `test_led.py`
  (drive-side LED pulse, port preservation and timing), `test_rpm_header.py` (GCR
  header matcher), `test_rpm_capture.py` (simulated sync and byte-ready capture),
  `test_rpm_math.py` (RPM arithmetic), and `test_ciamon.py` (passive
  CIA register accesses and payload timing), and `test_mech.py` (step phase sequence,
  motor pulse, restoration and timing).
- `test/vice_1541.py` (`make vice-test`): headless 1541 integration run on temporary disk
  images. The earlier matrix/vice_run/vice_step/vice_disk helper scripts were removed.
- **VICE 3.9 console mode segfaults randomly (~25-50%) at start-up**, unrelated to our code;
  the harness retries. Release 3.10 (24 Dec 2025) has no listed fix; not tried.
  VICE monitor output is not captured; use `save` to files instead. The monitor can't
  read drive RAM reliably; verify uploads by reading back over the bus.

## 7. Hard-won facts (all verified against VICE true-drive + the real ROMs)
- Probe a device with LISTEN **plus a secondary address**: every device acks the first ATN
  byte; only the addressed one keeps DATA low afterwards.
- Writes to channel 15 are ignored until the channel is OPENed (SA $FF).
- A drive command executes only if its **last byte is sent with EOI** (hold CLK released
  until the drive answers with a short DATA-low pulse; poll that pulse tightly).
- Receiving a byte: take DATA from the **same read** that shows CLK high (the bit is valid
  only briefly); tight loops, no helper calls.
- The drive's ATN interrupt resets its stack: never talk to it while a payload runs.
  Payloads run with SEI; the C64 just retries its read until the payload finishes.
- Job queue at $00-$05, bit7 = pending, the result code replaces it (1 = OK); ~0.5-1 s of
  motor spin-up before a job runs. Don't reuse `pos` across `drv_read` (it overwrites it).
- `lda $0000,x` assembles as zero-page: use `a:$0000,x` for self-modifying absolute operands.
- Don't read the CIA2 port latch at start-up to preserve VIC bank bits (it can be 0 = VIC
  bank 3, text vanishes); set `$07` explicitly. Set `$D016=$C8` (40 columns) yourself.
- Callers' Y/X and flags: `vid_dec8` preserves X/Y; `key_get` must set Z; `iec_in` must not
  use Y. Several bugs came from this. `COLOR` macro clobbers A.
- Drive RAM $0300-$07FF is free while no files are open; payload variables must stay clear
  of `DRV_DONE` $077F and results $0780+ (ramtest keeps its own at $07A0).
- The test hook `testkey` exists because VICE key injection can't reach a program that
  bypasses the KERNAL; the **real** key path is covered by `test_keys.py` / `test_menu.py`.
  (Lesson: a bug here was missed for a long time because tests injected the key.)

## 8. Open questions for the user
- Copyright-holder name for the MIT LICENSE.
- Whether to try VICE 3.10 (crash rate) or keep the retry harness.
