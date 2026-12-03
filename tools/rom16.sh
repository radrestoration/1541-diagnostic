#!/bin/sh
# Assemble and link the 16 KB ROM build into build/rom/. Called by "make rom16" with
# CA65 and LD65 set and the cartridge's object list as arguments.
set -e
R=build/rom
mkdir -p $R
objs=
for o in "$@"; do
    name=$(basename "$o" .o)
    flags=
    case $name in
        reverse-ui) src=reverse ;;
        speed-ui) src=speed ;;
        rpm_math_cart) src=rpm_math; flags="-D RPM_OVERLAY=1" ;;
        *) src=$name ;;
    esac
    $CA65 -I . -D ROM16 $flags -o $R/$name.o src/$src.s
    objs="$objs $R/$name.o"
done
# the cartridge's memory map, with its output files here and the loader first
sed -e "s#\"build/#\"$R/#g" -e 's/^\(    HEADER: .*\)$/\1\n    LOADER:   load = ROM,     type = ro, optional = yes;/' cart.cfg > $R/cart.cfg
$LD65 -C $R/cart.cfg -m $R/diag.map -Ln $R/diag.lbl -o $R/diag.bin $objs
$CA65 -I src/rom -o $R/boot16.o src/rom/boot16.s
$LD65 -C rom16-boot.cfg -o $R/boot16.bin $R/boot16.o
cat build/ramtest_a.bin build/ramtest_b.bin > $R/ramtests.bin
python3 tools/mkrom16.py $R/boot16.bin $R/diag.bin $R/diag.map $R/overlay.bin \
    $R/fileoverlay.bin $R/speedoverlay.bin $R/ramtests.bin build/1541-diagnostic.bin
