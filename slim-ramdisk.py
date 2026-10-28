#!/usr/bin/env python3
"""Shrink the TWRP recovery ramdisk so it fits the 6 MB recovery partition.

Why this exists
---------------
The B8000F recovery partition is 6144 KB (mmcblk0p4, confirmed with
/proc/partitions on a 4.4.2 device).  The *stock* kernel is 4,226,504 bytes of
zImage, which leaves ~2.06 MB for the ramdisk.  TWRP's stock ramdisk is
2,623,982 bytes gzipped, i.e. ~565 KB too big.

Building a kernel with TWRP support is not an option on this device: the panel
is a Himax HX8896-A01, and neither open-source drop contains
`cm_hx8896a01_dsi_vdo`.  The 4.4 stock kernel does (it has the KK "LCM auto
detect" framework), so the stock kernel is what has to drive the panel.

That means the ramdisk has to be trimmed.  Everything removed here is either
unused by TWRP on this hardware or has a smaller/adequate alternative.

The edit is done directly on the newc cpio stream rather than by unpacking to a
directory, so inode numbers, modes, uid/gid, mtimes and symlinks are preserved
byte for byte.  Only the entries listed below change.

Usage:
    ./slim-ramdisk.py <in.cpio.gz> <out.cpio.gz>
"""

import io
import os
import struct
import sys
import zlib

# ---------------------------------------------------------------------------
# 1. Entries removed outright
# ---------------------------------------------------------------------------
# healthd      : TWRP reads /sys/class/power_supply directly; the binary is
#                only there because it is inherited from AOSP's recovery.  Its
#                two init.rc references are dropped below as well.
# pigz         : KEPT.  twrpTar.cpp forks it when a backup is compressed
#                (execlp("pigz", ...)), and twrpTarMain only advertises -z when
#                /sbin/pigz exists.  Removing it silently breaks compressed
#                backups, so it stays.  sbin/gzip, sbin/gunzip and
#                sbin/unpigz are symlinks into it as well.
# dosfs*       : vfat repair/format helpers.  The microSD card is already
#                formatted and mounts without them; nothing in twrp.fstab needs
#                them at boot time.
# toolbox      : KEPT.  This is not a busybox applet: the build points
#                sbin/ls, getprop, setprop, start, stop, restorecon, setenforce
#                and friends at toolbox, not at busybox.  Dropping it leaves
#                16 dangling symlinks and removes `ls` from the TWRP shell.
# e2fsck/mke2fs/tune2fs + libext2_*
#              : ~209 KB.  `recovery` does NOT link against libext2fs (only
#                these three tools do); TWRP formats ext4 with make_ext4fs,
#                which links libext4_utils and is kept.  Losing e2fsck only
#                removes the optional "check filesystem before restore" step.
# libutils, libbmlutils, libflashutils, libmmcutils, libusbhost
#              : nothing in the ramdisk has them in DT_NEEDED, and nothing
#                dlopen()s them.
# sepolicy + *_contexts
#              : the stock kernel is built with CONFIG_SECURITY=n, so there is
#                no SELinux in this kernel at all.  libselinux.so is kept
#                because `recovery` links against it.
DROP_EXACT = [
    "sbin/healthd",
    "sbin/dosfsck",
    "sbin/mkdosfs",
    "sbin/dosfslabel",
    "sbin/e2fsck",
    "sbin/mke2fs",
    "sbin/tune2fs",
    "sbin/libext2fs.so",
    "sbin/libext2_blkid.so",
    "sbin/libext2_e2p.so",
    "sbin/libext2_profile.so",
    "sbin/libext2_uuid.so",
    "sbin/libext2_com_err.so",
    "sbin/libutils.so",
    "sbin/libbmlutils.so",
    "sbin/libflashutils.so",
    "sbin/libmmcutils.so",
    "sbin/libusbhost.so",
    "sbin/erase_image",
    "sbin/flash_image",
    "sbin/dump_image",
    "sepolicy",
    "file_contexts",
    "property_contexts",
    "seapp_contexts",
    # Left over in TARGET_RECOVERY_ROOT_OUT from an earlier build with
    # DEVICE_RESOLUTION=800x1280.  The UI now includes landscape.xml, so this
    # file is never read; the build directory is not cleaned between theme
    # changes.  Dropping it here keeps the image deterministic either way.
    "res/portrait.xml",
]

# ---------------------------------------------------------------------------
# 2. init.rc edits
# ---------------------------------------------------------------------------
# healthd is gone, so its "start" and its service stanza have to go too,
# otherwise init logs a failure to exec a missing binary.
INIT_RC_REPLACEMENTS = [
    (b"    start ueventd\n    start healthd\n",
     b"    start ueventd\n"),
    (b"service healthd /sbin/healthd -n\n    critical\n\n", b""),
]

