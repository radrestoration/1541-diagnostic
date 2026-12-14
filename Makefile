# Drive diagnostic cartridge.
#   make             build 1541-diagnostic.crt (EasyFlash CRT) in build/
#   make test        host tests on the 6502 simulator (no emulator needed)
#   make vice-test   headless VICE 1541 integration run (needs x64sc and c1541)
#   make clean       remove build/ and 1541-diagnostic.crt
#   make release     versioned zip + SHA256SUMS -> build/release/ (committed tree only)
#   make publish TAG=v0.1.0   tag, push the tag, GitHub release (gh); DRY=1 previews
# Needs cc65 (CC65_HOME), python3 and VICE'"'"'s cartconv.
CC65_HOME ?= $(HOME)/retro/emulators/cc65
CA65 := $(CC65_HOME)/bin/ca65
LD65 := $(CC65_HOME)/bin/ld65
export CC65_HOME

$(shell mkdir -p build)

DRIVES ?= DRIVES
# Drive payloads the main program embeds with .incbin (see drive/).
PAYLOADS := romcrc ramtest_a ramtest_b viatest led ciamon ciatest mech
SRCS := main iec drv video keys c64test sector

all: 1541-diagnostic.crt

# Regenerated only when the local ROM images change; a fresh clone uses the committed file.
src/refs.inc: $(wildcard $(DRIVES)/dos*.bin)
	python3 tools/mkrefs.py $(DRIVES) $@

build/%.bin: drive/%.s inc/drive.inc drive/drv.cfg
	$(CA65) -o build/$*.o drive/$*.s
	$(LD65) -C drive/drv.cfg -o $@ build/$*.o

# Host-test harnesses around the shared capture/decoder code; not in the cartridge.
build/rpm_header.bin: drive/rpm_header.s drive/rpm_header.inc drive/rpm_header_impl.inc inc/drive.inc drive/drv.cfg
	$(CA65) -I drive -o build/rpm_header.o drive/rpm_header.s
	$(LD65) -C drive/drv.cfg -o $@ build/rpm_header.o
build/rpm_capture.bin: drive/rpm_capture.s drive/rpm_capture_impl.inc drive/rpm_header.inc drive/rpm_header_impl.inc inc/drive.inc drive/drv.cfg
	$(CA65) -I drive -o build/rpm_capture.o drive/rpm_capture.s
	$(LD65) -C drive/drv.cfg -o $@ build/rpm_capture.o
build/align.bin: drive/align.s drive/rpm_capture_impl.inc drive/rpm_header.inc drive/rpm_header_impl.inc inc/drive.inc drive/drv0400.cfg
	$(CA65) -I drive -o build/align.o drive/align.s
	$(LD65) -C drive/drv0400.cfg -o $@ build/align.o

# Not yet in the cartridge: built for its host test.
build/format_tables.inc: tools/mkgcr.py
	python3 tools/mkgcr.py $@
build/format.bin: drive/format.s drive/format.inc inc/drive.inc drive/drvformat.cfg build/format_tables.inc
	$(CA65) -I drive -I build -o build/format.o drive/format.s
	$(LD65) -C drive/drvformat.cfg -o $@ build/format.o

# Payloads that share the capture/decoder includes.
build/speed.bin: drive/speed.s drive/rpm_capture_impl.inc drive/rpm_header.inc drive/rpm_header_impl.inc inc/drive.inc drive/drv.cfg
	$(CA65) -I drive -o build/speed.o drive/speed.s
	$(LD65) -C drive/drv.cfg -o $@ build/speed.o

# the RAM test is linked twice, at $0300 and $0500, so each copy can test the
# pages the other one occupies
build/ramtest_a.bin: drive/ramtest.s inc/drive.inc drive/drv.cfg
	$(CA65) -o build/ramtest_a.o drive/ramtest.s
	$(LD65) -C drive/drv.cfg -o $@ build/ramtest_a.o
