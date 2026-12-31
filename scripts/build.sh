#!/bin/sh
# Compiles the programs MisihiNano and MisihiServe, and the modules Picture, Upload, Album and Report.
# Usage: scripts/build.sh [x86_64] [aarch64]     without a name: both processors
# build/modules/Picture is a folder that Misihi.Pool takes. Album is for the tests of stubs.
# FPC_A64 is the directory of a cross compiler for aarch64-linux.
set -e
cd "$(dirname "$0")/.."
mkdir -p build/host
fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -Fushared -FUbuild/host -FEbuild MisihiNano.dpr
fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -Fushared -FUbuild/host -FEbuild host/MisihiServe.dpr
[ $# -gt 0 ] || set -- x86_64 aarch64
CPUS=$*

# Usage: module <source> <file with its settings> [<option of the compiler> ...]
module() {
  SOURCE=$1
  NAME=$(basename "$SOURCE" .dpr)
  FOLDER=build/modules/$NAME
  mkdir -p "$FOLDER"
  cp "$2" "$FOLDER/module.json"
  shift 2
  for CPU in $CPUS; do
    OUT=build/$CPU
    mkdir -p "$OUT"
    case $CPU in
      x86_64)
        as --64 -o "$OUT/boot_x86_64.o" src/boot_x86_64.S
        fpc -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fushared -Fisrc "-FU$OUT" "-FE$OUT" "$@" "$SOURCE"
        cp "$OUT/$NAME" "$FOLDER/$NAME"
        ;;
      aarch64)
        aarch64-linux-gnu-as -o "$OUT/boot_aarch64.o" src/boot_aarch64.S
        LIB=${FPC_A64:-/opt/fpc-a64}/lib/fpc/3.2.4
        "$LIB/ppcrossa64" -n -Tlinux -XPaarch64-linux-gnu- "-Fu$LIB/units/aarch64-linux/*" \
          -O2 -XX -Xs -vew "-Fo$OUT" -Fusrc -Fushared -Fisrc "-FU$OUT" "-FE$OUT" "$@" "$SOURCE"
        build/MisihiNano image "$OUT/$NAME" "$OUT/$NAME.img"
        cp "$OUT/$NAME.img" "$FOLDER/$NAME.img"
        ;;
      *) echo "Unknown processor: $CPU" >&2; exit 2 ;;
    esac
  done
}

module modules/Picture.dpr modules/Picture.json
module modules/Upload.dpr modules/Upload.json
build/MisihiNano stub tests/Album/AlbumApi.pas
module tests/Album/Album.dpr tests/Album/module.json -Mdelphi -Fcutf8 -vm4104,4105,5024 -Futests/Album
build/MisihiNano stub examples/Report/ReportApi.pas
build/MisihiNano stub examples/Report/OrdersHostApi.pas
module examples/Report/Report.dpr examples/Report/module.json -Mdelphi -Fcutf8 -vm4104,4105,5024 -Fuexamples/Report
# The example with its application and its server: build/example/ReportDemo
mkdir -p build/example/units build/example/misihi
rm -rf build/example/misihi/report
cp -R build/modules/Report build/example/misihi/report
echo '{"version": 1, "modules": {"report": {}}}' > build/example/misihi/modules.json
for PROGRAM in ReportDemo OrdersServer; do
  fpc -Mdelphi -Fcutf8 -O2 -gl -vew -vm4104,4105,5024 -Fuhost -Fushared -Fuexamples/Report \
    -FUbuild/example/units -FEbuild/example "examples/Report/$PROGRAM.dpr"
done
