#!/bin/bash
# Extract the *decompressed* Image from the stock recovery kernel and print the
# symbol addresses needed to disassemble it.
#
# Why this exists
# ---------------
# The shipping 3.4.67 kernel cannot be decompressed by any standard tool at its
# own payload offset guesswork: the XZ stream sits at zImage+15156, which is
# just before the offsets a naive scan starts at, and the stub is full of
# decompressor *strings* (including an XZ magic constant followed by
# "XZ decompressor ran out of memory") that look like a stream but are not.
#
# Finding it: entropy analysis. Code sits around 5.9 bits/byte, compressed data
# at 7.95, and the transition is between 12 KB and 15 KB. Dumping that window
# shows the real header at 15156:
#
#   fd 37 7a 58 5a 00 | 00 01 | 69 22 de 36 | 02 01 07 00 ...
#   XZ magic            flags   CRC32         block header
#
# With the Image in hand, any function can be disassembled by taking its
# address from /proc/kallsyms on the running device:
#
#   file_offset = vaddr - 0xC0008000
#
# Note the base is 0xC0008000, not _stext (0xC0008180): the Image starts 0x180
# bytes before the first symbol. Verified by disassembling tpd_probe, whose
# prologue loads __LINE__ (267) into r2 before calling printk.
#
# Usage: ./extract-stock-kernel.sh [image] [out]
#        image defaults to stock_recovery.img or rec.img, out to out/stock67.Image

set -e
REPO_ROOT=$(cd "$(dirname "$0")" && pwd)

IMG=${1:-${SRC_IMG:-}}
if [ -z "$IMG" ]; then
    # 仓库里不带固件镜像；默认在 $FACTORY 下找，或用 SRC_IMG 指过去
    for c in "${FACTORY:-}/rec.img" "${FACTORY:-}/stock_recovery.img"; do
        [ -f "$c" ] && { IMG=$c; break; }
    done
fi
OUT=${2:-$REPO_ROOT/out/stock67.Image}
[ -f "$IMG" ] || { echo "ERROR: no source image; set SRC_IMG=/path/to/recovery.img (or put rec.img under \$FACTORY)" >&2; exit 1; }

python3 - "$IMG" "$OUT" <<'PY'
import struct, sys, lzma, re

src, dst = sys.argv[1], sys.argv[2]
d = open(src, "rb").read()
magic, ksize, kaddr, rsize, raddr, _, _, _, ps = struct.unpack_from("<8sIIIIIIII", d, 0)
assert magic == b"ANDROID!", magic
z = d[ps + 512:ps + ksize]

off = z.find(b"\xfd7zXZ\x00")
if off < 0:
    sys.exit("no XZ stream found")
# The stub also contains the XZ magic as a literal; the real stream is the one
# that decompresses.
while off >= 0:
    try:
        out = lzma.LZMADecompressor(format=lzma.FORMAT_XZ).decompress(z[off:])
        break
    except Exception:
        off = z.find(b"\xfd7zXZ\x00", off + 1)
else:
    sys.exit("no decompressible XZ stream found")

open(dst, "wb").write(out)
m = re.search(rb"Linux version [\x20-\x7e]{10,120}", out)
print("zImage        : %d bytes" % len(z))
print("XZ stream at  : %d" % off)
print("Image         : %d bytes -> %s" % (len(out), dst))
print("version       : %s" % (m.group().decode(errors="replace") if m else "not found"))
print()
print("Disassemble with: file_offset = vaddr - 0xC0008000")
print("Get vaddr from  : adb shell \"grep -E ' (tpd_|s7300)' /proc/kallsyms\"")
PY