build/ramtest_b.bin: drive/ramtest.s inc/drive.inc drive/drv0500.cfg
	$(CA65) -o build/ramtest_b.o drive/ramtest.s
	$(LD65) -C drive/drv0500.cfg -o $@ build/ramtest_b.o

build/%.o: src/%.s inc/hw.inc inc/drive.inc src/refs.inc $(PAYLOADS:%=build/%.bin)
	$(CA65) -I . -o $@ $<

build/sector.o: src/sector.s inc/hw.inc inc/drive.inc drive/format.inc build/align.bin build/ciatest.bin build/format.bin
	$(CA65) -I . -o $@ $<

build/fileperf.o: src/fileperf.s inc/hw.inc inc/drive.inc
	$(CA65) -I . -o $@ $<

build/reverse-ui.o: src/reverse.s inc/drive.inc build/reverse.bin
	$(CA65) -I . -o $@ $<

build/headmanual.o: src/headmanual.s inc/drive.inc build/manualstep.bin
	$(CA65) -I . -o $@ $<

build/speed-ui.o: src/speed.s inc/drive.inc build/speed.bin
	$(CA65) -I . -o $@ $<

# The same arithmetic as the host tests, linked into the speed overlay.
build/rpm_math_cart.o: src/rpm_math.s
	$(CA65) -I . -D RPM_OVERLAY=1 -o $@ $<

OBJS := $(SRCS:%=build/%.o) build/fileperf.o build/reverse-ui.o build/headmanual.o build/speed-ui.o build/rpm_math_cart.o

build/diag.bin build/overlay.bin build/fileoverlay.bin build/speedoverlay.bin &: $(OBJS) cart.cfg
	$(LD65) -C cart.cfg -m build/diag.map -Ln build/diag.lbl -o build/diag.bin $(OBJS)

build/easyboot.bin: src/easyboot.s test/easyboot.cfg
	$(CA65) -o build/easyboot.o src/easyboot.s
	$(LD65) -C test/easyboot.cfg -o $@ build/easyboot.o

build/easyflash.bin: build/diag.bin build/overlay.bin build/fileoverlay.bin build/speedoverlay.bin build/easyboot.bin build/ramtest_a.bin build/ramtest_b.bin tools/mkeasy.py
	python3 tools/mkeasy.py build/diag.bin build/easyboot.bin build/ramtest_a.bin build/ramtest_b.bin build/overlay.bin build/fileoverlay.bin build/speedoverlay.bin $@

1541-diagnostic.crt: build/easyflash.bin
	cartconv -t easy -i build/easyflash.bin -o $@ -n "DRIVE DIAGNOSTIC"

# The RPM arithmetic on its own, for the host tests.
build/rpm_test.bin: build/rpm_math.o test/rpm.cfg
	$(LD65) -C test/rpm.cfg -Ln build/rpm_test.lbl -o $@ build/rpm_math.o

# 16 KB ROM build (One ROM): the whole program, packed (tools/lzpack.py).

rom16: 1541-diagnostic.crt
	CA65='$(CA65)' LD65='$(LD65)' sh tools/rom16.sh $(OBJS)

rom16-test: rom16
	python3 -I test/vice_rom16.py

test: 1541-diagnostic.crt build/rpm_header.bin build/rpm_capture.bin build/rpm_test.bin build/format.bin
	python3 -I test/test_ramtest.py
	python3 -I test/test_keys.py
	python3 -I test/test_menu.py
	python3 -I test/test_performance.py
	python3 -I test/test_fileperf.py
	python3 -I test/test_easyflash.py
	python3 -I test/test_command.py
	python3 -I test/test_led.py
	python3 -I test/test_ciamon.py
	python3 -I test/test_ciatest.py
	python3 -I test/test_mech.py
	python3 -I test/test_headmanual.py
	python3 -I test/test_reverse.py
	python3 -I test/test_align.py
	python3 -I test/test_format.py
	python3 -I test/test_rpm_math.py
	python3 -I test/test_rpm_header.py
	python3 -I test/test_rpm_capture.py
	python3 -I test/test_speed_payload.py
	python3 -I test/test_speed.py
	bash test/test_run.sh

