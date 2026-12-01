# Changelog

1541 Diagnostic, newest first. `make publish TAG=vX.Y.Z[-rcN]` uses the
`## vX.Y.Z[-rcN]` section below as the GitHub release notes, so add the section
(heading plus text) before publishing. Keep unreleased work under `## Unreleased`.

## Unreleased

- Head exerciser: the separate manual half-track page is gone; F6/F7 now half-step in/out
  and leave the head there, showing the position. Other keys have DOS recalibrate first.
- Alignment check: the H detail page (centre/out/in on tracks 2, 18, 34) is gone.
- File performance test: one line per step (format, write, read and verify, delete, read
  track 1 and 35) with the time or OK/Fail in a right-hand column.
- Formats: shorter pages. Quick/DOS format show one warning line, then the entry, then a
  summary to confirm, and "Formatting ... OK/Fail". Slow format: Y = 35 tracks, B = 70,
  progress on the error scan's track grid.
- Reverse knock prints "moving head" with progress dots on the same line, then "Finished.".
- Read failures now add the "Check for a readable disk" hint on every page; "buffers in
  use" and "Recalibration failed" are always red.
- Code clean-up: about 2 KB smaller.

## v0.1.0 - 2026-11-29

First alpha. `1541-diagnostic-v0.1.0.zip` holds `diag.crt` (an EasyFlash cartridge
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
