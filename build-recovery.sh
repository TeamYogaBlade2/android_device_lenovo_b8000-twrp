#!/bin/bash
# Build TWRP's recovery.img for the Lenovo Yoga Tablet 10 (B8000F).
#
# Prerequisites:
#   1. ./build-twrp.sh b8000f        (kernel with TWRP config + size trims)
#   2. a synced TWRP 4.4 tree, by default /home/aa/source/twrp-4.4
#      (see twrp/README.md section 6.2)
#
# This script is the single entry point: it installs the device tree, the
# prebuilt kernel, and the host-tool shims the 2013-era build system needs on
# a modern Linux box, then runs `make recoveryimage`.
#
# Usage:
#   ./twrp/build-recovery.sh [--tree DIR] [--kernel IMG] [--jobs N]

set -e

cd "$(dirname "$0")/.."
REPO_ROOT=$(pwd)
SRC=$REPO_ROOT/twrp

TREE=/home/aa/source/twrp-4.4
KERNEL=$REPO_ROOT/kernel/arch/arm/boot/zImage
JOBS=$(nproc)

while [ $# -gt 0 ]; do
    case "$1" in
        --tree)   TREE=$2; shift 2 ;;
        --kernel) KERNEL=$2; shift 2 ;;
        --jobs)   JOBS=$2; shift 2 ;;
        -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

# --- sanity ---------------------------------------------------------------
[ -d "$TREE/build/core" ] || {
    echo "ERROR: no Android build tree at $TREE" >&2
    echo "       sync it first, see twrp/README.md section 6.2" >&2
    exit 1
}
[ -f "$KERNEL" ] || {
    echo "ERROR: kernel image not found: $KERNEL" >&2
    echo "       run ./build-twrp.sh b8000f first" >&2
    exit 1
}

echo "repo root : $REPO_ROOT"
echo "build tree: $TREE"
echo "kernel    : $KERNEL ($(stat -c %s "$KERNEL") bytes)"
echo "jobs      : $JOBS"

# --- 1. device tree -------------------------------------------------------
DEST=$TREE/device/lenovo/b8000
echo "--- installing device tree -> $DEST"
mkdir -p "$TREE/device/lenovo"
rm -rf "$DEST"
cp -a "$SRC/device/lenovo/b8000" "$DEST"
mkdir -p "$DEST/prebuilt"
cp -f "$KERNEL" "$DEST/prebuilt/zImage"

# --- 2. host tool shims ---------------------------------------------------
# build/core/config.mk insists on a JDK's tools.jar and main.mk parses
# `java -version`; build/core/Makefile runs `java -jar dumpkey.jar` to build
# res/keys. Installing a real JDK needs root, and the only Java work in a
# recovery-only build is dumpkey, so the shims reimplement it in Python.
JDK=$TREE/.host-jdk-stub
echo "--- installing host tool shims -> $JDK"
rm -rf "$JDK"
mkdir -p "$JDK/bin"
cp "$SRC"/host-stubs/java "$SRC"/host-stubs/javac "$SRC"/host-stubs/jar "$JDK/bin/"
cp "$SRC"/host-stubs/dumpkey.py "$JDK/"
chmod +x "$JDK"/bin/*
mkdir -p "$JDK/lib"
: > "$JDK/lib/tools.jar"

# --- 3. vendor/omni sepolicy stub ----------------------------------------
# build/core/config.mk hard-includes this file whenever CUSTOM_BUILD is set,
# and envsetup.sh sets CUSTOM_BUILD for any product named omni_*. We do not
# sync vendor/omni (1.7 GB, unused by a recovery-only build).
if [ ! -f "$TREE/vendor/omni/sepolicy/sepolicy.mk" ]; then
    echo "--- creating vendor/omni/sepolicy/sepolicy.mk stub"
    mkdir -p "$TREE/vendor/omni/sepolicy"
    cat > "$TREE/vendor/omni/sepolicy/sepolicy.mk" <<'EOF'
# Stub for build/core/config.mk's CUSTOM_BUILD hook; see twrp/README.md.
EOF
fi

# --- 4. -fcommon for the host tools --------------------------------------
# GCC 10+ defaults to -fno-common, which turns tentative definitions in old
# headers into multiple-definition link errors (checkpolicy is one).
HOSTMK=$TREE/build/core/combo/HOST_linux-x86.mk
if ! grep -q -- '-fcommon' "$HOSTMK"; then
    echo "--- adding -fcommon to HOST_linux-x86.mk"
    python3 - "$HOSTMK" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
needle = "HOST_GLOBAL_CFLAGS += -fPIC \\"
add = ("# Added for this port: GCC 10+ defaults to -fno-common.\n"
       "HOST_GLOBAL_CFLAGS += -fcommon\n")
i = s.index(needle)
open(p, "w").write(s[:i] + add + s[i:])
PY
fi

# --- 5. build ------------------------------------------------------------
cd "$TREE"
export LC_ALL=C
export ANDROID_JAVA_HOME=$JDK
export PATH=$JDK/bin:$PATH
# AOSP 4.4 builds host tools as -m32 by default; this box has no 32-bit
# libc, and HOST_linux-x86.mk honours BUILD_HOST_64bit.
export BUILD_HOST_64bit=1

source build/envsetup.sh >/dev/null
lunch omni_b8000-eng

make -j"$JOBS" recoveryimage

OUT=$TREE/out/target/product/b8000/recovery.img
[ -f "$OUT" ] || { echo "ERROR: build finished but $OUT is missing" >&2; exit 1; }

SIZE=$(stat -c %s "$OUT")
LIMIT=6291456
python3 - "$OUT" "$SIZE" "$LIMIT" <<'PY'
import struct, sys
path, size, limit = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
d = open(path, "rb").read()
magic, ks, ka, rs, ra, _, _, tags, ps = struct.unpack_from("<8sIIIIIIII", d, 0)
print()
print("**** recovery.img: %s ****" % path)
print("     magic   %s" % magic.decode(errors="replace"))
print("     kernel  0x%08x  %d bytes" % (ka, ks))
print("     ramdisk 0x%08x  %d bytes" % (ra, rs))
print("     tags    0x%08x" % tags)
print("     size    %d / %d bytes  (slack %d)" % (size, limit, limit - size))
if size > limit:
    print("     ERROR: does not fit the recovery partition")
    sys.exit(1)
PY

echo
echo "**** next: ./twrp/pack-recovery.sh $OUT   (dry run, then --flash) ****"