# Needs headless VICE (x64sc) and c1541; uses temporary disk images only.
vice-test: 1541-diagnostic.crt
	python3 -I test/vice_1541.py

clean:
	rm -rf build 1541-diagnostic.crt

# --- Releases ------------------------------------------------------------
# make release                  the zip named with the version, plus VERSION.txt inside it
#                               and SHA256SUMS -> build/release/ (committed tree only)
# make publish TAG=v0.1.0       tag it, push the tag, and a GitHub release with that zip
#                               (gh, logged in); a "-" in the tag makes it a pre-release.
#                               The release notes are that tag's "## vX.Y.Z" section of
#                               CHANGELOG.md. DRY=1 prints what it would do.
# The version is `git describe`: the tag itself on a tagged commit, else tag-N-gHASH.
ZIP     ?= zip
VERSION := $(shell git describe --tags --always 2>/dev/null)
NAME    := 1541-diagnostic

# The release notes are the "## <TAG>" section of CHANGELOG.md (to the next "## "); publish
# refuses a tag with no section. CHANGELOG.md is kept by hand, newest version first.
NOTES = awk -v t='$(TAG)' '$$0 ~ "^\#\# \\[?" t "\\]?( |$$)" {p=1; next} /^\#\# /{p=0} p' CHANGELOG.md

release: ## versioned zip (CRT and 16 KB ROM images) + SHA256SUMS -> build/release/ (refuses uncommitted changes)
	@git diff --quiet HEAD -- || { echo "release: uncommitted changes - commit first"; exit 1; }
	@test -z "$$(git ls-files --others --exclude-standard)" || { echo "release: untracked files - commit or remove them"; exit 1; }
	$(MAKE) clean
	$(MAKE) rom16
	@rm -rf build/release && mkdir -p build/release
	@printf '%s\n' "$(NAME) $(VERSION)" "commit $$(git rev-parse HEAD)" "built $$(date -u +%Y-%m-%dT%H:%MZ)" > build/release/VERSION.txt
	$(ZIP) -j -X -q build/release/$(NAME)-$(VERSION).zip 1541-diagnostic.crt build/1541-diagnostic.bin build/1541-diagnostic-a000.bin build/1541-diagnostic-e000.bin README.md LICENSE build/release/VERSION.txt
	cd build/release && sha256sum *.zip > SHA256SUMS
	@ls -l build/release

publish: ## tag TAG=vX.Y.Z[-rcN], push it, and attach build/release/ to a GitHub release (gh)
	@test -n "$(TAG)" || { echo "publish: TAG=vX.Y.Z[-rcN] needed"; exit 1; }
	@git diff --quiet HEAD -- || { echo "publish: uncommitted changes - commit first"; exit 1; }
	@git rev-parse -q --verify "refs/tags/$(TAG)" >/dev/null && { echo "publish: tag $(TAG) exists"; exit 1; } || true
	@$(NOTES) | grep -q '[^[:space:]]' || { echo "publish: CHANGELOG.md has no '## $(TAG)' section with text in it"; exit 1; }
	$(if $(DRY),@echo "would: git tag $(TAG); make release; git push origin $(TAG); gh release create $(TAG) build/release/*.zip build/release/SHA256SUMS --title $(TAG) --notes-file <the '## $(TAG)' section of CHANGELOG.md> $(if $(findstring -,$(TAG)),--prerelease)"; echo "---- release notes ----"; $(NOTES),\
	  git tag $(TAG) && $(MAKE) release && $(NOTES) > build/release/NOTES.md && git push origin $(TAG) && \
	  gh release create $(TAG) build/release/*.zip build/release/SHA256SUMS --title $(TAG) --notes-file build/release/NOTES.md $(if $(findstring -,$(TAG)),--prerelease))

.PHONY: all clean test vice-test release publish
