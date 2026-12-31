#!/bin/sh
# Compiles the programs MisihiNano and MisihiServe, and the module Picture.
# Usage: scripts/build.sh [x86_64] [aarch64]     without a name: both processors
# build/modules/Picture is the folder that Misihi.Pool takes.
# FPC_A64 is the directory of a cross compiler for aarch64-linux.
set -e
cd "$(dirname "$0")/.."
mkdir -p build/host
fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -FUbuild/host -FEbuild MisihiNano.dpr
fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -FUbuild/host -FEbuild host/MisihiServe.dpr
[ $# -gt 0 ] || set -- x86_64 aarch64
FOLDER=build/modules/Picture
mkdir -p "$FOLDER"
cp modules/Picture.json "$FOLDER/module.json"
for CPU in "$@"; do
  OUT=build/$CPU
  mkdir -p "$OUT"
  case $CPU in
    x86_64)
      as --64 -o "$OUT/boot_x86_64.o" src/boot_x86_64.S
      fpc -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fisrc "-FU$OUT" "-FE$OUT" modules/Picture.dpr
      cp "$OUT/Picture" "$FOLDER/Picture"
      ;;
    aarch64)
      aarch64-linux-gnu-as -o "$OUT/boot_aarch64.o" src/boot_aarch64.S
      LIB=${FPC_A64:-/opt/fpc-a64}/lib/fpc/3.2.4
      "$LIB/ppcrossa64" -n -Tlinux -XPaarch64-linux-gnu- "-Fu$LIB/units/aarch64-linux/*" \
        -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fisrc "-FU$OUT" "-FE$OUT" modules/Picture.dpr
      build/MisihiNano image "$OUT/Picture" "$OUT/Picture.img"
      cp "$OUT/Picture.img" "$FOLDER/Picture.img"
      ;;
    *) echo "Unknown processor: $CPU" >&2; exit 2 ;;
  esac
done
