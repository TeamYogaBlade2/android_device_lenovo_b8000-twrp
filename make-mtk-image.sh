#!/bin/bash
# Repack a standard AOSP recovery.img into the format this device's lk expects.
#
# The stock image (verified against a recovery.img extracted from Lenovo's
# official flash package) is a normal Android boot image, but BOTH payloads
# carry MTK's 512-byte mkimage header:
#
#   ANDROID! header          kernel 0x10008000, ramdisk 0x11000000,
#                            tags 0x10000100, pagesize 2048
#   kernel  section  [MTK hdr magic 0x58881688, size, "KERNEL"  ][ zImage ]
#   ramdisk section  [MTK hdr magic 0x58881688, size, "RECOVERY"][ cpio.gz ]
#
# Why the wrap is required: the kernel side cannot absorb it
# (init/initramfs.c is unmodified 3.4 and rejects the header as
# "junk in compressed archive"), so lk must be the one stripping it, and lk
# therefore expects to find it.
#
# The ANDROID! header's load addresses are the AOSP defaults, not the MTK
# values from ubconfigs.h. They cannot be real DRAM addresses (this kernel's
# zreladdr is 0x80008000, i.e. DRAM at 0x80000000), so lk ignores them and
# uses its own compile-time constants. Matching the stock image is therefore
# both safe and zero-risk.
#
# Usage:
#   make-mtk-image.sh <zImage> <ramdisk-recovery.img> <out.img>

set -e

REPO_ROOT=$(cd "$(dirname "$0")" && pwd)

KERNEL=${1:?usage: $0 <zImage> <ramdisk-recovery.img> <out.img>}
RAMDISK=${2:?usage: $0 <zImage> <ramdisk-recovery.img> <out.img>}
OUT=${3:?usage: $0 <zImage> <ramdisk-recovery.img> <out.img>}

# MTK 的 mkimage 头里有个名字，lk 靠它区分 boot 和 recovery：
#   boot 分区    -> ramdisk 头必须是 "ROOTFS"
#   recovery 分区 -> ramdisk 头必须是 "RECOVERY"
# 默认 RECOVERY（recovery 镜像），打 boot 镜像时用 RAMDISK_NAME=ROOTFS。
RAMDISK_NAME=${RAMDISK_NAME:-RECOVERY}

MKIMAGE=${MTK_MKIMAGE:-$REPO_ROOT/tools/mkimage}
MKBOOTIMG=${MKBOOTIMG:-${TWRP_TREE:-$(cd "$REPO_ROOT/.." && pwd)/twrp-4.4}/out/host/linux-x86/bin/mkbootimg}

[ -x "$MKIMAGE" ]  || { echo "ERROR: mkimage not found at $MKIMAGE" >&2; exit 1; }
[ -x "$MKBOOTIMG" ] || { echo "ERROR: mkbootimg not found at $MKBOOTIMG" >&2
                         echo "       set MKBOOTIMG=/path/to/mkbootimg" >&2; exit 1; }
[ -f "$KERNEL" ]   || { echo "ERROR: no kernel at $KERNEL" >&2; exit 1; }
[ -f "$RAMDISK" ]  || { echo "ERROR: no ramdisk at $RAMDISK" >&2; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "--- wrapping kernel and ramdisk"
"$MKIMAGE" "$KERNEL"  KERNEL   > "$TMP/kernel.mtk"
"$MKIMAGE" "$RAMDISK" "$RAMDISK_NAME" > "$TMP/ramdisk.mtk"

echo "--- mkbootimg"
# base 0x10000000 + kernel_offset 0x8000 = 0x10008000, exactly as stock.
"$MKBOOTIMG" \
    --kernel "$TMP/kernel.mtk" \
    --ramdisk "$TMP/ramdisk.mtk" \
    --base 0x10000000 \
    --kernel_offset 0x00008000 \
    --ramdisk_offset 0x01000000 \
    --tags_offset 0x00000100 \
    --pagesize 2048 \
    --output "$OUT"

echo "--- verifying"
python3 - "$OUT" "$RAMDISK_NAME" <<'PY'
import struct, sys

path = sys.argv[1]
d = open(path, "rb").read()
(magic, ks, ka, rs, ra, ss, sa, tags, ps) = struct.unpack_from("<8sIIIIIIII", d, 0)

print("image    : %s (%d bytes)" % (path, len(d)))
print("magic    : %s" % magic.decode(errors="replace"))
print("kernel   : 0x%08x  %d bytes" % (ka, ks))
print("ramdisk  : 0x%08x  %d bytes" % (ra, rs))
print("tags     : 0x%08x  pagesize %d" % (tags, ps))

koff = ps
roff = ps + ((ks + ps - 1) // ps) * ps

def check(off, size, label, expect_name):
    m, sz = struct.unpack_from("<II", d, off)
    name = d[off + 8:off + 40].split(b"\0")[0].decode(errors="replace")
    ok = (m == 0x58881688 and sz == size - 512 and name == expect_name)
    print("  %-8s MTK header: magic 0x%08x size %d name %r -> %s"
          % (label, m, sz, name, "OK" if ok else "MISMATCH"))
    return ok

ok = check(koff, ks, "kernel", "KERNEL")
ok = check(roff, rs, "ramdisk", sys.argv[2]) and ok

# The payload after the header must be intact.
kgz = d[koff + 512:koff + 514]
rstart = d[roff + 512:roff + 514]
print("  kernel  payload starts %s" % kgz.hex())
print("  ramdisk payload starts %s (gzip magic: %s)"
      % (rstart.hex(), rstart == b"\x1f\x8b"))

LIMIT = 6291456
print("size     : %d / %d bytes (slack %d)" % (len(d), LIMIT, LIMIT - len(d)))
if len(d) > LIMIT:
    sys.exit("ERROR: image exceeds the recovery partition")
sys.exit(0 if ok else 1)
PY
