#!/bin/bash
# Build a flashable TWRP recovery image that uses the *stock* kernel.
#
# Why the stock kernel
# --------------------
# The B8000F panel is a Himax HX8896-A01 and is driven as `cm_hx8896a01_dsi_vdo`
# by the 4.4 stock kernel, which uses MTK's KK "LCM auto detect" framework.
# Neither open-source drop (4.2.2 or 4.4) contains that driver, and the 4.2.2
# kernel uses the older JB static-LCM framework that cannot select it at all.
# A kernel we compile therefore cannot light this panel, so TWRP has to run on
# the stock kernel and the ramdisk has to be trimmed to fit instead.
#
# Usage:  ./build-stockkernel-twrp.sh [--flash]
#
# Output: out/twrp-stockkernel-b8000f.img

set -e

REPO=$(cd "$(dirname "$0")" && pwd)
TWRP=${TWRP_TREE:-$(cd "$REPO/.." && pwd)/twrp-4.4}
OUT=$REPO/out
# Which image to take the kernel from. stock_recovery.img is the factory
# package; rec.img is the recovery actually dumped from the device after
# several OTAs, whose kernel is 900 KB smaller (different compression) and
# therefore leaves far more room for the ramdisk.
SRC_IMG=${SRC_IMG:-${STOCK:-}}
# 内核来源二选一：SRC_ZIMAGE（自编译 zImage）或 SRC_IMG（含内核的 recovery 镜像，
# 例如原厂/设备 dump 的 recovery.img）。两者都没给就报错，不猜路径。
# SLIM=1 trims the ramdisk (needed only with the 4.2 MB factory kernel),
# SLIM=0 ships TWRP's ramdisk untouched.
SLIM=${SLIM:-0}
# 预编译 ramdisk：优先 SRC_RAMDISK（例如 backups/ 里的副本），
# 否则用 TWRP 树的构建产物（out/target/product/b8000/ramdisk-recovery.img）。
RAMDISK=${SRC_RAMDISK:-$TWRP/out/target/product/b8000/ramdisk-recovery.img}
MKIMAGE=${MTK_MKIMAGE:-$REPO/tools/mkimage}
# mkbootimg 随仓库带了一份（tools/），不依赖 TWRP 树。
MKBOOTIMG=${MKBOOTIMG:-$REPO/tools/mkbootimg}
IMG=${IMG:-$OUT/twrp-stockkernel-b8000f.img}

PART_LIMIT=6291456          # recovery: raw 0x2780000 (mmcblk0), 6 MiB
KERNEL_ADDR=0x10008000
RAMDISK_ADDR=0x11000000
TAGS_ADDR=0x10000100
PAGESIZE=2048

mkdir -p "$OUT" "$OUT/work"
W=$OUT/work

