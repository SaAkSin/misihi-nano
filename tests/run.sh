#!/bin/sh
# Compiles the modules and the tests, and runs them. It needs QEMU.
# ARTI_STUDIO is the folder of the sources of Arti Studio, when it is not next to this one.
set -e
cd "$(dirname "$0")/.."
ROOT=$PWD
STUDIO=${ARTI_STUDIO:-$ROOT/../arti-studio}
if [ ! -f "$STUDIO/scripts/fpc.sh" ]; then
  echo "Set ARTI_STUDIO to the sources of Arti Studio." >&2
  exit 2
fi
# MISIHI_CPUS=x86_64 leaves the other processor out.
scripts/build.sh $MISIHI_CPUS
OUT=$ROOT/build/tests
rm -rf "$OUT"
mkdir -p "$OUT/units"
cd "$STUDIO"
. scripts/fpc.sh
# Arti Studio has a copy of Misihi.Stubs in its own path. The first path counts.
FPCFLAGS="-Fu$ROOT/tools $FPCFLAGS"
compile -dVCL_HEADLESS -gl -Cr -Co -Fusrc/testing "-Fu$ROOT/host" "-Fu$ROOT/modules" \
  "-Fu$ROOT/shared" "-Fu$ROOT/src" "-Fu$ROOT/tests/Album" "-Fu$ROOT/examples/Report" \
  "-Fu$ROOT/tests/Unit" "-Fu$ROOT/tests/Feature" \
  "-FU$OUT/units" "-FE$OUT" "$ROOT/tests/MisihiNanoTests.dpr"
cd "$ROOT"
# The modules that the stubs in the tests call. The tests put them there.
MISIHI_MODULES="$OUT/deployed" "$OUT/MisihiNanoTests"
