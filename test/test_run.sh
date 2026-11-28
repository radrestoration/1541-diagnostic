#!/bin/bash
# Exercise the launcher with a fake VICE executable, not an emulator.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d "$root/build/launcher-test.XXXXXX")
cleanup() {
    rm -f -- "$tmp/run.sh" "$tmp/make" "$tmp/x64sc" "$tmp/args" \
        "$tmp/output" "$tmp/diagnostic-test.d64" "$tmp/custom disk.d64" \
        "$tmp/write.prg"
    rmdir "$tmp"
}
trap cleanup EXIT
cp "$root/run.sh" "$tmp/run.sh"
printf '#!/bin/sh\nexit 0\n' > "$tmp/make"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "$ARGS_FILE"\n' > "$tmp/x64sc"
chmod +x "$tmp/make" "$tmp/x64sc"
export PATH="$tmp:$PATH" ARGS_FILE="$tmp/args"

"$tmp/run.sh" 1541 > "$tmp/output"
disk="$tmp/diagnostic-test.d64"
test -f "$disk"
grep -Fx -- '-attach8rw' "$tmp/args"
grep -Fx -- '-8' "$tmp/args"
grep -Fx -- "$disk" "$tmp/args"
grep -Fx -- '-drive8truedrive' "$tmp/args"
c1541 -attach "$disk" -list > "$tmp/output"
grep -qi '"HELLO".*PRG' "$tmp/output"

printf '\001\010\007\010\012\000\200\000\000\000' > "$tmp/write.prg"
c1541 -attach "$disk" -write "$tmp/write.prg" SAVED > "$tmp/output"
before=$(sha256sum "$disk")
"$tmp/run.sh" 1571 -drive8rpm 29500 > "$tmp/output"
test "$before" = "$(sha256sum "$disk")"
grep -Fx -- '-dos1571' "$tmp/args"
grep -Fx -- '29500' "$tmp/args"
c1541 -attach "$disk" -list > "$tmp/output"
grep -qi '"SAVED".*PRG' "$tmp/output"

touch "$tmp/custom disk.d64"
"$tmp/run.sh" 1541 -8 "$tmp/custom disk.d64" -attach8ro > "$tmp/output"
test "$before" = "$(sha256sum "$disk")"
grep -Fx -- "$tmp/custom disk.d64" "$tmp/args"
grep -Fx -- '-attach8ro' "$tmp/args"
if grep -Fx -- "$disk" "$tmp/args"; then
    echo "Custom image did not override default" >&2
    exit 1
fi
echo "PASS launcher creates, preserves and attaches a writable disk; custom image override"
