#!/bin/bash
# Run the diagnostic cartridge in VICE (opens the normal VICE window).
#   ./run.sh [drive] [vice options...]
#   drive: 1541 (default) | 1542 (1541-II) | 1570 | 1571
# Builds 1541-diagnostic.crt first if needed. Uses true-drive emulation with the real ROM
# images in DRIVES/. A persistent writable D64 is attached to unit 8 unless
# another image is supplied with -8.
cd "$(dirname "$0")" || exit 1
TYPE=${1:-1541}; [ $# -gt 0 ] && shift
case $TYPE in
  1541) ROMOPT=(-dos1541 DRIVES/dos1541-325302-01+901229-05.bin);;
  1542) ROMOPT=(-dos1541II DRIVES/dos1541ii-251968-03.bin);;
  1570) ROMOPT=(-dos1570 DRIVES/dos1570-315090-01.bin);;
  1571) ROMOPT=(-dos1571 DRIVES/dos1571-310654-05.bin);;
  *) echo "usage: $0 [1541|1542|1570|1571] [x64sc options]"; exit 2;;
esac
make -s 1541-diagnostic.crt || exit 1

custom_disk=0
for option in "$@"; do
  if [ "$option" = "-8" ]; then custom_disk=1; break; fi
done
disk_options=()
if [ "$custom_disk" -eq 0 ]; then
  disk="$PWD/diagnostic-test.d64"
  if [ ! -e "$disk" ]; then
    tmp=$(mktemp "$PWD/.diagnostic-disk.XXXXXX") || exit 1
    seed="$tmp.seed"
    trap 'rm -f -- "$tmp" "$seed"' EXIT
    # A tiny BASIC program makes the initial directory nonempty.
    if ! printf '\001\010\007\010\012\000\200\000\000\000' > "$seed" ||
       ! c1541 -format 'DIAGNOSTIC,DI' d64 "$tmp" ||
       ! c1541 -attach "$tmp" -write "$seed" HELLO; then
      echo "Could not create the diagnostic disk image." >&2
      exit 1
    fi
    if ! ln -- "$tmp" "$disk" 2>/dev/null && [ ! -f "$disk" ]; then
      echo "Could not install the diagnostic disk image: $disk" >&2
      exit 1
    fi
    rm -f -- "$tmp" "$seed" || exit 1
    trap - EXIT
  fi
  if [ ! -f "$disk" ] || [ ! -w "$disk" ]; then
    echo "Diagnostic disk image is not a writable file: $disk" >&2
    exit 1
  fi
  echo "Unit 8 writable disk: $disk"
  disk_options=(-8 "$disk")
fi

exec x64sc -drive8type "$TYPE" -drive8truedrive "${ROMOPT[@]}" \
  -cartcrt 1541-diagnostic.crt -attach8rw "${disk_options[@]}" "$@"
