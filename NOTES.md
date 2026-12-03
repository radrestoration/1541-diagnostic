# Developer notes

How the cartridge works, the facts that cost time to learn, and how it is tested.
User-facing description, safety notes, verification status and the to-do list are in
[README.md](README.md).

## Handover (2026-11-30)

**State.** Version 0.1 (alpha), menu title `v0.1`, first release tag intended `v0.1.0`.
Release rules (`make release`, `make publish TAG=v0.1.0`, `DRY=1` to preview) and
`CHANGELOG.md` are in place and were dry-run; nothing has been tagged or pushed. HEAD is
`Add screenshots`; about 28 files of later work are **uncommitted** (menu/key
consistency, probe/footer, scan table, alignment speed-up, speed-test rewrite, print
macros). `make test` and the full VICE suite (`make vice-test`) passed 2026-12-03.

**User preferences.** Do not stage or commit anything unless asked. Keep replies short.
The user does the final README check and the full test runs; light testing is enough.
Screenshots (`tools/screenshots.py`, rendered from VICE memory, `screenshots/`) are
paused until the UI settles; the README still points at six pictures that are now out
of date (menu footer, speed, scan).

**UI conventions now in force** (keep new pages consistent):
- Leaving a page: one prompt on screen row 22. `select_return_wait` ("Q to exit, Space
  to repeat": C=1 repeat, C=0 exit; drive keys only change the drive); pages with their
  own keys call `print_quit_prompt` ("Q to exit", cursor unchanged) and must ignore other
  keys. `log_room` keeps scrolling output (head, 1571 mode) above it. Destructive tools
  need `Y`. The DOS command console entry keeps STOP as the exit.
- Last line of a test or action: `end_passed` / `end_done` / `end_failed` / `end_stopped`
  (speed verdicts and baseline counts are their own last line; viewers have none). No full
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
- Alignment table: `align` payload is linked at `$0400` and uploaded once; the table skips
  the outward sample (bit 7 of the sector-count parameter); about 2.4 s per track. Between
  column shows 0 when nothing is readable there (timeouts at the half-track are normal).
  The H detail page was removed 2026-11-30, so the payload's outward sample is now unused
  (could be dropped from `drive/align.s` and `test_align.py`; payload was VICE-verified as is).
- Head exerciser: the manual half-track page was removed 2026-11-30; F6/F7 step and stay
  (`head_step` in `headmanual.s`), keys other than F2/F5/F6/F7 call `head_step_done` first.
- No track progress during a DOS format (verified in VICE 2026-11-30, true-drive 1541,
  stock KERNAL, BASIC probe): `OPEN15,8,15,"N:TEST,ID"` did not return for the whole format
  (149 s emulated); M-R sent afterwards was answered at once and already showed the
  finished state. The drive holds the bus while N: runs, so the format phase can only show
  dots; slow format's own verify pass shows tracks on the grid.
- Progress dots (`ui_tick` in the drive waits) go on the current line: print the step's
  label first, then the wait, then the result (`res_pos` column or `vid_bol`).
- Speed test: no spindle stop and no spin-up page; 0.5 s bursts, display refreshes about
  once a second; figures are over the last 10 readings; keeps trying until a key is
  pressed and shows header/no-sync/bad counts and DOS's own status while it has nothing.
  The payload's mode 1 (stop motor and rest) and first-header timing are now unused.
- "Initialize disk" menu entry removed; `Q/F` is quick/slow format; `K` (full DOS format
  with name and ID) still works but is not listed.
- Fixed in the file performance test: the outer reads skip the buffer guard because DOS
  leaves buffer 3 flagged after a file write.

**Open items and decisions waiting.**
- To do (2026-12-03, user is first checking everything): DOS format (`K`) is not on the
  main menu: list it (`Q/K/F  Quick/DOS/Slow format`) or drop it (quick format already
  falls back to a full format). Finished pages still show `Y to start` above the result.
  `make vice-test` not rerun since the text, ending and progress-dot changes.
- 16 KB ROM build (2026-12-03, EasyFlash stays the main product with all features):
  `make rom16` / `make rom16-test`. All features (1571 included); `-D ROM16` only changes
  the loader and start-up. `src/rom/boot16.s` ($E000) unpacks the resident part to $8000
  with $01=$36 (so it must be in the $E000 window); overlays are unpacked on demand with
  $01=$37 by a loader that sits below $A000; the program runs with $01=$35.
  `tools/mkrom16.py` places the chunks. Own packer `tools/lzpack.py` + unpacker
  `src/rom/unpack.inc` (replaced LZSA2: better ratio, smaller code, runs from ROM).
  About 380 bytes free with all features (189 at $A000, 195 at $E000). Tried and rejected:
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
- "Drive buffers in use" from Validate, seen once on real hardware, perhaps after an
  interrupted alignment or speed test (not reproduced; left for now).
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
| 0 | resident program (`$8000-$BFFF`; about 512 bytes free) | in place |
| 1 | drive RAM-test payloads (`$A000-$A3F7`), file overlay (`$B000-$BFFF`) | `$0900-$0CFF` (payloads), `$1000-$1FFF` |
| 2 | main overlay: BAM, DOS format, alignment, error scan, 1571 mode, disk baseline (about 1.2 KB free) | `$1000-$2DFF` |
| 3 | speed overlay: speed screen, drive payload, RPM arithmetic (about 3.6 KB free) | `$1000-$2FFF`; data at `$3000` |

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

**Directory** opens `$` on DOS channel 0 and reads the BASIC listing, closing the
channel on exit or drive change; a first version sent `I` and raw jobs, which looked
like a format to the user.

**Alignment.** Before each track DOS positions the head with a sector read, then the
payload samples up to 16 headers at the centre and at the half-track inward, plus the
outward half-track in detail mode. Percentages are valid headers among candidates
(data blocks excluded); at the half-track, valid same-ID headers from any standard
track count. The scan is not Jani's measurement. The `align` payload is linked at `$0400` (DOS buffers 1-3), which DOS jobs leave alone, so the table uploads it once and only re-runs it (`drv_run_exec`) for each track; the table also sets bit 7 of the sector-count parameter to skip the unused outward half-track sample. The wait per track is 1.5 s, about the longest the payload can run without a sync (about 2.4 s a track in all, 35 tracks in about 80 s under VICE); the
keyboard is sampled every 10 ms during the wait (`run_key` in `drv.s`), which is how
any key stops it.

**Speed payload** (`drive/speed.s`): learns the track and its sector count from the
first good header, keeps an anchor header and a seen-set, records an event when the
anchor sector returns with every other sector seen once, and counts bad blocks,
duplicates, incomplete sets, sync and byte timeouts. Up to 18 events (24-bit period and
end time) are left at `$0700`, the DOS BAM buffer, so the host re-initializes the disk
afterwards. The UI (`src/speed.s`) runs 0.5 s bursts back to back (the payload is uploaded once, then
re-run with `drv_run_exec`), keeps the newest 32 readings and shows statistics over the last 10.
The payload's spin-down mode and first-header timing are no longer used by the UI.

**Active CIA test** failure bytes. Timer byte: `$01/$02` timer A count/underflow
timeout, `$04/$08` timer B. Control byte: `$01/$02` missing A/B interrupt status,
`$04/$08` one-shot did not stop, `$10/$20` flag did not clear, `$40` timer B not
clocked by A, `$80` masked interrupt reported. It checks the ICR status bit, not the
IRQ line.

**File performance** (after any file write the DOS leaves buffer 3 flagged in `$024F` although no channel owns it, so the outer reads use `sector_init_unchecked`; the guard ran at the start) writes `DIAG-PERF` (type P) on a data channel without the DOS
overwrite modifier, verifies EOI and every byte on read-back, scratches it with
`S0:DIAG-PERF` and then reads the outer tracks with DOS jobs. A file-exists status
stops it without scratching.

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
