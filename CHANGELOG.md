# Changelog

1541 Diagnostic, newest first. `make publish TAG=vX.Y.Z[-rcN]` uses the
`## vX.Y.Z[-rcN]` section below as the GitHub release notes, so add the section
(heading plus text) before publishing. Keep unreleased work under `## Unreleased`.

## Unreleased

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
