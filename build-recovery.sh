#!/bin/bash
# Build TWRP's recovery.img for the Lenovo Yoga Tablet 10 (B8000F).
#
# Prerequisites:
#   1. ./build-twrp.sh b8000f        (kernel with devtmpfs/configfs enabled)
#   2. a synced TWRP 4.4 tree, by default /home/aa/source/twrp-4.4
#      (see twrp/README.md section 6.2)
#
# The device tree is copied into the build tree on every run, so this repo
# stays the single source of truth.
#
# Usage:
#   ./twrp/build-recovery.sh [--tree DIR] [--kernel IMG] [--jobs N]

set -e

cd "$(dirname "$0")/.."
REPO_ROOT=$(pwd)

TREE=/home/aa/source/twrp-4.4
KERNEL=$REPO_ROOT/kernel/arch/arm/boot/zImage
JOBS=$(nproc)

while [ $# -gt 0 ]; do
    case "$1" in
        --tree)   TREE=$2; shift 2 ;;
        --kernel) KERNEL=$2; shift 2 ;;
        --jobs)   JOBS=$2; shift 2 ;;
        -h|--help)
            sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

# --- sanity ---------------------------------------------------------------
if [ ! -d "$TREE/build/core" ]; then
    echo "ERROR: no Android build tree at $TREE" >&2
    echo "       sync it first, see twrp/README.md section 6.2" >&2
    exit 1
fi
if [ ! -f "$KERNEL" ]; then
    echo "ERROR: kernel image not found: $KERNEL" >&2
    echo "       run ./build-twrp.sh b8000f first" >&2
    exit 1
fi
if ! grep -q 'ANDROID!' <(head -c 8 "$KERNEL" | od -An -c) 2>/dev/null; then
    : # zImage has no ANDROID! magic; that is expected and fine
fi

echo "repo root : $REPO_ROOT"
echo "build tree: $TREE"
echo "kernel    : $KERNEL ($(stat -c %s "$KERNEL") bytes)"
echo "jobs      : $JOBS"

# --- install the device tree ---------------------------------------------
DEST=$TREE/device/lenovo/b8000f
echo "--- installing device tree -> $DEST"
mkdir -p "$TREE/device/lenovo"
rm -rf "$DEST"
cp -a "$REPO_ROOT/twrp/device/lenovo/b8000f" "$DEST"

# --- install the prebuilt kernel -----------------------------------------
mkdir -p "$DEST/prebuilt"
cp -f "$KERNEL" "$DEST/prebuilt/zImage"
echo "--- prebuilt kernel copied"

# --- build ----------------------------------------------------------------
cd "$TREE"
export LC_ALL=C
# AOSP 4.4 expects python2 on PATH for some host tools.
if command -v python2 >/dev/null 2>&1; then
    export PYTHON=python2
fi

# shellcheck disable=SC1091
source build/envsetup.sh >/dev/null
lunch omni_b8000-eng

# The 2013-era host code modern GCC rejects; relax warnings rather than
# patching dozens of files. Remove this if you want strict behaviour.
export HOST_CFLAGS_EXTRA="-Wno-error"
export TARGET_CFLAGS_EXTRA="-Wno-error"

make -j"$JOBS" recoveryimage

OUT=$TREE/out/target/product/b8000f/recovery.img
if [ ! -f "$OUT" ]; then
    echo "ERROR: build finished but $OUT is missing" >&2
    exit 1
fi

echo
echo "**** recovery.img: $OUT ($(stat -c %s "$OUT") bytes) ****"
echo "**** next: ./twrp/pack-recovery.sh $OUT  (dry run, then --flash) ****"
