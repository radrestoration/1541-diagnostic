# Developer notes

How the cartridge works, the facts that cost time to learn, and how it is tested.
User-facing description, safety notes, verification status and the to-do list are in
[README.md](README.md).

## Architecture

**C64 side.** Resident code in bank 0 plus three RAM overlays (below). Own video
(`video.s`: 40x25 text straight to screen RAM, lower-case set, ASCII in, `vid_rev` for
reverse video), own keyboard (`keys.s`: matrix scan, one code per press, edge
detected), own IEC (`iec.s`: LISTEN/TALK/second/out/in/EOI, timeouts on CIA1 timer B).
`drv.s` turns IEC into drive operations: OPEN the command channel, memory write /
execute / read (`M-W`, `M-E`, `M-R`), the status line, DOS jobs, and `drv_run`, which
uploads a payload, executes it, waits, and reads its results.

**Drive payloads** (`drive/*.s`) are flat binaries linked at `$0300` and embedded with
`.incbin`. Convention (`inc/drive.inc`): code at `$0300`, parameters at `$0770+`,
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
| 2 | main overlay: BAM, DOS format, alignment, 1571 mode, disk baseline (about 430 bytes free) | `$1000-$2DFF` |
| 3 | speed overlay: speed screen, drive payload, RPM arithmetic (about 3.6 KB free) | `$1000-$2FFF`; data at `$3000` |

The C64 RAM test overwrites all of these RAM areas, so every menu entry reloads its
overlay. One RAM stub at `$C000` (`easy_load_bank`) selects the bank, copies, restores
bank 0 and the caller's interrupt-disable state, then jumps back. `tools/mkeasy.py`
checks the sizes and fails loudly rather than overlapping. If the C64 RAM test fails,
the baseline skips the tests that depend on the staged RAM.

### Screen layout

`draw_screen` clears the page and draws the footer; `draw_footer` redraws rows 23
(drive selector, `(P)robe`) and 24 (cached DOS status) without disturbing the cursor,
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

**Directory** opens `$` on DOS channel 0 and reads the BASIC listing, closing the
channel on exit or drive change; a first version sent `I` and raw jobs, which looked
like a format to the user.

**Alignment.** Before each track DOS positions the head with a sector read, then the
payload samples up to 16 headers at the centre and at the half-track inward, plus the
outward half-track in detail mode. Percentages are valid headers among candidates
(data blocks excluded); at the half-track, valid same-ID headers from any standard
track count. The scan is not Jani's measurement. The wait per track is about 2 s; the
keyboard is sampled every 10 ms during the wait (`run_key` in `drv.s`), which is how
any key stops it.

**Speed payload** (`drive/speed.s`): learns the track and its sector count from the
first good header, keeps an anchor header and a seen-set, records an event when the
anchor sector returns with every other sector seen once, and counts bad blocks,
duplicates, incomplete sets, sync and byte timeouts. Up to 18 events (24-bit period and
end time) are left at `$0700`, the DOS BAM buffer, so the host re-initializes the disk
afterwards. The UI (`src/speed.s`) keeps up to 200 events and recomputes statistics
when the limits change.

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

- Clean room: do not copy from Jani's cartridge, Zibri's speed test, Commodore listings
  or ROM bytes. `DRIVES/` ROMs are for checksums and emulation only.
- Verify against the ROM or VICE rather than guessing; report failures as they are.
  After small changes run only the relevant test; `make test` before a commit.
- Tests must use temporary disk images, never `diagnostic-test.d64`.
- Destructive tools must warn, ask explicitly, check buffers first and report the
  drive's own status.
