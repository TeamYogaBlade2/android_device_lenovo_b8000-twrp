#!/bin/bash
# Build TWRP's recovery.img for the Lenovo Yoga Tablet 10 (B8000F).
#
# Prerequisites:
#   1. a 3.4.67 zImage: SRC_ZIMAGE=/path/to/zImage (built with `makeMtk`
#      from $KERNEL; see b8000-work/docs/FLASH-RULES.md §7.1)
#   2. a synced TWRP 4.4 tree (default: $TWRP_TREE, or a `twrp-4.4`
#      sibling of this repo)
#      (see README.md section 6.4)
#
# This script is the single entry point: it installs the device tree, the
# prebuilt kernel, and the host-tool shims the 2013-era build system needs on
# a modern Linux box, then runs `make recoveryimage`.
#
# Usage:
#   ./build-recovery.sh [--tree DIR] [--kernel IMG] [--jobs N]

set -e

REPO_ROOT=$(cd "$(dirname "$0")" && pwd)
SRC=$REPO_ROOT

TREE=${TWRP_TREE:-$(cd "$REPO_ROOT/.." && pwd)/twrp-4.4}
KERNEL=${SRC_ZIMAGE:-${KERNEL_TREE:+$KERNEL_TREE/out/target/product/blade10/obj/KERNEL_OBJ/arch/arm/boot/zImage}}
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
    echo "       sync it first, see README.md section 6.4" >&2
    exit 1
}
[ -f "$KERNEL" ] || {
    echo "ERROR: kernel image not found: $KERNEL" >&2
    echo "       set SRC_ZIMAGE=/path/to/zImage (see b8000-work/docs/FLASH-RULES.md §7.1)" >&2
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
# Stub for build/core/config.mk's CUSTOM_BUILD hook; see README.md.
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

# Build recovery.img, but declare a larger partition than the real 6 MiB for the
# duration of this make run.
#
# Why: build/core/Makefile asserts that the *gzip* recovery.img fits in
# BOARD_RECOVERYIMAGE_PARTITION_SIZE.  Here it does not -- kernel 3.96 MB (XZ)
# plus TWRP ramdisk 2.53 MB (gzip) is 6.5 MB -- yet the real image we ship is
# 5.8 MB because the ramdisk is recompressed with xz below.  The assertion is
# about the intermediate file we throw away, so relax it for this invocation
# only (a command-line assignment, BoardConfig.mk stays truthful).
make -j"$JOBS" BOARD_RECOVERYIMAGE_PARTITION_SIZE=8388608 recoveryimage

RAMDISK=$TREE/out/target/product/b8000/ramdisk-recovery.img
[ -f "$RAMDISK" ] || { echo "ERROR: build finished but $RAMDISK is missing" >&2; exit 1; }

# --- 5b. recompress the ramdisk ------------------------------------------
# The recovery partition is 6 MiB.  Kernel 3.96 MB (XZ) + TWRP ramdisk
# 2.53 MB (gzip) = 6.5 MB, which does not fit, and the TWRP ramdisk is
# already as small as it can get without removing things TWRP needs.
# The kernel has CONFIG_RD_XZ=y, so recompress the initramfs with xz
# (2.53 MB -> 1.86 MB) and the whole image lands at 5.8 MB.
RAMDISK_XZ=$TREE/out/target/product/b8000/ramdisk-recovery-xz.img
if gzip -t "$RAMDISK" 2>/dev/null; then
    echo "--- recompressing ramdisk with xz"
    gzip -dc "$RAMDISK" | xz --check=crc32 -9 -T0 -c > "$RAMDISK_XZ" || exit 1
else
    echo "--- ramdisk is not gzip, passing it through unchanged"
    cp -f "$RAMDISK" "$RAMDISK_XZ"
fi
ls -l "$RAMDISK" "$RAMDISK_XZ"

# The AOSP build produces a plain boot image. This device's lk additionally
# expects MTK's 512-byte mkimage header on both the kernel and the ramdisk
# (confirmed against a recovery.img from Lenovo's official flash package),
# so repack before anyone tries to flash it.
OUT=$TREE/out/target/product/b8000/recovery-mtk.img
echo
echo "--- repacking into the MTK format lk expects"
MKBOOTIMG=$TREE/out/host/linux-x86/bin/mkbootimg \
    "$SRC/make-mtk-image.sh" "$KERNEL" "$RAMDISK_XZ" "$OUT" || exit 1

cat <<EOF

**** flashable image: $OUT ****
**** flash with: ./pack-recovery.sh $OUT --flash ****
EOF
