# Changelog

1541 Diagnostic, newest first. `make publish TAG=vX.Y.Z[-rcN]` uses the
`## vX.Y.Z[-rcN]` section below as the GitHub release notes, so add the section
(heading plus text) before publishing. Keep unreleased work under `## Unreleased`.

## v0.5.0 - 2026-12-30

The stress test is now on its own, F is our own track-by-track format, and failures 
say much more about what went wrong. As before it is tested on a 6502
simulator and in VICE; treat real-drive results as observations rather than verdicts.

### New

- **F is our own format.** Drive code writes every track and reads it back, one track at
  a time, so the page shows each track turning OK and says why one failed (no sync,
  sector 0 not found, bad header, bad data, write protected). It continues after a bad
  track, ends with a count and Failed, and works on a blank or foreign disk. When all
  tracks verify, DOS writes the empty directory. No retries. About a minute in VICE.
  35 tracks only. The 16 KB ROM does not have it (there F is still the slow format).

### Changed

- **Drive buffers in use** no longer locks the tools out until the drive is reset. DOS 2.6
  keeps a buffer after writing a file and after a command that fails, so after a stress test
  (or a failed DOS command) every tool refused. The check now closes every drive channel, as
  CLOSE 15 does, and frees buffers no channel owns; it refuses only if a file stays open.
- After a payload runs, DOS is told the disk changed (`$1C`), so it reads the BAM again.
  The payloads' parameter and result block lies in DOS's BAM buffer: in VICE, the baseline
  then a scratch from the DOS command console (`S:*`) wrote that block to the disk as its
  BAM (71, DIR ERROR, the disk ID gone, 940 blocks free).
- Directory: a close that fails is tried again on the way out, on the drive the directory
  was opened on, instead of being forgotten with the channel still open.
- `make test` works from a clean tree (the payload binaries the tests read were deleted as
  intermediate files).
- VICE tests: the drive on unit 9 alone, and a failed DOS command followed by the viewer.
- Stress test failures say more: the byte offset, what was written and what came back, how many
  bytes of a sector differ, the DOS error in words for a failed job, and how long the step
  had run. Writing and reading the 32 KB file report the byte they stopped at.
- Format (F) stops at once on track 1 if nothing it wrote can be read back ("No disk, or
  the drive cannot write") instead of marking all 35 tracks.
- "Disk initialization failed", "Directory open failed" and "Format failed" put the DOS
  status on its own line, so it no longer wraps mid-word; Directory ends with Failed.
- A DOS status read that comes back as a lone $FF (the drive still busy) is retried instead
  of reported as a failed initialization. Seen in VICE with a 270 RPM drive.
- Alignment: the head's trip home ticks on the progress line. Every wait for a key first
  erases any progress dots. Stray dots were seen on a real drive after stopping early (not
  reproduced; the cause is not known).
- Menu: the command letter is shown inverted, inside the name where it fits (**B**aseline,
  Disk **e**rror scan, Send DOS **c**ommand ...). The 1570/1571 entries are now in the
  order 6, 7, G. Stress test is "Write stress test".
- **Speed test on disks without 1541 headers.** When no valid header can be read but the drive
  sees sync marks (an Apple II disk, say), a turn is timed from the return of the same raw
  block, and the page says "Timed from raw blocks, no headers". Formatted disks are measured
  as before. A disk with no sync at all (blank, no disk) still reads
  "No sync". The payload lost its unused spin-down mode and first-header time to make room.
- Disk initialize waits up to about 15 s (was 2 s) for the drive. A disk the drive cannot read (an
  Apple-formatted one, say) keeps it retrying and deaf to the bus, which was reported as
  "Communication failed (err 02)" on every page that starts by initializing the disk.
- Speed test no longer sends DOS commands (no initialize, no head move, no initialize afterwards)
  and has no separate "DOS:" lines: the drive's status is the one on the bottom line. The motor is
  switched off when the test ends. Raw-block timing keeps its first mark for the whole burst, so it
  settles faster. If nothing at all is read for five bursts the drive's speed zone is tried in
  turn (DOS sets it only when it moves the head, so it can be wrong after a reset).
- Speed test: the payload sets the speed zone from the track DOS says the head is on, so readings
  no longer depend on whatever zone DOS last used (a wrong zone left only the raw-block path, which
  could give 150 RPM or very high figures on a real disk). Raw-block readings of two turns are no
  longer accepted.
- New colours: a blue screen with a black border, with lighter reds, greens and greys to suit.
- Alignment check is quicker (a shorter wait on each track), and its spinner sits at the end of
  the "Any key stops" line.
- While the drives are probed (start-up and P) the border is light grey and a spinner turns at the
  end of "Scanning units 8-11" on the status line, so a slow probe does not look like a hang. The
  border is black again afterwards.
- Progress dots are now a spinner (| / - \ going round) everywhere the tools wait: the
  probe, formats, the stress test's sectors and the other long DOS waits.
- Stress test: two passes instead of three, each step labelled "Pass 1 of 2 write" / "verify".
- Menu order: Baseline (both), Directory, Speed test, Alignment check, Write stress test; then the
  rest (head exerciser, viewer, error scan, timed read, BAM, format, validate, DOS command); the
  1570/1571 entries stay on their own at the end.
- The banner ("Rad Restoration 1541 Diagnostic v0.5") is on every page; page titles and content
  sit one row lower. To make room the error scan and alignment check put their verdict (Passed,
  Failed, Stopped) beside the result line, and the directory shows 19 entries a page.
- LED test: shows ON, OFF, ON (about 2 s each) in the result column, then OK, instead of dots.
- The 16 KB ROM no longer has the 1570/1571 pages (6, 7, G), the 70-track slow format or the
  viewer's 1571 layout. That freed about 1.1 KB, which went to the speed test's raw-block
  timing and messages. The EasyFlash cartridge is unchanged.
- The file performance test is gone: the stress test is now `W` on its own, and does
  the file write/read/scratch (32 KB) and the timed reads of tracks 1 and 35 itself.
  It asks for confirmation as it erases the disk.
- The slow format moved from F to Z. DOS format (K) is unchanged and still
  not in the menu. The quick format (Q) is removed.

### Known issues

- Alignment counts positions from the track 18 that DOS finds, so a head that is a whole track
  out still reads each track as itself.
- Stray progress dots after stopping Alignment early, seen on one real drive.
- Seen once on real hardware (the EasyFlash image on a Kung Fu Flash), after a format: the speed
  test page in the wrong character set and colours. Not reproduced; the cause is not known.
- The 2% fast-motor allowance and the timing of F have not been checked on real drives.
- In VICE, K, Z and the stress test on a write-protected image show 21 (read error)
  where a real drive should say 26 (write protect).
- The 16 KB ROM keeps the slow format on F (our own format needs about 1.5 KB more) and has
  about 1.1 KB free.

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
