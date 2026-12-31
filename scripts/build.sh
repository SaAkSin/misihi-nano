#!/bin/sh
# Compiles the programs MisihiNano and MisihiServe, and the modules Picture and Upload.
# Usage: scripts/build.sh [x86_64] [aarch64]     without a name: both processors
# build/modules/Picture is a folder that Misihi.Pool takes, and build/modules/Upload another one.
# FPC_A64 is the directory of a cross compiler for aarch64-linux.
set -e
cd "$(dirname "$0")/.."
mkdir -p build/host
fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -FUbuild/host -FEbuild MisihiNano.dpr
fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -FUbuild/host -FEbuild host/MisihiServe.dpr
[ $# -gt 0 ] || set -- x86_64 aarch64
for NAME in Picture Upload; do
  mkdir -p "build/modules/$NAME"
  cp "modules/$NAME.json" "build/modules/$NAME/module.json"
done
for CPU in "$@"; do
  OUT=build/$CPU
  mkdir -p "$OUT"
  case $CPU in
    x86_64)
      as --64 -o "$OUT/boot_x86_64.o" src/boot_x86_64.S
      for NAME in Picture Upload; do
        fpc -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fisrc "-FU$OUT" "-FE$OUT" "modules/$NAME.dpr"
        cp "$OUT/$NAME" "build/modules/$NAME/$NAME"
      done
      ;;
    aarch64)
      aarch64-linux-gnu-as -o "$OUT/boot_aarch64.o" src/boot_aarch64.S
      LIB=${FPC_A64:-/opt/fpc-a64}/lib/fpc/3.2.4
      for NAME in Picture Upload; do
        "$LIB/ppcrossa64" -n -Tlinux -XPaarch64-linux-gnu- "-Fu$LIB/units/aarch64-linux/*" \
          -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fisrc "-FU$OUT" "-FE$OUT" "modules/$NAME.dpr"
        build/MisihiNano image "$OUT/$NAME" "$OUT/$NAME.img"
        cp "$OUT/$NAME.img" "build/modules/$NAME/$NAME.img"
      done
      ;;
    *) echo "Unknown processor: $CPU" >&2; exit 2 ;;
  esac
done
