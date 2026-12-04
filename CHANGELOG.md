# Changelog

1541 Diagnostic, newest first. `make publish TAG=vX.Y.Z[-rcN]` uses the
`## vX.Y.Z[-rcN]` section below as the GitHub release notes, so add the section
(heading plus text) before publishing. Keep unreleased work under `## Unreleased

## v0.2.0 - 2026-12-03

Second release: a consistency pass over every screen, and a new stress test. The zip holds
`1541-diagnostic.crt` (EasyFlash), the three 16 KB ROM images, the README and the licence. As before it is tested on a
6502 simulator and in VICE; treat real-drive results as observations rather than verdicts.

### New

- Stress test (W, then F; erases the disk): full format, 32 KB file, and three
  write/verify passes on tracks 35, 18 and 1; stops at the first failure.
- 16 KB BASIC + KERNAL replacement ROM with the same features: `1541-diagnostic.bin`, or
  `-a000.bin` and `-e000.bin` as two 8 KB halves (tested in VICE only).

### Changed

- One way out of every page: "Q to exit, Space to repeat"; pages with their own keys
  show "Q to exit".
- Tests and actions end with Passed, Done, Failed or Stopped.
- Confirmation pages: red warning, white "Y to start"; no text entry for formats.
- Progress dots are erased when the result prints.
- Quick format falls back to a full DOS format when it fails, showing the drive's status.
  Quick and DOS format use the name DIAGNOSTIC (ID DI).
- Slow format: DOS format, then every sector read back, shown track by track.
- P probes the drives again from any page, not only the menu. The previous-page key on
  the sector viewer and BAM is now "-".
- Alignment check: the cartridge steps the head itself, so unreadable tracks are still
  examined; it shows the track number found (any disk ID) or why none could be read,
  and ends Failed with a count of bad tracks.
- Fixed: the head exerciser could treat the head as already half-stepped (for example
  after the baseline RAM test), so the first F6/F7 moved from an unknown position.
- Baseline: the "Drive DOS" status check is now "Drive responds"; a status left over
  from earlier no longer fails a drive.
- Baseline with disk: a readable track 18 without a 1541 directory is a warning (with
  the byte found), no longer a failure.
- Speed test: only the numbers are redrawn; no bar graphic.
- File performance test: one line per step with its time.
- Head exerciser: F6/F7 half-step and stay, replacing the manual half-track page.
- Read failures add a "Check for a readable disk" hint on every page.
- Menu: "Disk error scan" and "Disk BAM". About 2 KB smaller code.

### Removed

- Alignment check: the reference disk read check and the H detail page.

### Known issues

- DOS format (K) works but is not listed on the menu.
- Finished pages still show "Y to start" above the result.
- "Drive buffers in use" was seen once from Validate on a real drive (not reproduced).
- A drive with a faulty write-protect circuit is likely to look like a protected disk.
- Persistent motor-on in the head exerciser is not reliable.
- The 1570/1571 pages are tested on the simulator only.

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
