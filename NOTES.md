# Drive diagnostic cartridge (working title)

New clean-room cartridge for testing Commodore 1541 / 1570 / 1571 drives from a
C64 (Kung Fu Flash, EasyFlash-style CRT, or EPROM). MIT licence intended
(LICENSE file not yet added -- copyright line to be decided).

**Provenance.** Written from public documentation and by reading the real
C64 KERNAL / 1541 ROM routines to learn the protocol, then re-implementing.
Nothing is copied from World of Jani's 1541 Diagnostic Cartridge (no source or
licence is published for it; its PCBWay page says CC BY-SA, origin unclear),
nor from Zibri's speed test (no licence file), nor from any magazine listing.
`orig/` holds the downloaded Jani image purely as a behaviour reference.
`DRIVES/` holds reference drive ROM images (user supplied); they are used only
to compute expected checksums (`tools/mkrefs.py`) and as emulator ROMs. No ROM
bytes are embedded in the cartridge.

## Layout
- `src/`   C64-side ca65 code: `main.s` (boot, baseline test), `iec.s` (bit-banged
  IEC bus, never calls KERNAL), `drv.s` (OPEN/M-W/M-E/M-R/status), `video.s`,
  `keys.s`, `refs.inc` (generated CRC table).
- `drive/` payloads that run inside the drive (flat binaries linked at $0300,
  `.incbin`'d into the cartridge and sent with M-W/M-E): `romcrc.s`.
- `inc/`   shared constants. `cart.cfg` is the EasyFlash link map.
- `test/`  headless VICE harness (see below).
- `make` -> EasyFlash `diag.crt`. The EasyFlash
  reset stub and banked drive RAM-test payload staging passed the 1541 baseline
  in headless VICE; they have not been tested on hardware. The staging routine runs at `$C000`, selects bank 1,
  copies its two payloads from ROMH to `$0900-$0CFF`, then restores bank 0.
  Bank 1 ROML mirrors bank 0 to keep the NMI handler mapped. Staging is repeated
  after the C64 RAM test destroys those RAM areas. If that test fails, the
  EasyFlash baseline skips the drive RAM test rather than using untrusted staging
  RAM. This is not a general banked code calling API.
  The BAM, initialization, format and alignment screens are linked into a 7.5 KiB RAM
  overlay (also holding the 1571 mode and disk-baseline screens) at `$1000-$2DFF`, copied afresh from bank 2 ROMH at `$A000-$BDFF`
  by a `$C000` stub. The stub restores bank 0 and the prior IRQ-disable state
  before entering the overlay. Host tests exercise both interrupt states and
  reload after overwritten RAM. The alignment entry has been exercised in 1541
  VICE; physical hardware validation remains outstanding.
  A second 4 KiB overlay at bank 1 `$B000-$BFFF` is copied into `$1000-$1FFF`
  for file performance, reverse knock and manual stepping; each overlay is reloaded when entered.
- `./run.sh` attaches a persistent writable unit-8 image, `diagnostic-test.d64`,
  creating it with a `HELLO` directory entry only when it does not exist. To use
  another image, pass `-8 path/to/image.d64` after the drive type; `-attach8ro`
  can override the default read/write setting. The default D64 is single-sided.

## Hard-won protocol facts (all verified against VICE true-drive emulation)
- Probe a device with LISTEN **plus a secondary address**: every device acks the
  first ATN byte; only the addressed one keeps DATA low afterwards.
- Writes to channel 15 are ignored until the channel has been OPENed (SA $FF).
- A drive command only executes if its **last byte is sent with EOI**.
- Receiving: take DATA from the *same* port read that shows CLK high -- the bit
  is valid only briefly. Poll tightly; never use Y in iec_in (callers use it).
- The drive's ATN IRQ resets its stack: never talk to a drive while one of our
  payloads is running; wait the known runtime, then read results.
- Drive RAM $0300-$07FF is free while no files are open. Payloads use absolute
  addressing only. Table CRC-16 over 16K takes ~0.5 s drive time.

## Testing
`make vice-test` (`test/vice_1541.py`) runs the 1541 integration scenarios in headless
x64sc (`-console`, true drive, no screenshots) on temporary disk images. x64sc 3.9
segfaults randomly at start-up (~25-50%) independent of our code; the harness
retries. VICE monitor output is not captured, but `save` works.

## Status (2026-11-25)
Screen: row 0 title, row 1 drive selector (units 8 9 10 11: light = answered the probe, dark = absent, reverse video = selected; keys 8 9 0 1), row 2 last DOS status of the selected drive (cached per drive, refreshed by probe and by the baseline), then the menu (B baseline, P probe all four; a probe also runs at start). Works on any of units 8-11; scan keeps polling
until the set of answering drives is stable (drives power up at different times).
Baseline test (prior to the new host-only LED pulse), verified in VICE on 1541 / 1541-II / 1570 / 1571, and on unit
10 / unit 11 with several drives present:
- C64 RAM ($0800-$7FFF, $C000-$CFFF; three passes incl. address-derived data)
- IEC bus idle levels, drive DOS status string (00 / 73 / 74 accepted)
- ROM checksum per 2K block (both halves for 32K drives) + damaged-block map
- Drive RAM: non-destructive pattern + address-line test of $0000-$07FF, run as two
  copies (at $0300 and $0500) so each tests the pages the other occupies. ~0.6 s each.
- Both 6522 VIAs: T1 counting, T2 one-shot + rate, shift register, stuck data bus
- Head bump through a DOS job ($C0 on job slot 4); WP/sync sensor bits shown raw.

Known gaps: the VIA test and the rest of the baseline have only been run against
healthy emulated drives (VICE cannot inject faults); the RAM test's fault paths ARE
unit-tested on a host 6502 simulator (`make test`). Drive RAM $0770-$07BF (payload
variables) is not covered yet; the 1541 has no track-0 sensor (the DOS relies on the
head stop), so there is none to test. The menu/UI is a placeholder: full rework planned.

## Testing details
- `make test`: host unit tests (test/sim6502.py is a small NMOS 6502 simulator; it caught
  a real bug: `lda $0000,x` assembles as zero-page, so patching "operand byte 2" hit the
  next instruction -- use `a:$0000,x` for self-modifying absolute operands).
- The `testkey` hook lets the headless harness press keys (hex codes: B=42 D=44 R=52).
  Extra drives: `-drive11type 1541 -drive11truedrive`.
- The harness checks the VIC setup ($DD00 bank, $D016, $D018) because reading screen RAM
  alone cannot catch invisible-text bugs (found by the user's screenshots: VIC bank 3 from
  reading the CIA latch, and 38-column mode).

## More hard-won facts
- Job queue is $00-$05, bit7 = pending, result code replaces it (1 = OK). The DOS takes
  ~0.5-1 s to spin the motor up before a job runs; poll, don't assume.
- Zero-page variable clobbering bit us three times (Y in iec_in, `pos` in drv_job,
  vid_dec8 vs callers' Y): helpers must preserve X/Y or callers must use ZP vars.
- Payloads run with SEI so the DOS cannot reset our stack on ATN; the C64 simply retries
  its read until the payload finishes (E_RDY after ~1 s each).

## Next (agreed with user)
1. Speed test (continuous RPM trace from motor-on, patient timeout, distinct "disk
   unreadable"); complete the head exerciser (half-steps and motor control); validate
   the experimental slow format and LED pulse on a drive.
2. 1570/1571 specifics (verify side 2, add side select and 6526); full UI rework;
   C128-native version later.

## Read-only disk tools
Keys 8, 9, 0 and 1 select units 8-11 in the main menu and at interactive submenu
boundaries. Most subpages clear results from the previous drive on selection;
the head exerciser keeps its existing display. A formatter drive change restarts its warning and requires a new Y;
a DOS-console drive change cancels pending confirmation. Drive presence is based on
the last completed probe; the header does not display a "no drive answered" message.
The two bottom rows are a fixed drive selector and last cached DOS status. The
head exerciser updates these without clearing the page on drive selection; selecting
an absent drive reports that in the status row. The formatter uses A/B for 35/70-track verification, and the 1571 mode/side submenu
uses A-D. In the DOS command editor, F3 followed by 8, 9, 0 or 1 enters that literal
digit rather than selecting a drive.

The user reported that directory appeared to format a disk. Directory now opens
the normal DOS `$` listing on channel 0, rather than explicitly sending `I` or
performing raw sector jobs. Host tests verify the channel requests, pagination
and close behavior; actual drive DOS may initialize media internally. The new
path completed in 1541 VICE without modifying its disposable image; it has not
been verified on hardware.
The user's later screenshot shows DOS `21, READ ERROR,18,00` during directory
initialization. The prior launcher attached no image by default, which may explain
that result but does not establish what media was attached in that run.

`V` views all 256 bytes of a selected sector; M selects 35-track or 70-track geometry.
`E` scans all 683 1541 sectors, while `G` scans 1,366 1571 sectors.
Q or RUN/STOP cancels between sectors. Both require DOS to initialize a readable disk.
The 1571 must already be in 1571 mode; `7` offers mode and side controls. The disk tools
do not change modes. The controls and side-2 access are host-tested only.
They refuse to run if DOS buffers 0-3 are allocated; close drive files first.
The host tests check scan geometry, injected errors and cancellation. The viewer's
256-byte output was compared with a disk image in VICE on each supported drive type
(an earlier multi-drive-type script has since been removed; `test/vice_1541.py` covers 1541).
`H` offers DOS head bump, track 18/35 seeks, LED pulse, bounded half-step-and-return
exercises in both directions and a brief motor-on pulse. Half-steps first seek track 18
and require a readable disk. The port is restored before the drive resumes DOS. These
are host-tested only. `H` then `M` adds persistent half-track stepping after a
readable track 18 seek, with track-range bounds and motor on/off controls. DOS can
still turn the motor off while idle. Exit or drive selection first turns the motor
on and requests DOS recalibration; the drive changes only if recalibration succeeds.
An uncertain head state requires a power cycle. The baseline attempts both half-step exercises, skips them on
unreadable-media seek errors, and counts other failures; it cannot detect physical
head motion. The baseline runs the LED pulse and requires visual observation.
The LED exercise holds the LED on and then off for about two seconds each,
restores the original port value, and cannot automatically verify the light.
The baseline reports skipped half-step checks separately from a complete pass;
a failed sensor read is reported as a communication failure. Read/seek errors
retain their original DOS or job codes and suggest checking the disk without
claiming that a missing disk is the only possible cause.
Within `H`, EasyFlash `K` runs reverse knock immediately (no confirmation or separate page): seek readable
track 35, command 20 inward half-steps toward the stop, and run DOS recalibration.
This intentionally stresses the mechanism and has only host-simulator coverage.
On an uncertain movement or failed recalibration, power-cycle the drive.

`D` displays the DOS-generated directory listing, 21 lines per page. It reports
open, communication, and malformed/truncated listing errors, closes the channel
on exit or drive switch, and rejects allocated drive buffers. `C` sends an explicitly
confirmed DOS command and displays its status; commands can change or erase disks.
The command editor is limited to 32 characters; shifted digits 1-9 enter `!` through
`)`, and shifted comma, period and slash enter `<`, `>` and `?`. F1 also enters `>`.
Both features have host simulator coverage. The directory now completes on a
disposable 1541 image in headless VICE without changing that image; it has not
been verified on a real drive. The command console has not had a new VICE test.

EasyFlash `M` displays the standard 1541/1571 BAM, showing stored free
counts and a sector bitmap (`.` free, `#` allocated). A `!` flags a stored count
that does not match the bitmap. A/B select tracks 1-35 or 36-70, N/P change pages,
R reloads, and Q exits. Side 2 requires the double-sided flag and a 1571 already
in 1571 mode; its counts are in 18/0 and bitmaps in 53/0. The viewer requires BAM
format byte `$41` and does not validate file chains. EasyFlash `I` provides guarded, explicit DOS
disk initialization and reports status. Both are host-simulated only.

EasyFlash `K` is a standard-speed DOS format with editable disk name and two-character ID,
explicit Y confirmation, drive-change restart, buffer checks and DOS error reporting.
F3 followed by a drive-selection digit enters that digit literally. It does not
perform the slow formatter's sector verification. Host tests only; no VICE or drive
validation yet. A genuinely accelerated formatter remains unimplemented.

`A` starts the alignment table at once: all 35 tracks are drawn in two columns (Tr, Rd,
On%, Btw%) and filled in as each is read, about 3 s per track. Any key stops it (the
keyboard is sampled every 10 ms while the drive works); afterwards H gives the detail
view, S the sector-read check, and any other key exits. The text below describes the
metrics. It reads a known-good 1541 disk formatted
on an aligned drive. It reports the requested and last observed center track,
plus percentages of valid headers among candidate headers at center and the inward
half-track. At the half-track, valid same-ID headers from any standard track count.
Up to 16 sync blocks are sampled; recognizable data blocks are excluded, while
invalid or unrecognizable blocks count as failed header candidates. The metric is
not identical to Jani's, and is not a sector-data-read percentage. `*` indicates
timeout; `-` means no candidate headers were sampled, including when the DOS
positioning read failed. Q stops between tracks, N/P pages results, and drive changes
reset the screen. The requested/observed track comparison and sampled percentages
are colored: center 100 green, 80-99 yellow, below 80 red; between 0 green, 1-80
yellow, over 80 red. These are display thresholds, not calibrated limits. A readable
BAM and track sector 0 are required.

`H` retains detailed center/out/in sampling on tracks 2/18/34. `S` retains the
two-pass DOS sector-read assessment. Each raw sample restores the original stepper
phase; the drive cannot respond during the approximately 10-second host wait per
track. If communication fails after execution, power-cycle the drive. In headless
1541 VICE the table returned 16/16 centered headers for track 1 and accepted
cancellation; the half-track timed out. The complete scan, detailed half-track
check and physical behavior remain unverified. The payload saves/restores VIA2 PCR,
enables the byte-ready SO path, and uses cycle-bounded capture.

`L` sends DOS `V0` to validate the selected disk. Validation changes allocation
information and can remove unclosed files; it requires explicit confirmation, rejects
allocated drive buffers, and reports the DOS status. Switching drives restarts
confirmation. Host-simulated only; no VICE or drive validation has been performed.

`T` times read-only DOS jobs for track 18 sectors 0-18 after disk initialization.
It reports sectors successfully read and approximate elapsed time in tenths; it
includes job polling and IEC command overhead and does not transfer sector data to
the C64. This is neither spindle RPM nor IEC throughput. Q/STOP cancels between
jobs. Drive-buffer allocation, unreadable disks, job and communication errors are
reported; tests are host-simulated only.

EasyFlash `W` times writing and reading back a 1,024-byte PRG file over IEC,
verifies each byte and EOI, then sends `S0:DIAG-PERF` to delete it. Y explicitly
confirms. F offers an additional confirmation to format the entire disk first
using standard DOS format (all data is lost), then performs the file test. A
drive switch restarts confirmation; a failed or uncertain format prevents the file
test. A DOS file-exists response prevents overwriting or scratching. Because
scratch matches names, cleanup can delete all files with that exact name even if
different types share it on a damaged/nonstandard disk; the screen warns first.
Use disposable media and check that no wanted `DIAG-PERF` files are present.
Cleanup failure or uncertainty requires inspecting the disk. After successful
cleanup it times DOS reads of every sector on tracks 1 and 35; Q/STOP cancels
between jobs. Times include DOS/IEC overhead, file transfers cannot be cancelled
mid-transfer, and this is not an RPM measurement or byte-rate calculator.
In 1541 VICE the file write, verification and deletion completed on a disposable
image, but the outer-track reads were blocked because the allocation guard saw
buffer 3 in use (`$024F=$F8`). The guard is intentionally not bypassed; this
needs investigation. No physical-hardware validation.

`F` is an experimental slow format. After an explicit Y confirmation it issues DOS
`N:DIAGNOSTIC,DI` and reads, rewrites and verifies either tracks 1-35 (683 sectors)
or tracks 1-70 (1,366 sectors, requires 1571 mode), selected before confirmation.
The DOS format destroys disk contents and runs in the drive's current mode. DOS status
reports write-protection; sector job failures stop the test. Q/STOP cancels only between
sector verifications, after the destructive DOS format. In 1541 VICE the DOS format
and first read/write/verify completed on a disposable image and cancellation worked.
The remaining sectors and physical hardware have not been tested.

`6` identifies known 1570/standalone 1571 ROMs and observes CIA timer values and
control registers twice, about 31,000 drive CPU cycles apart. This passive observation
does not write CIA registers or read the interrupt-control register. Each timer summary reports stopped,
changed, unchanged, or a control change; it is not a pass/fail test. A stopped or
unchanged timer is inconclusive. The last control samples decode the selected
timer clock sources, but do not prove that clock pulses occurred. Unknown and
1571CR ROMs are rejected. After observation, `T` offers an active timer check with
separate Y confirmation. It checks timer A and B counting and underflow, one-shot
stop, timer B clocked by timer A underflow, and interrupt-control status/masking
and flag clearing. The first displayed failure byte is $01 (A count), $02
(A underflow timeout), $04 (B count), $08 (B underflow timeout). The second
is $01/$02 (A/B enabled IRQ status), $04/$08 (A/B one-shot stop), $10/$20
(A/B flag clearing), $40 (B cascade), $80 (masked IRQ status). Zero in both
means these checks passed. ICR status does not prove that the physical IRQ line
or processor interrupt handling works. Ports, serial I/O, TOD, external clocking,
and other timer modes are not tested. The active
payload stops the timers, clears pending flags and disables CIA interrupts; their
original latches and interrupt mask cannot be read back and restored. Power-cycle
the drive after every active test, even if communication fails; the screen warns
before and after running it. Neither this recovery nor post-test IEC communication
has been verified on hardware. This remains a partial diagnostic, host-simulated only.

## Speed test (`S`)
Starts a spindle speed trace from a stopped motor and prints one line per measured
revolution: time, RPM, a flag and a 20-column bar (270-330 RPM, `*` = reading, `!` =
the two limits). Green = within limits, red = outside, grey = slow reading. A 1541 has
no index sensor, so a revolution is the interval between two sightings of the same
sector header with every other sector of that track seen exactly once in between; a
duplicate or an incomplete set restarts the attempt, so a missed header is not
reported as a revolution. Readings below 200 RPM are shown with `?` and excluded from
the figures, because a systematic miss of alternate headers could produce them.

How it runs: `S` checks that no DOS files are open, asks DOS to initialize and read
18/0 only to park the head and set the density zone (if DOS cannot read the disk,
the test goes ahead anyway, since a drive too slow or fast for DOS is what it is
for), then runs `drive/speed.s` in bursts. The first burst stops the spindle, waits
about 6 s, restarts it and times from motor-on, so slow spin-up appears as late
first header / late first in-limits reading. The payload needs no DOS state: the
first good header fixes the track and its sector count, and different tracks or
bad GCR/checksums are counted, not mixed in. Bursts run with interrupts off (the
drive cannot answer the bus meanwhile) and last up to 56 x 65.5 ms or 18 revolutions;
later bursts continue with the motor running and their times are relative to the
burst (marked `+`), because the gap between bursts is not timed. A key press stops the
trace after the current burst (the keyboard is sampled while the payload runs). With
no readable revolution it keeps trying for six bursts (about 25 s) and then reports
`No revolutions measured` with header / no-sync / bad counts and a hint: no sync
suggests no disk, a motor that is not turning or a read-electronics fault; sync but no
valid header suggests a speed far off, a wrong or damaged disk.

Report: revolutions, average, min, max, wobble (max - min over average), first header
time, time to the first reading within limits (warning above 3.0 s; display
thresholds, not specifications), and a verdict: Speed OK, Too slow, Too fast,
Unstable, Drifts out of limits (n of m, judged only after the first in-limits reading),
too few revolutions, or only slow readings. Limits default to 295.0-305.0 RPM and
are adjusted with F1/F3 (lower) and F5/F7 (upper), 1.0 RPM per press, redrawing the
report; they reset when the screen is re-entered. R repeats, drive keys restart on
the new unit.

Details worth knowing: the timebase is VIA1 timer 1 in free-run (ACR and latches are
restored; the timer must be sampled at least every 65 ms, which the 15 ms sync
timeouts guarantee); the payload ends at $06F7 and keeps up to 18 events in the DOS BAM
buffer ($0700), which is why DOS is re-initialized afterwards; the motor is left on and
the re-initialization lets DOS time it out. The speed overlay is a third EasyFlash
overlay (bank 3, `$1000-$2FFF`, data at `$3000`). In VICE the revolution time depends
on the density bits: a head left on a track whose zone does not match the port bits
reads about 7.7% fast, which is why the head is parked via DOS first (real hardware
would instead fail to decode).
Verified: host simulation of the payload and screens (`test_speed_payload.py`,
`test_speed.py`) and headless VICE 1541 with the real ROM at 270, 300 and 314 RPM
(readings within 0.1%, DOS intact afterwards, no-disk patience). Not verified: real
hardware, real spin-up, wobble from a worn drive.

## RPM building blocks
`src/rpm_math.s` (also linked into the speed overlay) converts a 24-bit revolution
period in 1 MHz drive cycles into RPM tenths with rounding. `drive/rpm_capture_impl.inc`
(SO byte-ready capture) and `drive/rpm_header_impl.inc` (GCR header decoder, with
`rpm_any_id` / `rpm_no_match` build options) are shared by the alignment and speed
payloads. `drive/rpm_header.s`, `drive/rpm_capture.s`, `drive/rpm_sequence.s` and
`src/rpm_revolution.s` are host-test prototypes; the speed payload implements the same
tracking rule in 6502 and is tested directly.