# ---------------------------------------------------------------------------
# 3. Images re-encoded in place
# ---------------------------------------------------------------------------
# res/images/keyboard[1-4].png are 797x475 RGBA screenshots of the on-screen
# keyboard: 260 KB of already-compressed PNG that gzip cannot touch.  They are
# flat UI artwork, so an adaptive 64-colour palette is visually indistinguishable
# on a 800x1280 panel and cuts them to 102 KB.
#
# res/images/curtain.jpg is drawn 1:1 at 800x1280 (gui.cpp curtainSet()), so it
# cannot be scaled down, but it is a soft gradient background and survives
# re-encoding at quality 40 (54,865 -> ~24 KB).
RECODE_PNG = ["res/images/keyboard1.png", "res/images/keyboard2.png",
              "res/images/keyboard3.png", "res/images/keyboard4.png"]
PNG_COLORS = 64
RECODE_JPG = {"res/images/curtain.jpg": 40}


# ---------------------------------------------------------------------------
# newc cpio reader/writer
# ---------------------------------------------------------------------------
class Entry:
    __slots__ = ("name", "fields", "data")

    def __init__(self, name, fields, data):
        self.name = name
        self.fields = fields          # 13 ints: ino..check
        self.data = data

    @property
    def mode(self):
        return self.fields[1]


def _pad4(n):
    return (4 - (n % 4)) % 4


def read_newc(blob):
    entries, off = [], 0
    while True:
        magic = blob[off:off + 6]
        if magic != b"070701":
            raise ValueError("bad cpio magic %r at %d" % (magic, off))
        fields = [int(blob[off + 6 + i * 8:off + 6 + (i + 1) * 8], 16)
                  for i in range(13)]
        namesize = fields[11]
        name = blob[off + 110:off + 110 + namesize - 1].decode()
        body = off + 110 + namesize
        body += _pad4(body)
        size = fields[6]
        data = blob[body:body + size]
        if name == "TRAILER!!!":
            break
        entries.append(Entry(name, fields, data))
        off = body + size
        off += _pad4(off)
    return entries


def write_newc(entries):
    out = io.BytesIO()

    def emit(fields, name, data):
        name = name.encode() + b"\0"
        fields[6] = len(data)              # filesize
        fields[11] = len(name)             # namesize
        hdr = b"070701" + b"".join(b"%08x" % f for f in fields)
        assert len(hdr) == 110
        out.write(hdr)
        out.write(name)
        out.write(b"\0" * _pad4(110 + len(name)))
        out.write(data)
        out.write(b"\0" * _pad4(len(data)))

    for e in entries:
        emit(list(e.fields), e.name, e.data)

    # TRAILER!!! : all zero, nlink = 1
    emit([0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0], "TRAILER!!!", b"")
    return out.getvalue()


def recode_images(entries):
    from PIL import Image
    changed = 0
    for e in entries:
        if e.name in RECODE_PNG:
            im = Image.open(io.BytesIO(e.data)).convert("RGB").convert(
                "P", palette=Image.ADAPTIVE, colors=PNG_COLORS)
            buf = io.BytesIO()
            im.save(buf, format="PNG", optimize=True)
            e.data = buf.getvalue()
            changed += 1
        elif e.name in RECODE_JPG:
            q = RECODE_JPG[e.name]
            im = Image.open(io.BytesIO(e.data))
            buf = io.BytesIO()
            im.save(buf, format="JPEG", quality=q, optimize=True)
            e.data = buf.getvalue()
            changed += 1
    return changed


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__)
    src, dst = argv[1], argv[2]

    raw = open(src, "rb").read()
    blob = zlib.decompress(raw, 16 + zlib.MAX_WBITS)
    entries = read_newc(blob)
    before = len(entries)

    # drop
    drop = set(DROP_EXACT)
    entries = [e for e in entries if e.name not in drop]
    dropped = before - len(entries)

    # init.rc
    rc_edits = 0
    for e in entries:
        if e.name == "init.rc":
            for old, new in INIT_RC_REPLACEMENTS:
                if old in e.data:
                    e.data = e.data.replace(old, new)
                    rc_edits += 1
    if rc_edits != len(INIT_RC_REPLACEMENTS):
        sys.exit("error: init.rc edits applied %d/%d - did init.rc change?"
                 % (rc_edits, len(INIT_RC_REPLACEMENTS)))

    # images
    changed = recode_images(entries)

    out = write_newc(entries)
    comp = zlib.compressobj(9, zlib.DEFLATED, 16 + zlib.MAX_WBITS, 9)
    packed = comp.compress(out) + comp.flush()
    open(dst, "wb").write(packed)

    print("cpio entries   : %d -> %d  (dropped %d)" % (before, before - dropped, dropped))
    print("init.rc edits  : %d" % rc_edits)
    print("images recoded : %d" % changed)
    print("cpio           : %d -> %d bytes" % (len(blob), len(out)))
    print("gzip           : %d -> %d bytes" % (len(raw), len(packed)))
    return len(packed)


if __name__ == "__main__":
    main(sys.argv)
