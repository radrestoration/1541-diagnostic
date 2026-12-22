# Drive diagnostic cartridge.
#   make             build 1541-diagnostic.crt (EasyFlash CRT) in build/
#   make test        host tests on the 6502 simulator (no emulator needed)
#   make vice-test   headless VICE 1541 integration run (needs x64sc and c1541)
#   make clean       remove build/ and 1541-diagnostic.crt
#   make release     versioned zip + SHA256SUMS -> build/release/ (committed tree only)
#   make publish TAG=v0.1.0   tag, push the tag, GitHub release (gh); DRY=1 previews;  make check-release: the mechanical checklist
# Needs cc65 (CC65_HOME in tools.cfg, or ca65 / ld65 on PATH), python3 and VICE'"'"'s cartconv.
-include tools.cfg
tilde = $(patsubst ~%,$(HOME)%,$(1))
ifneq ($(strip $(CC65_HOME)),)
CC65_HOME := $(call tilde,$(CC65_HOME))
export CC65_HOME
CA65 := $(CC65_HOME)/bin/ca65
LD65 := $(CC65_HOME)/bin/ld65
endif
CA65 ?= ca65
LD65 ?= ld65
RAD_TOOLS ?= $(firstword $(wildcard ../tools/rad-tools ../../tools/rad-tools ../../../tools/rad-tools ../rad-tools))
override RAD_TOOLS := $(call tilde,$(RAD_TOOLS))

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

# Keep the payload binaries: the host tests read them back (make would otherwise
# delete them as intermediate files once the objects are built).
.SECONDARY: $(PAYLOADS:%=build/%.bin)

build/%.o: src/%.s inc/hw.inc inc/drive.inc inc/print.inc src/refs.inc $(PAYLOADS:%=build/%.bin)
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

# 16 KB ROM build (One ROM): the whole program, packed (rad-tools pack/lzrep.py).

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

# --- Releases: rad-tools release.mk (make release, make publish TAG=vX.Y.Z, make check-release) ---
# The zip holds the CRT, the three 16 KB ROM images, README and licence; release.mk names it with the version, adds VERSION.txt and SHA256SUMS.
RELEASE_ZIP := build/1541-diagnostic.zip
release-zip:
	@mkdir -p build
	zip -j -X -q $(RELEASE_ZIP) 1541-diagnostic.crt build/1541-diagnostic.bin build/1541-diagnostic-a000.bin build/1541-diagnostic-e000.bin README.md LICENSE
RELEASE_NAME      := 1541-diagnostic
RELEASE_ZIPS       = $(RELEASE_ZIP)
RELEASE_BUILD_CMD  = $(MAKE) clean && $(MAKE) rom16 && $(MAKE) release-zip
-include $(RAD_TOOLS)/mk/port.mk
ifndef RAD_PORT_MK
release publish check-release:
	@echo "$@: needs rad-tools (RAD_TOOLS=/path/to/rad-tools in tools.cfg, or a tools/rad-tools folder beside the ports)" >&2; exit 1
endif

.PHONY: all clean test vice-test release-zip release publish check-release
