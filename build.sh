#!/bin/sh
# build.sh [x86_64|aarch64]: makes build/<cpu>/Picture
set -e
cd "$(dirname "$0")"
CPU=${1:-x86_64}
OUT=build/$CPU
mkdir -p "$OUT"
if [ "$CPU" = x86_64 ]; then
  as --64 -o "$OUT/boot_x86_64.o" src/boot_x86_64.S
  fpc -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fisrc "-FU$OUT" "-FE$OUT" modules/Picture.dpr
else
  aarch64-linux-gnu-as -o "$OUT/boot_aarch64.o" src/boot_aarch64.S
  U=${FPC_A64:-/opt/fpc-a64}/lib/fpc/3.2.4
  "$U/ppcrossa64" -n -Tlinux -XPaarch64-linux-gnu- "-Fu$U/units/aarch64-linux/*" \
    -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fisrc "-FU$OUT" "-FE$OUT" modules/Picture.dpr
  python3 host/image.py "$OUT/Picture" "$OUT/Picture.img"
fi