if [ -z "$SRC_ZIMAGE" ]; then SRC_CHECK="$SRC_IMG"; else SRC_CHECK="$SRC_ZIMAGE"; fi
for f in "$SRC_CHECK" "$RAMDISK" "$MKIMAGE" "$MKBOOTIMG"; do
    [ -e "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
done

if [ -n "$SRC_ZIMAGE" ]; then
    echo "--- 1. kernel from $SRC_ZIMAGE (compiled)"
    "$MKIMAGE" "$SRC_ZIMAGE" KERNEL > "$W/kernel.mtk"
    ls -l "$SRC_ZIMAGE" | awk '{print "  zImage: " $5 " bytes"}'
else
echo "--- 1. kernel from $(basename "$SRC_IMG")"
python3 - "$SRC_IMG" "$W/kernel.mtk" <<'PY'
import struct, sys
src, dst = sys.argv[1], sys.argv[2]
d = open(src, "rb").read()
magic, ksize, kaddr, rsize, raddr, ssize, saddr, tags, pagesize = \
    struct.unpack_from("<8sIIIIIIII", d, 0)
assert magic == b"ANDROID!", magic
# kernel payload is at pagesize and is already MTK-wrapped ("KERNEL" + 512 B hdr)
open(dst, "wb").write(d[pagesize:pagesize + ksize])
print("  stock kernel : %d bytes (addr 0x%08x)" % (ksize, kaddr))
PY
fi

if [ "$SLIM" = "1" ]; then
    echo "--- 2. slim the TWRP ramdisk"
    "$REPO/slim-ramdisk.py" "$RAMDISK" "$W/ramdisk-slim.gz" | sed 's/^/  /'
else
    echo "--- 2. ramdisk untouched (no slimming)"
    cp "$RAMDISK" "$W/ramdisk-slim.gz"
    ls -l "$W/ramdisk-slim.gz" | awk '{print "  gzip: " $5 " bytes"}'
fi

echo "--- 3. compress to XZ (CRC32, sizes in header) and MTK-wrap"
# 内核的 XZ 解码器只支持 CRC32；用 xz 默认的 CRC64 会解压失败 → 卡 logo 重启。
# 多线程模式（-T0）会把块大小写进头里，和原厂/TWRP 的 ramdisk 一致。
gzip -dc "$W/ramdisk-slim.gz" | xz -9 -C crc32 -T0 -c > "$W/ramdisk.xz"
ls -l "$W/ramdisk.xz" | awk '{print "  xz: " $5 " bytes"}'
"$MKIMAGE" "$W/ramdisk.xz" RECOVERY > "$W/ramdisk-slim.mtk"

echo "--- 4. assemble"
"$MKBOOTIMG" --kernel "$W/kernel.mtk" --ramdisk "$W/ramdisk-slim.mtk" \
    --base 0x10000000 --kernel_offset 0x8000 \
    --ramdisk_offset 0x01000000 --tags_offset 0x100 \
    --pagesize $PAGESIZE -o "$IMG"

echo "--- 5. verify"
python3 - "$IMG" "$PART_LIMIT" "$KERNEL_ADDR" "$RAMDISK_ADDR" "$TAGS_ADDR" <<'PY'
import struct, sys
img, limit = sys.argv[1], int(sys.argv[2])
kaddr, raddr, taddr = (int(x, 16) for x in sys.argv[3:6])
d = open(img, "rb").read()
magic, ksize, ka, rsize, ra, ssize, sa, tags, ps = struct.unpack_from("<8sIIIIIIII", d, 0)
assert magic == b"ANDROID!", magic
koff = ps
roff = ps + ((ksize + ps - 1) // ps) * ps
km = struct.unpack_from("<I", d, koff)[0]
rm = struct.unpack_from("<I", d, roff)[0]
kn = d[koff + 8:koff + 40].split(b"\0")[0]
rn = d[roff + 8:roff + 40].split(b"\0")[0]
ok = True
print("  image    : %d bytes (limit %d, slack %d)" % (len(d), limit, limit - len(d)))
if len(d) > limit:
    print("  ERROR: image does not fit the recovery partition"); ok = False
for label, got, want in (("kernel addr", ka, kaddr), ("ramdisk addr", ra, raddr),
                         ("tags addr", tags, taddr), ("pagesize", ps, 2048)):
    flag = "OK" if got == want else "MISMATCH"
    if got != want:
        ok = False
    print("  %-13s 0x%08x  %s" % (label, got, flag))
print("  kernel   : %d bytes  MTK hdr 0x%08x %r" % (ksize, km, kn.decode()))
print("  ramdisk  : %d bytes  MTK hdr 0x%08x %r" % (rsize, rm, rn.decode()))
print("  ramdisk payload magic: %s" % d[roff + 512:roff + 514].hex())
if km != 0x58881688 or kn != b"KERNEL" or rm != 0x58881688 or rn != b"RECOVERY":
    print("  ERROR: MTK headers are wrong"); ok = False
if d[roff + 512:roff + 518] != b"\xfd7zXZ\x00":
    print("  ERROR: ramdisk payload is not XZ"); ok = False
sys.exit(0 if ok else 1)
PY

echo
echo "--- 6. validate: no dangling symlinks in the ramdisk"
python3 - "$IMG" <<'PY'
import struct, sys, lzma, collections
img = sys.argv[1]
d = open(img, "rb").read()
_, ksize, _, rsize, _, _, _, _, ps = struct.unpack_from("<8sIIIIIIII", d, 0)
roff = ps + ((ksize + ps - 1) // ps) * ps
cpio = lzma.decompress(d[roff + 512:roff + rsize])

def entries(blob):
    off = 0
    while True:
        if blob[off:off + 6] != b"070701":
            raise SystemExit("bad cpio magic at %d" % off)
        f = [int(blob[off + 6 + i * 8:off + 6 + (i + 1) * 8], 16) for i in range(13)]
        namesize, size = f[11], f[6]
        name = blob[off + 110:off + 110 + namesize - 1].decode()
        body = off + 110 + namesize
        body += (4 - body % 4) % 4
        data = blob[body:body + size]
        if name == "TRAILER!!!":
            return
        yield name, f[1], data
        off = body + size
        off += (4 - off % 4) % 4

nodes = {name: (mode, data) for name, mode, data in entries(cpio)}
bad = []
for name, (mode, data) in nodes.items():
    if (mode & 0o170000) != 0o120000:          # S_IFLNK
        continue
    target = data.decode()
    resolved = target.lstrip("/") if target.startswith("/") else \
        (name.rsplit("/", 1)[0] + "/" + target if "/" in name else target)
    parts = []
    for c in resolved.split("/"):
        if c == "..":
            if parts:
                parts.pop()
        elif c and c != ".":
            parts.append(c)
    if "/".join(parts) not in nodes:
        bad.append((name, target))
if bad:
    for name, target in sorted(bad):
        print("  DANGLING %-16s -> %s" % (name, target))
    sys.exit(1)
print("  %d entries, symlinks all resolve (OK)" % len(nodes))
PY

echo
echo "**** flashable: $IMG ****"
if [ "$1" = "--flash" ]; then
    adb push "$IMG" /sdcard/twrp-recovery.img
    adb shell su -c "dd if=/sdcard/twrp-recovery.img of=/dev/block/mmcblk0 bs=512 seek=80896 conv=notrunc"
    echo "**** flashed; boot recovery with Vol+ Vol- Power ****"
fi
