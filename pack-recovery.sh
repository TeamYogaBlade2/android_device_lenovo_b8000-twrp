#!/bin/bash
# Pack a TWRP recovery image for the Lenovo Yoga Tablet 10 (B8000F).
#
# The image is written ONLY into the 6 MB raw `recovery` partition at eMMC
# byte offset 0x2d80000. The `boot` partition is never touched.
#
# Why raw dd and not `fastboot flash`:
#   * bootimg/recovery are MTK raw partitions with partition_idx == 0, so
#     there is no /dev/block/mmcblk0pN for them.
#   * This 3.4 kernel has no mmcblk0boot0 node; MTK switches
#     EXT_CSD[179] BOOT_PARTITION_ENABLE by ioctl instead.
#   * The kernel's own dumchar driver reaches these partitions by opening
#     /dev/block/mmcblk0 and seeking to:
#         PartInfo[i].start_address - MBR_START_ADDR
#     with MBR_START_ADDR = 6144*KB = 0x600000.
#     So the usable offsets are:
#         bootimg  : 0x2780000 - 0x600000 = 0x2180000
#         recovery : 0x2d80000 - 0x600000 = 0x2d20000
#
# Usage:
#   ./pack-recovery.sh <recovery-mtk.img> [--flash]
#
#   <recovery-mtk.img>  produced by twrp/build-recovery.sh. Note that the
#                       intermediate plain recovery.img is NOT flashable:
#                       lk expects MTK 512-byte headers on both payloads.
#   --flash             push it to the device and dd it into place
#                       (requires adb and a booted device or TWRP)
#
# Without --flash the script only validates the image and prints the exact
# commands, so nothing happens to the device by accident.

set -e

cd "$(dirname "$0")"

IMG="${1:-}"
if [ -z "$IMG" ] || [ ! -f "$IMG" ]; then
    echo "Usage: $0 <recovery-mtk.img> [--flash]" >&2
    exit 1
fi
DO_FLASH=no
[ "${2:-}" = "--flash" ] && DO_FLASH=yes

BLOCK=/dev/block/mmcblk0
RECOVERY_OFFSET=$((0x2d20000))   # 0x2d80000 - MBR_START_ADDR(0x600000)
PARTITION_SIZE=6291456           # 6 MB, from partition_define.c

# --- sanity checks -------------------------------------------------------
IMG_SIZE=$(stat -c %s "$IMG")
if [ "$IMG_SIZE" -gt "$PARTITION_SIZE" ]; then
    echo "ERROR: $IMG is $IMG_SIZE bytes but the recovery partition is only" >&2
    echo "       $PARTITION_SIZE bytes. Trim the TWRP build (theme/fonts) first." >&2
    exit 1
fi

echo "recovery image : $IMG ($IMG_SIZE bytes, limit $PARTITION_SIZE)"
echo "target         : $BLOCK @ byte offset 0x$(printf %x "$RECOVERY_OFFSET")"

# --- verify it is an Android boot image ----------------------------------
# mkbootimg writes magic "ANDROID!" at offset 0 (41 4e 44 52 4f 49 44 21).
# Read via od so NUL bytes in a foreign image cannot trip up command
# substitution.
MAGIC_HEX=$(od -An -tx1 -N8 "$IMG" | tr -d ' \n')
if [ "$MAGIC_HEX" != "414e44524f494421" ]; then
    echo "ERROR: magic at offset 0 is 0x$MAGIC_HEX, expected 0x414e44524f494421" >&2
    echo "       ('ANDROID!'). Refusing to write a non-boot-image." >&2
    echo "       MTK download-agent images start with 0x88168858 and must not" >&2
    echo "       be dd'd into the recovery partition." >&2
    exit 1
fi

# --- verify the MTK payload headers --------------------------------------
# The stock image carries a 512-byte mkimage header on BOTH payloads, and lk
# is believed to strip it; see twrp/README.md section 6.1. A plain AOSP
# image would then be corrupted, so warn rather than flash silently.
MTK_INFO=$(python3 - "$IMG" <<'PYEOF'
import struct
import sys

d = open(sys.argv[1], "rb").read()
try:
    _, ks, _, rs, _, _, _, _, ps = struct.unpack_from("<8sIIIIIIII", d, 0)
except struct.error:
    print("skip")
    raise SystemExit

koff = ps
roff = ps + ((ks + ps - 1) // ps) * ps

if roff + 512 > len(d):
    print("skip")
    raise SystemExit

kmagic = struct.unpack_from("<I", d, koff)[0]
rmagic = struct.unpack_from("<I", d, roff)[0]


def name(off):
    return d[off + 8:off + 40].split(b"\0")[0].decode(errors="replace")


if kmagic == 0x58881688 and rmagic == 0x58881688:
    print("ok %s+%s" % (name(koff), name(roff)))
else:
    print("missing")
PYEOF
)

case "$MTK_INFO" in
    ok*)
        echo "MTK payloads   : $(echo "$MTK_INFO" | cut -d' ' -f2-)"
        ;;
    *)
        echo "WARNING: kernel and ramdisk do not both carry the MTK 512-byte" >&2
        echo "         header. The stock image does, and lk is believed to strip" >&2
        echo "         it, so this image may not boot." >&2
        echo "         Repack with twrp/make-mtk-image.sh." >&2
        ;;
esac

# --- the actual write ----------------------------------------------------
if [ "$DO_FLASH" = "yes" ]; then
    echo "--- flashing ---"
    adb push "$IMG" /sdcard/twrp-recovery.img
    adb shell "dd if=/sdcard/twrp-recovery.img of=$BLOCK \
        bs=512 seek=$((RECOVERY_OFFSET / 512)) conv=notrunc"
    adb shell "rm -f /sdcard/twrp-recovery.img"
    echo "--- done. reboot into recovery to test ---"
else
    cat <<EOF

Dry run only. To flash manually:

    adb push $IMG /sdcard/twrp-recovery.img
    adb shell "dd if=/sdcard/twrp-recovery.img of=$BLOCK \\
        bs=512 seek=$((RECOVERY_OFFSET / 512)) conv=notrunc"
    adb shell "rm -f /sdcard/twrp-recovery.img"

The boot partition (offset 0x2180000) is NOT written by this script.

EOF
fi
