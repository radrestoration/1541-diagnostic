# Changelog

1541 Diagnostic, newest first. `make publish TAG=vX.Y.Z[-rcN]` uses the
`## vX.Y.Z[-rcN]` section below as the GitHub release notes, so add the section
(heading plus text) before publishing. Keep unreleased work under `## Unreleased`.

## Unreleased

- Baseline with disk: a readable track 18 without a 1541 directory is a warning (with the
  byte found), no longer a failure.
- Quick format shows the drive's status before falling back to a full format.
- Progress dots are erased when the result prints.
- Baseline ends with "Passed" or "Failed" like everything else; a stopped error scan no
  longer says "No bad sectors".
- Confirmation pages: red warning, grey explanation, white "Y to start". Trailing full stops
  removed; menu entries "Disk error scan" and "Disk BAM" match their pages.
- `make rom16`: 16 KB BASIC + KERNAL replacement build, same features as the cartridge.
- Confirmation pages use one form ("Y to start") and a red warning line.
- Tests and actions end with one line: Passed, Done (green), Failed (red, under the
  reason) or Stopped (yellow). DOS status errors show in red. Alignment and error-scan
  failures are shown on a clean page.
- New stress test (W, then F): full format, 32 KB file, and three write/verify passes on
  tracks 35, 18 and 1; stops at the first failure. Replaces "format, then file test".
- One way out of every page, on the third line from the bottom: "Q to exit, Space to
  repeat" (drive keys change the drive there). Pages with their own keys show "Q to exit"
  and no longer leave on any other key.
- Alignment check: the reference disk read check (S) is gone.
- Speed test: the bar graphic is gone.
- Head exerciser: the separate manual half-track page is gone; F6/F7 now half-step in/out
  and leave the head there, showing the position. Other keys have DOS recalibrate first.
- Alignment check: the H detail page (centre/out/in on tracks 2, 18, 34) is gone.
- File performance test: one line per step (format, write, read and verify, delete, read
  track 1 and 35) with the time or OK/Fail in a right-hand column.
- Speed test: the page is drawn once and only the numbers are rewritten in place (no flicker,
  fixed width so a shorter value blanks the old one); no intro text or progress dots. Layout:
  Now, "Last 10 Readings" (min, max, average), Turns, then the verdict.
- Quick format falls back to a full DOS format when the disk is not CBM-formatted.
- Formats: shorter pages. Quick and DOS format use the fixed name DIAGNOSTIC (ID DI): Y
  confirms; no text entry. Slow format: Y = 35 tracks, B = 70; after
  the DOS format it reads every sector (no write-back), progress on the track grid.
- Reverse knock prints "moving head" with progress dots on the same line, then "Finished.".
- Read failures now add the "Check for a readable disk" hint on every page; "buffers in
  use" and "Recalibration failed" are always red.
- Code clean-up: about 2 KB smaller.

## v0.1.0 - 2026-11-29

First alpha. `1541-diagnostic-v0.1.0.zip` holds `1541-diagnostic.crt` (an EasyFlash cartridge
image, e.g. for a Kung Fu Flash or in VICE), the README and the licence. It is tested
on a 6502 simulator and in VICE with the real 1541 ROM; real-drive testing has only
just begun, so treat results as observations rather than verdicts.

### Features

- Baseline tests (C64 RAM, IEC bus, drive RAM/ROM/VIA, DOS status), with and without
  a disk.
- Head exerciser: bump, seeks, half-steps, motor pulse, LED, reverse knock, manual
  half-track stepping.
- Speed test with a running display, and an alignment check (35-track table,
  detail view, two-pass sector read).
- Sector viewer, error scan, directory, BAM, timed read and file performance test.
- Quick and slow format, validate, and a DOS command console (all destructive; each asks
  for confirmation).
- 1570/1571 support: two-sided scan, mode and side selection, CIA timer tests.
- Own video, keyboard and IEC code: the C64 KERNAL is never called.

### Known issues

- Menu wording and key handling are still being made consistent between pages.
- A "Drive DOS" baseline check reported FAIL on a good real drive (cause unknown).
- Startup probe hang reported on a C128 (not reproduced in x128).
- Persistent motor-on in the head exerciser is not reliable.
- The 1570/1571 pages are tested on the simulator only.
