# Developer notes

How the cartridge works, the facts that cost time to learn, and how it is tested.
User-facing description, safety notes, verification status and the to-do list are in
[README.md](README.md).

## Handover (2026-12-03)

**State.** Version 0.5, menu title `v0.5`, release tag `v0.5.0` (v0.2.0 is the
previous release). `make release` / `make publish TAG=v0.5.0` (`DRY=1` to preview) need a
committed tree and the `## v0.5.0` section of `CHANGELOG.md`. The release zip holds the
CRT, the three 16 KB ROM images, README and licence.

**User preferences.** Do not stage or commit anything unless asked. Keep replies short.
The user does the final README check and real-hardware tests; light testing is enough.
`screenshots/GALLERY.md` shows every screen (`tools/screenshots.py`, rendered from VICE
memory); re-render after UI changes.

**UI conventions now in force** (keep new pages consistent):
- Leaving a page: one prompt on screen row 22. `select_return_wait` ("Q to exit, Space
  to repeat": C=1 repeat, C=0 exit; drive keys only change the drive); pages with their
  own keys call `print_quit_prompt` ("Q to exit", cursor unchanged) and must ignore other
  keys. `log_room` keeps scrolling output (head, 1571 mode) above it. Destructive tools
  need `Y`. The DOS command console entry keeps STOP as the exit.
- Last line of a test or action: `end_passed` / `end_done` / `end_failed` / `end_stopped`
  (speed verdicts are their own last line; viewers have none). No full
  stop on result or error messages. `dos_result` colours the status and ends the action.
- No "..." in messages, no trailing full stop on key hints, no "No drive at selected
  unit" in page bodies (row 24 shows it). Errors that come from `sector_init` or
  `sector_fetch` go through `sector_error` (resident, in `sector.s`).
- Footer: each unit is `08`..`11` on a background (green = answered the probe, dark grey =
  not), key digit brighter and yellow on the selected drive; `Probe` always has a light
  background. Row 24 reads *Scanning units 8-11* during a probe. The menu is drawn
  before the first probe; the footer redraws in place (no pre-clear) to avoid flicker.
- Text output is only through the `inc/print.inc` macros (see Working conventions).

**Recent changes worth knowing.**
- Disk error scan (`E`, `G`) is now a per-track table (OK or bad count, first bad
  sector in the summary). It lives in the main overlay, so the menu loads the overlay first.
- Alignment table (2026-12-03): DOS no longer positions the head per track. After a failed
  DOS read the head was not over the requested track (seen in VICE with a damaged G64:
  good tracks then read as `no sync` or as another track). The payload now steps it
  (see Alignment below); the unused outward sample and the detail mode are gone.
- Head exerciser: the manual half-track page was removed 2026-11-30; F6/F7 step and stay
  (`head_step` in `headmanual.s`), keys other than F2/F5/F6/F7 call `head_step_done` first.
- No track progress during a DOS format (verified in VICE 2026-11-30, true-drive 1541,
  stock KERNAL, BASIC probe): `OPEN15,8,15,"N:TEST,ID"` did not return for the whole format
  (149 s emulated); M-R sent afterwards was answered at once and already showed the
  finished state. The drive holds the bus while N: runs, so the format phase can only show
  dots; slow format's own verify pass shows tracks on the grid.
- Progress dots (`ui_tick` = `vid_dot`) are temporary: the next character or newline erases
  them (`undot` in video.s). Anything that saves and restores the cursor during a wait must
  call `vid_undot` first, as `draw_footer` does, or later text is left indented.
- Speed test: no spindle stop and no spin-up page; 0.5 s bursts, display refreshes about
  once a second; figures are over the last 10 readings; keeps trying until a key is
  pressed and shows header/no-sync/bad counts and DOS's own status while it has nothing.
  The payload's mode 1 (stop motor and rest) and first-header timing are now unused.
- "Initialize disk" menu entry removed. 2026-12-06: `F` is our own format (see Format
  below); the old slow format is `Z`, DOS `K` stays hidden; the quick format `Q` was removed (the stress test keeps its own `N:` use).
- Fixed in the file performance test: the outer reads skip the buffer guard because DOS
  leaves buffer 3 flagged after a file write.

**Open items and decisions waiting.**
- To do: decide which of Q, K and Z (hidden formats) to keep now that F is our own.
  Format needs real-drive timing (about 51 s emulated, mostly the fixed 1 s wait per
  track) and a look at the 2% allowance for a fast motor. Finished pages still show
  `Y to start` above the result.
  `make vice-test` and `make rom16-test` passed 2026-12-03 before the v0.2 release.
- 16 KB ROM build (2026-12-03, EasyFlash stays the main product with all features):
  `make rom16` / `make rom16-test`. All features except the 1570/1571 pages (menu 6, 7, G, the
  CIA payloads, the viewer's 1571 layout and the slow format's 70-track option; BAM side 2 and the
  scan grid's 70-track layout are still in as dead weight); `-D ROM16` otherwise only changes
  the loader and start-up. `src/rom/boot16.s` ($E000) unpacks the resident part to $8000
  with $01=$36 (so it must be in the $E000 window); overlays are unpacked on demand with
  $01=$37 by a loader that sits below $A000; the program runs with $01=$35.
  `tools/mkrom16.py` places the chunks. Own packer (rad-tools `pack/lzrep.py`, once `tools/lzpack.py`) + unpacker
  `src/rom/unpack.inc` (replaced LZSA2: better ratio, smaller code, runs from ROM).
  About 1.1 KB free since the 1571 pages left (2026-12-22: 263 at $A000, 828 at $E000; it was 37 and 13
  before). Our own format (F) would need about 1.5 KB more. Tried and rejected:
  sharing repeated code (talk/untalk, seek-failed message, CIA ROM check) cost 18 packed
  bytes, as the packer already handles repeats: new features may break this build. Untested on hardware / One ROM.
- ROM size, measured 2026-12-03 with LZSA2 (~/retro/tools/lzsa, `-f2 -r`): 25.0 KB of
  program, 16.5 KB compressed; without the 1571 mode page and CIA tests 22.8 KB / 15.4 KB
  (resident alone 7.4 KB, speed 2.6, main overlay 2.9, file 2.0). An 8 KB KERNAL ROM does
  not fit; a 16 KB ROM might, with a few hundred bytes spare after start-up code and the
  decompressor (estimated, not built).
- Write-protect fault (user has a drive with a bad WP circuit, 2026-12-03): it probably
  just looks like a protected disk (`26, WRITE PROTECT ON`). The only direct evidence is
  the baseline "Sensors" line (`WP high/low`, VIA2 PB4); a possible aid is comparing it
  with a protected and an unprotected disk. Nothing implemented.
- "Drive buffers in use" from Validate, seen once on real hardware. Reproduced in VICE
  (2026-12-18): DOS 2.6 does not give back a buffer after writing a file, nor after a
  command that ends in an error (a failed `C:` copy did it), with no channel left using
  it. After a passing stress test every guarded tool refused until the drive was reset
  (`I` does not clear it; `UJ` does). Fixed in `sector_check_buffers` (see below).
- Code size: the ROM data is about 30 KB (resident about 12.5 KB, overlays about 14 KB,
  text about 7.8 KB of that). Clean-up 2026-11-30 (uncommitted) saved about 1.5 KB (resident
  482 bytes, main overlay 592, file overlay 393, speed overlay 58): helpers and macros listed
  under Working conventions, dead exports/variables removed, `bXX :+ / jmp` pairs turned into
  `jXX`. Second pass the same day saved about 340 bytes more: phrase codes `X_EXITS`/`X_STOPS`
  in strings (23 prompts), `buffers_ready_res` for `head_mech`/LED, `buffers_ready` on the
  directory page, `print_job_media_hint` now returns C=1 when it printed (`head_mech` uses
  it instead of its own copy of the job list). Not done, judged not worth it: one copy of
  the header-capture code (align at `$0400` in the resident bank and speed at `$0300` in the
  speed overlay both include `rpm_capture_impl.inc`/`rpm_header_impl.inc` with different
  options; sharing needs a third upload at a fixed drive address); rewording text (strings
  are already sized to the screen, savings would be small). A last tidy (about 110 bytes):
  `f3_key` (keys.s), `print_tod`, `print_blocks`, `cache_slot`, `print_fast_name`,
  `print_pad3` falling into `print_pad2`. The user wants
  repeated code removed as the work goes on and said the 1571 and CIA features can go;
  **not yet decided** whether to drop them from the EasyFlash build or only from a
  KERNAL image (README and CHANGELOG still list them).
- One ROM request: someone asked for a KERNAL-ROM version for the One ROM bootloader
  (replaces the KERNAL, optionally BASIC as well: 8 KB or 16 KB at `$E000` / `$A000`). Needs
  the bootloader's image format and size limits first; the program would have to shrink to
  8-16 KB or be split or compressed. The C64 RAM test matters little there: a bad-RAM C64
  needs fixing before a drive can be checked.
  Size check 2026-11-30: all code and data is about 26.5 KB (resident 13.0, main overlay
  6.3, file 3.0, speed 3.3, RAM-test payloads 1.0); zlib/xz estimate 15.6/14.4 KB compressed.
  The CIA page is about 1.9 KB (1.4 resident + payloads), the 1571 mode page and the
  1571 options a few hundred bytes more. So 8 KB is out of reach even compressed without
  dropping most features; 16 KB looks possible compressed with 1571/CIA left out.
- A UI pass after real-hardware
  use, real-drive validation of everything marked "no" in the README table.

**Gotchas for the next session.**
- After editing, `make test` can fail in `test_easyflash.py` with a stale CRT because
  `build/easyflash.bin` and `1541-diagnostic.crt` get the same timestamp; `touch build/easyflash.bin`
  then `make 1541-diagnostic.crt` fixes it.
- `src/refs.inc` is committed and only regenerated when `DRIVES/dos*.bin` changes, so a
  clean clone builds without the ROM images.
- Resident code must not call overlay routines (an overlay is only loaded by the menu
  entry that needs it). `sector_error`, `select_return_wait` and `print_select_return`
  are resident on purpose. Long branches in the larger files need `jeq`/`jne` (longbranch).
- The 1541 drive cannot answer while a payload runs; never poll it during one (see
  Drive payloads). Payloads that must survive DOS jobs belong in `$0400-$06FF`.
- VICE console mode crashes at start-up often; the helper scripts retry.
- The `DATA` segment (`$0800`, `type = bss`) is never cleared at start-up and the baseline
  C64 RAM test overwrites it: a variable there must be set before it is used.
- The drive-side format code and its tables are checked by `test/test_format.py` against a
  modelled rotating track; a 1 KB payload cannot grow past `$0700` (see Format).

## Architecture

**C64 side.** Resident code in bank 0 plus three RAM overlays (below). Own video
(`video.s`: 40x25 text straight to screen RAM, lower-case set, ASCII in, `vid_rev` for
reverse video), own keyboard (`keys.s`: matrix scan, one code per press, edge
detected), own IEC (`iec.s`: LISTEN/TALK/second/out/in/EOI, timeouts on CIA1 timer B).
`drv.s` turns IEC into drive operations: OPEN the command channel, memory write /
execute / read (`M-W`, `M-E`, `M-R`), the status line, DOS jobs, and `drv_run`, which
uploads a payload, executes it, waits, and reads its results.

**Drive payloads** (`drive/*.s`) are flat binaries linked at `$0300` (`align` at `$0400`) and
embedded with `.incbin`. Convention (`inc/drive.inc`): code at `$0300`, parameters at `$0770+`,
results at `$0780+`, `$077F` set to `$A5` when finished. Payloads run with `SEI`: the
drive's ATN interrupt would otherwise reset its stack, so the C64 must not talk to the
drive while one runs; it waits the known run time and then retries its read until the
drive answers. Drive RAM `$0300-$07FF` is free only while no DOS file is open, which
is why every tool checks the allocation byte `$024F` first (`sector_check_buffers`).
If buffers 0-3 are marked, it sends CLOSE 15 (`drv_close_all`: DOS closes every channel),
reopens 15, reads the channel table `$022B` (secondary addresses 0-14, `$FF` = not open),
and if nothing is open clears what is still marked in `$024F`: those are buffers DOS
kept with no owner. Only a channel that stays open is refused.
The parameter and result block (`$0770-$07FF`) and the speed test's events lie in the BAM
buffer, so after every payload `drv_run` sets `$1C` (DOS's "disk changed" flag, which the
write-protect sensor sets on a disk swap): DOS reads the BAM again before it next uses
it, instead of writing the payload's bytes back to the disk on a scratch or validate.
Motor timing in the 1541 ROM (901229-05): motor on sets `$48` = 60 controller interrupts
(timer `$3A00`, about 14.8 ms each), about 0.9 s before jobs run whatever the speed; motor
off about 3.8 s (255 interrupts) after the last job. Raw jobs try once; DOS reads retry. The cartridge is the only
controller on the bus, so any open file is one of its own failed runs (or a program used
before a C64 reset); the user has no other way to close it.

**Payload inventory.** `romcrc` (CRC-16 of 2 KB ROM blocks), `ramtest` (linked twice, at
`$0300` and `$0500`, so each copy tests the pages the other occupies), `viatest`, `led`,
`mech` (half-step and motor pulse), `manualstep`, `reverse`, `align`, `speed`, `ciamon`
(passive CIA), `ciatest` (active CIA).

**Shared capture code.** `rpm_capture_impl.inc` waits for a sync and captures the eight
GCR bytes after it through VIA2 byte-ready; `rpm_header_impl.inc` decodes and
validates a header (block type, XOR checksum, track, sector, disk ID). Both are
included by `align.s` and `speed.s`, with build options `rpm_capture_via_so`
(unrolled SO capture), `rpm_any_id` and `rpm_no_match`. `rpm_header.s` and
`rpm_capture.s` are host-test harnesses only.

### EasyFlash banking and overlays

EasyFlash starts in Ultimax mode; the reset stub (`easyboot.s`, last bytes of bank 0)
copies a trampoline to the stack page, switches to 16K mode and enters the program.
Every bank mirrors bank 0's ROML so the NMI vector stays mapped while banking.

| Bank | ROMH content | Runs at |
|------|--------------|---------|
| 0 | resident program (`$8000-$BFFF`; about 3.8 KB free, 2026-12-22) | in place |
| 1 | drive RAM-test payloads (`$A000-$A3F7`), file overlay (`$B000-$BFFF`) | `$0900-$0CFF` (payloads), `$1000-$1FFF` |
| 2 | main overlay: BAM, DOS format, alignment, error scan, 1571 mode, disk baseline (about 700 bytes free) | `$1000-$2DFF` |
| 3 | speed overlay: speed screen, drive payload, RPM arithmetic (about 4.5 KB free) | `$1000-$2FFF`; data at `$3000` |

The C64 RAM test overwrites all of these RAM areas, so every menu entry reloads its
overlay. One RAM stub at `$C000` (`easy_load_bank`) selects the bank, copies, restores
bank 0 and the caller's interrupt-disable state, then jumps back. `tools/mkeasy.py`
checks the sizes and fails loudly rather than overlapping. If the C64 RAM test fails,
the baseline skips the tests that depend on the staged RAM.

### Screen layout

`draw_screen` clears the page and draws the footer; `draw_footer` redraws rows 23
(drive selector, `Probe`) and 24 (cached DOS status) without disturbing the cursor,
colours or reverse flag, and is also called by `cache_status`. Content scrolls only
between row `vid_top` (1) and row 22. Pages print their own title on row 0; only the
main menu prints the cartridge title. Convention: titles and messages use initial
capitals, not all caps; results go in a fixed column via `res_ok` / `res_fail` /
`res_skip` / `res_done` (column `RES_COL`).

## Protocol and hardware facts (verified against VICE true-drive and the real ROMs)

- Probe a device with LISTEN **plus a secondary address**: every device acknowledges the
  first ATN byte; only the addressed one keeps DATA low afterwards.
- Writes to channel 15 are ignored until it has been OPENed (secondary `$FF`).
- A drive command executes only if its **last byte is sent with EOI** (hold CLK released
  until the drive answers with a short DATA-low pulse; poll that pulse tightly).
- Receiving a byte: take DATA from the **same read** that shows CLK high (the bit is
  valid only briefly); tight loops, no helper calls.
- Job queue at `$00-$05`, bit 7 = pending, the result replaces it (1 = OK). Allow
  0.5-1 s for motor spin-up before a job runs; poll, do not assume.
- After `OPEN` of a file or directory the drive can be busy; an immediate command-channel
  query fails with IEC error `E_RDY`. `drv_wait_status` retries with delays and a bound.
  A file CLOSE can also leave UNLISTEN failing with `E_RDY` once, which is retried.
- Do not read the CIA2 port latch at start-up to preserve the VIC bank bits (it can read
  0 = VIC bank 3 and the text vanishes); set `$07` explicitly, and set `$D016=$C8`.
- 1541 VIA2 port B (`$1C00`): bit 2 motor, bit 3 LED, bits 0-1 stepper phase, bits 5-6
  density, bit 7 SYNC (active low), bit 4 write-protect. The stepper phase is two bits:
  one half-step is +/-1 modulo 4. There is no track-0 sensor; DOS relies on the stop.
- Byte-ready on a 1541 is signalled to the CPU through the SO pin; polling VIA IFR missed
  bytes in VICE, so `align` and `speed` enable CA2/SO and read in an unrolled loop
  (PCR is saved and restored).
- VIA1 timer 1 is used by the speed payload as a free-running 16-bit time base; it must
  be sampled at least every 65 ms (the capture timeouts are about 15 ms), and ACR,
  latches and the flag are restored afterwards.
- A 1541 has **no index sensor**; the speed test identifies a revolution from repeated
  sector headers (see README). A timestamp modulo 2^24 cannot distinguish an interval
  of 2^24 cycles or more from a shorter one, so bursts are bounded below that.
- `lda $0000,x` assembles as zero page; use `a:$0000,x` for absolute operands.
- 6502 hazards that caused bugs here: `vid_dec8` and `key_get` preserve X/Y or set Z as
  documented; `iec_in` must not use Y; `drv_read` overwrites `pos`; the `COLOR` macro
  clobbers A; cheap `@` labels are scoped to the previous global label.
- Table CRC-16 over 16 KB takes about 0.5 s of drive time.

## Feature internals

**Error scan** (`sector.s`, main overlay): reads every sector with DOS jobs and fills one table
cell per track (`scan_place` maps track to row and column: two columns for 35 tracks, four
for 70). Progress dots from `ui_tick` are parked on row 22 (`align_dots`) so they do not land
in the table. The first bad sector is kept in `scan_ft/fs/fj`.

**Format (F)** (`sector.s` main overlay; payload `drive/format.s`, one track per run).
The C64 sends track, ID1, ID2 and a head move (`$FF` = knock against the stop and end on
phase 0, which is track 1; then 2 half-steps in per track) to `$0770`, loads the payload at
`$0300` once and runs it with a fixed wait (14 x 250 ms for the first, 4 after); results are
status, failing sector and sector count (`drive/format.inc`). The payload erases the track
with $55 for 33 pages, writes sync, header, gap, sync and data for every sector, then reads
it back and compares against the same tables: nothing is decoded. The header is split: five
coded bytes per sector at `$0700` and a shared tail (ID and $0F $0F) after them. Empty data
blocks are one first group plus 64 repeated ones (`tools/mkgcr.py` makes `gtab`); sector 18/0
gets the link 18/1 and the DOS version byte `A`, because DOS answers 73 to `N:` without it
(it takes the ID from the headers, not the BAM). When all 35 tracks pass the C64 bumps the
head (job `$C0`, so DOS knows where it is) and sends `N:DIAGNOSTIC`, which writes BAM and
directory. Gaps (6, 9, 14, 6 bytes by zone) leave about 2% for a fast motor; DOS's own
format leaves 1.4%. Code budget: `$0300-$06FF` plus the header table up to the parameters at
`$0770`; `drvformat.cfg` stops the code at `$0700`. Byte timing is tight: a write must land
within about 18 cycles of the previous gap, so each group is straight code and the choice of
groups is made outside the byte stream; `test_format.py` fails on any missed byte except in
the $55 gap and compares every block against `mkgcr.py`. Not in the 16 KB ROM (`-D ROM16`
aliases `disk_format` to the slow format).

**Directory** opens `$` on DOS channel 0 and reads the BASIC listing, closing the
channel on exit or drive change; a first version sent `I` and raw jobs, which looked
like a format to the user.

**Alignment.** DOS initializes and reads 18/0 (disk ID, head position known). From then
until the end only the `align` payload moves the head. Positions are counted from DOS's
track 18. DOS finds 18 by its headers, so a head a whole track out still shows Rd = track: open problem.
Tried and rejected (2026-12-29): counting from the head stop after a bump (92 or 44 half-steps, phase 0).
On the user's aligned 1541 it read one track low from track 2 on where Jani's cartridge read Rd = track,
and Jani's does not bang the head. It does return the head to track 1, without banging (user). How it gets
its reference is not known (clean room: do not look). The user accepted the present behaviour (2026-12-30).
The payload: `DRV_RESULT+15` ($078F) is the
number of half-steps (bit 7 outward), the payload sets the speed zone, turns the motor on
(0.5 s spin-up if it was off), steps, samples up to 16 headers at the centre and half a
track inward, and leaves the head at the centre. At the end or on stop it is run back to
track 18 and DOS re-initializes (the payload overwrites the BAM buffer). A comms failure
mid-way leaves the head unknown. Headers of any disk ID give the track number; only this
disk's ID counts as valid. The payload is linked at `$0400` and has little room left in
its three pages. The scan is not Jani's measurement. The keyboard is sampled during the
wait (`run_key` in `drv.s`), which is how any key stops it. Test damage in VICE with a
G64 formatted by the emulated drive (`c1541`'s own G64 format writes a different ID into
the headers from the BAM's).

**Speed payload** (`drive/speed.s`): learns the track and its sector count from the
first good header, keeps an anchor header and a seen-set, records an event when the
anchor sector returns with every other sector seen once, and counts bad blocks,
duplicates, incomplete sets, sync and byte timeouts. Up to 10 events (24-bit period and
end time) are left at `$07C4`, in the DOS BAM buffer. The host sends no DOS commands (no
init, no head positioning); it only checks that no file is open, and at the end reads `$1C00` and
pokes it back with the motor bit (bit 2) cleared. Other tools initialize the disk themselves.
The speed zone (`$1C00` bits 5-6) is only set by DOS when it moves the head, so after a reset it
may not match the track. With a wrong zone no header decodes and the raw-block path is all that is
left, which can give readings of two turns or of a half. The payload therefore sets the zone itself:
from the parameter at `$07C3` if the host asks (1-4 = zone+1), else from DOS's zero page `$22`,
the track the head last reached (verified in the 325302-01/901229-05 ROM disassembly: the seek code
subtracts the target from `$22`, and the zone routine at `$F342` uses the table at `$FED6`: tracks
1-17 zone 3, 18-24 zone 2, 25-30 zone 1, 31+ zone 0). `$22` = 0 means DOS does not know: the zone is
left alone. After five bursts with no reading and no valid header the host tries each zone in turn.
A raw mark that returns after 330 ms or more is not a reading (a turn was missed).
VICE decodes headers in any zone (the reading just scales), so `vice_1541.py` sets `$1C00` to
track 18's zone through the monitor before the speed runs; the cycling is covered by the simulator. The code may run up to `$0773` (the target-header parameters at `$0770-$0773`
are unused here; the decoder's scratch starts at `$0774`; linker area `drv.cfg` is larger
than needed). The UI (`src/speed.s`) runs 0.5 s bursts back to back (the payload is uploaded once, then
re-run with `drv_run_exec`), keeps the newest 32 readings and shows statistics over the last 10.
The spin-down mode and the first-header time were removed to make room.

*Raw-block timing* (`sig_block`): while no valid header has been seen in a burst, a block with
sync whose header does not decode is identified by its eight raw bytes (the sector number of an
Apple II address field is in byte 7). One is remembered as the mark; when the same bytes come round
again after at least 65 ms (two 65.5 ms timer ticks) that is one turn. The same bytes sooner mean
a block that repeats within a turn (the data field of every blank Apple II sector): it is dropped as
a mark and the next block is taken.
There are no block counts. The page says "Timed from raw blocks, no headers" when readings exist and
no valid header was seen. Tested on the simulator (`test_speed_payload.py`, with a negative control
for the 65 ms rule) and in VICE with a hand-made G64 (sync and non-1541 blocks, identical data
fields): 300 RPM. First real-drive result (Apple-formatted disk, 2026-12-22): turns at about
298 RPM with one reading in ten at 957 RPM (62.7 ms, a block identity recurring inside a turn),
which the 65 ms rule removes; not re-tested on the real disk yet. The speed payload may now be as
long as `$0773`; it is about 1.06 KB.

**Active CIA test** failure bytes. Timer byte: `$01/$02` timer A count/underflow
timeout, `$04/$08` timer B. Control byte: `$01/$02` missing A/B interrupt status,
`$04/$08` one-shot did not stop, `$10/$20` flag did not clear, `$40` timer B not
clocked by A, `$80` masked interrupt reported. It checks the ICR status bit, not the
IRQ line.

**Stress test (W)** (after any file write the DOS leaves buffer 3 flagged in `$024F` although no channel owns it, so the outer reads use `sector_init_unchecked`; the guard ran at the start) writes `DIAG-PERF` (type P) on a data channel without the DOS
overwrite modifier, verifies EOI and every byte on read-back, scratches it with
`S0:DIAG-PERF` and then reads tracks 1 and 35 with DOS jobs, then runs the track passes. The disk is
formatted first, so a file-exists status cannot happen. (The earlier 1 KB file
performance test was folded into this.)

## Testing

- `make test` runs `test_*.py` and `test_run.sh`. `sim6502.py` is a small NMOS 6502
  simulator with read/write/step hooks; tests stub the drive transport (`drv_*`,
  `iec_*`) at the C64 side and model VIA/GCR signals for payloads. It caught real bugs
  (for example the zero-page `lda` above).
- Payload tests (`test_align.py`, `test_speed_payload.py`, `test_led.py`, `test_mech.py`,
  `test_rpm_*.py`, `test_ciamon.py`, `test_ciatest.py`, `test_ramtest.py`) run the
  built binary on the simulator against synthetic signals. `test_speed_payload.py`
  models a rotating track, wobble, dropped and corrupt headers, spin-up, and no disk.
- UI tests (`test_menu.py`, `test_speed.py`, `test_fileperf.py`, `test_headmanual.py`,
  `test_reverse.py`, `test_performance.py`, `test_command.py`) run the real program
  with the drive stubbed and check screen text and colours.
- `test_keys.py` exercises the real keyboard scan against a simulated matrix.
  `test_easyflash.py` checks the CRT structure, reset, every overlay loader in both
  interrupt states, and the packaging guards.
- `testkey` (zero page) lets a headless harness press keys because VICE key injection
  cannot reach code that bypasses the KERNAL. The real scan is covered separately;
  an earlier bug survived because tests injected the key.
- `make vice-test` (`test/vice_1541.py`) runs headless `x64sc -console` with the real
  1541 ROM and the cartridge, drives the program with monitor breakpoints and the
  `testkey` hook, and reads program/drive memory with `save`. It never captures the
  screen and uses temporary disk images only. VICE 3.9 console mode crashes at
  start-up 25-50% of the time, unrelated to this code; the harness retries and
  accepts a crash only when every requested result file was written.
  `-drive8rpm` sets the emulated spindle speed (one try of `-drive8wobblefrequency` /
  `-drive8wobbleamplitude` showed no effect). At 31500 (315.0 RPM) DOS could no longer
  read the disk; 31499 worked.

## Working conventions

- Text goes through the macros in `inc/print.inc` (`PRINT`, `PRINTLN`, `PRINTC`, `PRINTLNC` and
  the `...2` forms with a blank line): one call to `vid_pstr`, which treats ASCII 10 inside a
  string as a newline and a byte of `$80+n` as "set colour n". Do not write `PRINT` followed by
  `jsr vid_nl`, or `COLOR` followed by `PRINT`. Colour names (`C_RED` ...), `SETPTR` and
  `PAGE "Title"` (new page with a white title) are in the same file; no literal colour numbers.
  A byte `X_STOPS` in a string prints "Any key stops" (table in
  `video.s`; such strings need braces: `PRINTLN {" Y starts; ", X_EXITS}`).
- Drive operations use the macros in `inc/drive.inc`: `DRV_RUN` / `RUN_SET` (payload descriptor
  inline after the call), `DRV_WRITE`, `DRV_CMD`. `drv_command` takes X/Y = text, A = length;
  `drv_seek` (X/Y = track, sector) runs DOS job `$B0` on buffer 4.
- Shared blocks, all resident in `main.s` unless noted: `buffers_ready` (C=1 after printing why
  not, so callers just `jcs` to their wait; `buffers_ready_res` prints "Fail" in the result
  column first), `print_job_media_hint` (C=1 if it printed), `sector_error` (also prints the media hint),
  `dos_result` (wait + " DOS status: ..."), `print_stat` and `print_buffers_busy` (both end the
  line), `head_unknown` / `head_unknown_comm`, `print_digit_hint`, `fetch_track` (sector 0 of
  track A, `sector.s`), `params_save` / `recalibrate` / `head_step` (file overlay,
  `headmanual.s`), `vid_bol` (newline unless at column 0: use after progress dots).
- `key_get` returns `testkey` itself; do not test `testkey` at call sites. Test stubs of
  `key_get` must do the same and set Z.
- When inserting a routine between labels, check the code above does not fall through.

- Clean room: do not copy from Jani's cartridge, Zibri's speed test, Commodore listings
  or ROM bytes. `DRIVES/` ROMs are for checksums and emulation only.
- Verify against the ROM or VICE rather than guessing; report failures as they are.
  After small changes run only the relevant test; `make test` before a commit.
- Tests must use temporary disk images, never `diagnostic-test.d64`.
- Destructive tools must warn, ask explicitly, check buffers first and report the
  drive's own status.
