# TWRP port for Lenovo Yoga Tablet 10 (B8000F, WiFi)

Target device: **Lenovo Yoga Tablet 10, B8000F (Wi-Fi only)**, MTK MT8125
(built as MT6589), Linux 3.4.5, eMMC.

The primary goal is a working TWRP **without disturbing the stock system**:
the `boot` partition and the stock boot flow are left completely untouched,
and TWRP is installed into the already-existing 6 MB `recovery` partition.

---

## 1. Repository layout

```
lenovo_b6000-8000_kernel_source/
├── build-twrp.sh                        # build the kernel with TWRP support
└── twrp/
    ├── kernel/
    │   └── twrp-kconfig-overlay         # the ONLY kernel-side change
    ├── device/lenovo/b8000/
    │   ├── BoardConfig.mk               # TWRP board flags
    │   ├── twrp.fstab                   # partition map (TWRP format)
    │   ├── init.recovery.mt6589.rc      # fb0 symlink
    │   ├── device.mk                    # stages the rc into the ramdisk
    │   ├── omni_b8000.mk                # product definition
    │   ├── AndroidProducts.mk
    │   └── vendorsetup.sh
    ├── host-stubs/                      # java/javac/jar/dumpkey.py shims
    ├── build-recovery.sh                # drives `make recoveryimage`
    ├── pack-recovery.sh                 # validate + dd into the recovery slot
    └── README.md                        # this file
```

The build tree lives outside this repo at `/home/aa/source/twrp-4.4`
(synced from the TWRP minimal manifest, see section 6.2), with the manifest
repository at `/home/aa/source/twrp-4.4-manifest`.

Community device trees surveyed during this port are listed in section 7.

---

## 2. Hardware facts (verified against this source tree)

| Item | Value | Source |
|---|---|---|
| SoC | MT8125, compiled as MT6589 | `ProjectConfig.mk`: `MTK_PLATFORM=MT6589` |
| Kernel | Linux 3.4.5, ARMv7-A SMP 4-core | `kernel/Makefile` |
| Storage | eMMC, MBR + EBR, `CONFIG_MSDOS_PARTITION=y` | `partition_define.c` |
| Panel | NT35521, 800x1280, rotation 270 | `CUSTOM_KERNEL_LCM`, `LCM_WIDTH/HEIGHT` |
| Touch | GT928 (I2C, input subsystem) | `CUSTOM_KERNEL_TOUCHPANEL` |
| FB driver | `mtkfb`, standard fb_info -> `/dev/fb0`, RGB565 | `mediatek/kernel/drivers/video/mtkfb.c` |
| Boot flow | MTK private `boot.img`; lk reads `misc` -> `ATAG_BOOT` | `uboot/arch/arm/lib/bootm.c` |
| Recovery key | Volume-Up + Volume-Down at power on | community device tree READMEs |

MT8125 is the marketing name; MT6589 is the platform the code is actually
built against. Same relationship as MT8127/MT6582 and MT8392/MT6592.

### 2.1 eMMC partition map

**The authoritative source is
`mediatek/platform/mt6589/kernel/drivers/dum-char/partition_define.c`.**

Its `partition_idx` field is the MBR partition number. This is confirmed
twice in-tree:

* `mt_sd_misc.c`: `PartInfo[i].partition_idx == part->partno`
* `dumchar.c` prints `/dev/block/mmcblk0p%d` (that same field) into
  `/proc/dumchar_info`

| Name | `partition_idx` | Device | Offset | Size |
|---|---|---|---|---|
| `bootimg` | 0 (raw) | `mmcblk0` + `0x2180000` | `0x2780000` | 6 MB |
| `recovery` | 0 (raw) | `mmcblk0` + `0x2d20000` | `0x2d80000` | 6 MB |
| `android` (system) | **5** | `/dev/block/mmcblk0p5` | `0x4780000` | 650 MB |
| `cache` | **6** | `/dev/block/mmcblk0p6` | `0x2d180000` | 126 MB |
| `usrdata` | **7** | `/dev/block/mmcblk0p7` | `0x34f80000` | 1 GB |
| `fat` (sdcard) | **8** | `/dev/block/mmcblk0p8` | `0x74f80000` | rest |

Two traps in this area:

1. `mediatek/config/lenovo89_tb_x10_jb2/recovery.fstab` lists system/cache/
   data/sdcard as `p3/p4/p5/p6`. That describes an **older MTK layout** and
   does not match this kernel. Do not copy it.
2. `drivers/mmc-host/part_info_emmc.c` holds a second, obsolete table
   (`PartInfoEmmc`) whose `extern` in `mt_sd_misc.c` is commented out. Ignore
   it.

#### Why the stock fstab says p3 but the device really uses p5

The stock recovery's `roots.cpp` reads `/proc/dumchar_info` first, then
parses `recovery.fstab`, and **overrides** the fstab's device string
whenever it disagrees with dumchar:

```c
} else if (!strcmp(mount_point, "/system") && strcmp(device, dev[SYSTEM_INDEX])) {
    device_volumes[num_volumes].device = strdup(dev[SYSTEM_INDEX]);
}
```

The same pattern exists for `/cache`, `/data`, `/custom`, `/fac` and
`/sdcard`. So the shipped `p3` in the fstab is dead weight — at runtime the
volume table ends up with the dumchar-derived `p5`. Our `twrp.fstab` uses the
effective (post-override) numbers.

The partition mapping is therefore confirmed by four independent sources:

1. `partition_define.c` — the `partition_idx` field
2. `mt_sd_misc.c` — `PartInfo[i].partition_idx == part->partno`
3. `dumchar.c` — prints `/dev/block/mmcblk0p%d` into `/proc/dumchar_info`
4. stock `roots.cpp` — the override logic above


`bootimg` and `recovery` are not eMMC hardware boot partitions and there is
no `mmcblk0boot0` node in this kernel — MTK switches `EXT_CSD[179]`
`BOOT_PARTITION_ENABLE` by ioctl instead. The dumchar driver opens
`/dev/block/mmcblk0` and seeks to
`start_address - MBR_START_ADDR`, with `MBR_START_ADDR = 0x600000`.

---

## 3. Kernel side

### 3.1 Why an overlay instead of a defconfig

Two approaches were tried:

1. **A `twrp_defconfig`** (copy of `mediatek-configs` plus TWRP entries).
   Rejected: `mediatek-configs` and the committed `.config` differ by ~26
   symbols, which makes kconfig re-evaluate the whole tree.
2. **Overlaying onto the committed `.config`.** Adopted.

The decisive detail: `scripts/kconfig/conf.c` requires stdin/stdout/stderr to
all be ttys, so *any* `.config` change triggers an interactive
`silentoldconfig` that aborts in a non-tty. See 3.3.

A third option — adding a `TWRP` layer to
`mediatek/config/common/autoconfig/kconfig/config.mk` — was also tried and
reverted. `mediatek/config/out/<project>/autoconfig/kconfig` is a shared
intermediate that make only regenerates by mtime, so once cached the TWRP
settings would leak into subsequent stock builds.

### 3.2 The overlay

`twrp/kernel/twrp-kconfig-overlay` contains three groups of entries.

**What TWRP needs** (seven symbols):

```
CONFIG_DEVTMPFS=y            # ueventd / TWRP init
CONFIG_DEVTMPFS_MOUNT=y
CONFIG_FHANDLE=y             # openat/fstatat used by init
CONFIG_CONFIGFS_FS=y         # functionfs plumbing
CONFIG_USB_CONFIGFS=y
CONFIG_USB_FUNCTIONFS=y
CONFIG_USB_LIBCOMPOSITE=y
```

Everything else comes from the stock `.config`, so a TWRP kernel differs from
the stock kernel by these symbols and nothing else.

Note on `CONFIG_USB_FUNCTIONFS`: MTK's `drivers/usb/gadget/android.c`
`#include`s `f_fs.c` directly, so FunctionFS is already compiled in. The
symbol is declared explicitly anyway for clarity and future-proofing.

**Size work**, because the recovery partition is only 6 MiB:

```
# CONFIG_KERNEL_GZIP is not set
CONFIG_KERNEL_LZMA=y
# CONFIG_KALLSYMS_ALL is not set
```

Measured effect on this tree:

| Build | zImage | Left for ramdisk |
|---|---|---|
| stock (gzip, KALLSYMS_ALL) | 4,835,200 B (4.61 MiB) | 1,456,256 B (1.39 MiB) |
| TWRP (LZMA, no KALLSYMS_ALL) | 3,569,784 B (3.40 MiB) | 2,721,672 B (2.60 MiB) |

The zImage stays self-decompressing, so lk does not need to know about LZMA.

The overlay understand two forms: `CONFIG_X=<value>` sets a symbol and
`# CONFIG_X is not set` disables one.


### 3.3 Non-interactive kconfig

```sh
script -qec "make -j$(nproc) zImage modules" /dev/null < /dev/null
```

`script` allocates a pty, satisfying `check_stdin()`. Every prompt then falls
back to its default, which is correct because the overlay sets the TWRP
symbols explicitly and everything else keeps the stock value.

### 3.4 Build

```sh
./build-twrp.sh b8000f          # or: ./build-twrp.sh b8000f rebuild
```

The script:
1. backs up `kernel/.config`,
2. overlays the seven entries,
3. verifies they are all `=y`,
4. builds `zImage` + modules,
5. restores the stock `.config` on exit (including on error).

`build.sh` (the stock flow) is not modified in any way.

### 3.5 Verification

```sh
$ nm kernel/vmlinux | grep -E "devtmpfs_mount|configfs_register_subsystem"
c02f2164 T devtmpfs_mount
c02f2350 T devtmpfs_create_node
c01c8568 T configfs_register_subsystem
```

The zImage compression can be confirmed from the build log (the kernel prints
`Kernel: arch/arm/boot/zImage is ready` either way), or by checking the
decompressor magic near the start of the payload:

```sh
$ grep -c 'CONFIG_KERNEL_LZMA=y' kernel/.config   # 0 after the build restores stock
$ ls -l kernel/arch/arm/boot/zImage               # 3569784 bytes for the TWRP build
```

---

## 4. TWRP side

### 4.1 `twrp.fstab`

Note the filename: TWRP's `twrp.cpp` renames `/etc/twrp.fstab` to
`/etc/recovery.fstab` at startup, so the device tree file must be named
`twrp.fstab`.

```
/system      ext4   /dev/block/mmcblk0p5
/cache       ext4   /dev/block/mmcblk0p6
/data        ext4   /dev/block/mmcblk0p7
/sdcard      vfat   /dev/block/mmcblk0p8   flags=storage;display="SD card";storage
/external_sd vfat   /dev/block/mmcblk1p1  flags=storage;display="External SD";storage;removable
/usb_otg     vfat   auto                  flags=storage;display="USB OTG";storage;removable
```

`/boot` and `/recovery` are intentionally absent: `twrp.fstab` cannot express
"`mmcblk0` plus a byte offset", which is the only way to reach them here.

### 4.2 Framebuffer symlink (no TWRP source patch)

TWRP's `minuitwrp/graphics.c` hardcodes `open("/dev/graphics/fb0")`, but the
MTK `mtkfb` driver registers as `/dev/fb0`. Rather than patching TWRP, the
symlink is created from the device's init rc:

```
on early-fs
    mkdir /dev/graphics 0770 root graphics
    symlink /dev/fb0 /dev/graphics/fb0
```

Pixel format matches by default: `mtkfb` initialises the fb with
`bits_per_pixel = 16` and RGB565 offsets (`mtkfb.c:3075-3077`), which is
exactly TWRP's `GGL_PIXEL_FORMAT_RGB_565`.

### 4.3 Resolution and rotation

TWRP's `android-4.4` branch has **no runtime rotation support at all**. It
ships fixed asset sets under `gui/devices/<name>/` and selects one with
`DEVICE_RESOLUTION`; `TW_THEME` and `TW_ROTATION` do not exist in this
branch (both were checked against the source and are absent).

The kernel framebuffer is **800x1280**:

* the LCM driver declares `#define FRAME_WIDTH (800)` /
  `#define FRAME_HEIGHT (1280)`
  (`mediatek/custom/common/kernel/lcm/NT35521_N070ICN_GB1_V1/`),
* the kernel only reacts to `MTK_LCM_PHYSICAL_ROTATION == "180"`
  (`lcd_drv.c`, `dpi_drv.c`); the `270` value in `ProjectConfig.mk` is
  consumed by Android userspace, not by mtkfb.

So `BoardConfig.mk` sets `DEVICE_RESOLUTION := 800x1280`, which is in the
branch's `PORTRAIT` list. TWRP's own `gui/Android.mk` then copies the
portrait asset set.

Open risk: if the panel is physically mounted such that panel-space "up" is
90/270 degrees from device "up", the UI will appear sideways and there is no
setting to fix it — `android-4.4` cannot rotate. The three ways out, in
order of effort:

1. Accept a portrait UI (hold the tablet rotated).
2. Port the later TWRP rotation patch into `minuitwrp/graphics.c`
   (rotate the framebuffer copy at flip time, and rotate pointer deltas).
3. Drive mtkfb's `var->rotate` so the display controller does it in
   hardware — `mtkfb_check_var()` already swaps xres/yres when
   `var->rotate != 0`, but nothing currently sets it.

Which of these is needed can only be answered on the device.


### 4.4 Kernel image addresses

`BoardConfig.mk` uses the MTK values, not the generic AOSP ones:

| Symbol | Value |
|---|---|
| `BOARD_KERNEL_BASE` | `0x81600000` |
| `BOARD_RAMDISK_OFFSET` | `0x00F00000` |
| `BOARD_KERNEL_TAGS_OFFSET` | `0x00000100` |

`mkbootimg` computes `addr = base + offset` and the kernel offset defaults to
`0x8000`, so the base is `RIL_SIZE` itself (`0x81600000`), which yields
exactly `0x81608000` / `0x82500000` / `0x81600100`.

From `mediatek/custom/lenovo89_tb_x10_jb2/uboot/inc/configs/ubconfigs.h`
(`RIL_SIZE = 0x81600000`). The commonly seen `0x10000000` would be wrong on
this device. Note that the build only applies the offsets if
`BOARD_MKBOOTIMG_ARGS` passes them explicitly.

### 4.5 Features deliberately disabled

| Flag | Reason |
|---|---|
| `TW_INCLUDE_CRYPTO := false` | the stock ROM does not use FDE |
| `TW_EXCLUDE_MTP := true` | configfs/ffs in this 3.4 tree is not reliable |
| `TW_NO_USB_STORAGE := true` | same |
| `TARGET_USERIMAGES_USE_F2FS := false` | no f2fs in a 3.4 kernel |
| `TW_EXCLUDE_ENCRYPTED_BACKUPS := true` | follows from no crypto |
| `TW_NO_LEGACY_PROPS := true` | avoids the `/dev/__properties__` rename dance in `twinstall.cpp` |
| `TW_USE_TOOLBOX := false` | the manifest comments out `external/mksh`; busybox is the intended path |

adb still works: `CONFIG_USB_FUNCTIONFS` is effectively compiled in because
MTK's `drivers/usb/gadget/android.c` `#include`s `f_fs.c` directly.

Variables that were **removed** from `BoardConfig.mk` because the
`android-4.4` branch does not read them: `TW_THEME`, `TW_ROTATION`,
`TW_DEFAULT_BRIGHTNESS`, `BOARD_HAS_NO_SELECT_BUTTON`.

### 4.6 Size trimming

The recovery partition is 6291456 bytes and `mkbootimg` output must stay
below the build system's own limit of 6217728 bytes (it reserves two
`BOARD_FLASH_BLOCK_SIZE`-scaled blocks — a NAND concept applied here because
`BOARD_NAND_PAGE_SIZE := 2048 -s 64` is inherited from MTK's board config).

Budget after the kernel work in section 3.2:

| Item | Bytes |
|---|---|
| recovery partition | 6 291 456 |
| assert limit | 6 217 728 |
| LZMA zImage | 3 563 488 |
| ramdisk (gzip) | 2 623 965 |
| **final image** | **6 191 104** (slack 100 352) |

Ramdisk items removed to get there:

| Switch | Removes |
|---|---|
| `TW_DISABLE_TTF := true` | `libft2.so` (321 KB) + `RobotoCondensed-Regular.ttf` (125 KB) |
| `BOARD_HAS_NO_REAL_SDCARD := true` | `parted` (339 KB) |
| `TW_NO_EXFAT := true` | `mkexfatfs`, `libexfat.so` (48 KB) |
| `TW_NO_EXFAT_FUSE := true` | `exfat-fuse` (98 KB) |

`TW_NO_EXFAT_FUSE` has its own switch: setting only `TW_NO_EXFAT` still
leaves `exfat-fuse` in `LOCAL_ADDITIONAL_DEPENDENCIES` and the build fails
with "No rule to make target 'exfat-fuse'".

---

## 5. Compatibility with Android versions

TWRP `android-4.4` drives ROM installation by extracting and running the
ROM's own `META-INF/com/google/android/update-binary` with
`RECOVERY_API_VERSION = 3` (`Android.mk:59`). So the reachable ROM formats
are those understood by a 4.4-era edify interpreter.

| Target | Works? | Why |
|---|---|---|
| Android 4.4 | Yes | native edify + `apply_patch` |
| Android 5.0 / 5.1 | Partial | needs `block_image_update` + `simg2img`, which this branch does not contain (`updater/` has no `blockimg.c`, and `simg2img` is absent from the tree). MTK-built packages that dd raw images do work. |
| Android 6.0 | Partial | same limitation, plus f2fs `/data` if the ROM uses it |
| Android 7.x / 8.x | No | blockimg OTA, `system_root`, A/B slots, sepolicy — all out of scope |

For this SoC the practical ROM set is 4.4 plus a few 5.x builds, which is
covered.

---

## 6. Flashing

`twrp/pack-recovery.sh` handles this. Dry run by default, so nothing touches
the device unless `--flash` is passed:

```sh
./build-twrp.sh b8000f                 # 1. kernel
# 2. make recoveryimage in the ROM tree
./twrp/pack-recovery.sh recovery.img            # validate + print commands
./twrp/pack-recovery.sh recovery.img --flash    # push and dd
```

What it does:

* refuses images larger than 6291456 bytes (the 6 MB partition),
* warns if the image does not start with the `ANDROID!` magic,
* writes to `/dev/block/mmcblk0` at byte offset `0x2d20000`
  (`seek=92416` with `bs=512`).

`boot`, `system`, `data` are never written.

### 6.1 MTK ramdisk header

Lenovo's own `build/core/Makefile` does this when producing `recovery.img`:

```make
$(hide) $(MKBOOTFS) $(TARGET_RECOVERY_ROOT_OUT) | $(MINIGZIP) > $(recovery_ramdisk)
$(hide) mediatek/build/tools/mkimage $(PRODUCT_OUT)/ramdisk-recovery.img RECOVERY > $(PRODUCT_OUT)/ramdisk_recovery.img
$(hide) mv $(PRODUCT_OUT)/ramdisk_recovery.img $(PRODUCT_OUT)/ramdisk-recovery.img
$(hide) $(MKBOOTIMG) $(INTERNAL_RECOVERYIMAGE_ARGS) $(BOARD_MKBOOTIMG_ARGS) --output $@
```

So the shipped ramdisk section is `[512-byte MTK header][gzip cpio]`, and that is
also why unpacking a stock image needs `dd bs=512 skip=1`.

The **TWRP minimal manifest uses stock AOSP `build/core`**, which does not run
that `mkimage` step, so `make recoveryimage` there produces a plain
`[gzip cpio]` ramdisk.

Whether that boots depends on how this device's lk loads the ramdisk. The
kernel side does not help: `init/initramfs.c` is unmodified 3.4 code and
`decompress_method()` would reject an MTK header as
`"junk in compressed archive"`. So lk must be the one skipping it. The
Lenovo KitKat drop ships `bootable/bootloader/lk/` but only `include/` and
`lib/` — no `app/mt_boot`, so the behaviour cannot be read from source.

Two possibilities:

* lk checks for magic `0x58881688` and skips 512 bytes only when present —
  then a plain AOSP ramdisk works unchanged.
* lk unconditionally skips 512 bytes — then a plain ramdisk is corrupted and
  we must re-add the MTK header.

**How to settle it in one command** on the device, with a stock recovery dump:

```sh
# ramdisk_offset = pagesize(2048) + kernel_size from the boot header
python3 - <<'PY'
import struct
d = open("stock-recovery.img","rb").read()
magic, ksize, kaddr, rsize, raddr = struct.unpack_from("<8sIIII", d, 0)
off = 2048 + ((ksize + 2047)//2048)*2048
print("ramdisk starts at", off, "size", rsize)
print("first 8 bytes:", d[off:off+8].hex())
print("MTK header present:", d[off:off+4] == bytes.fromhex("88168858"))
PY
```

`88168858` means the header is there. If lk turns out to need it, add the wrap
back with `mediatek/build/tools/mkimage` (note: that tool is a 32-bit x86
binary, so it needs `libc6:i386`) between `MKBOOTFS` and `MKBOOTIMG` in the
build tree's `build/core/Makefile`.

Since the fallback is a two-line build change, start with the plain AOSP image.


### 6.2 Build tree

TWRP cannot be built standalone; it needs an Android 4.4 tree for
`build/`, `system/core`, `bionic` and `external/*`.

Do **not** try to assemble this by hand from the Lenovo source drops - both
of them are incomplete (see section 7.1). Use TWRP's own minimal manifest
instead, which is curated for exactly this purpose:

```
https://github.com/minimal-manifest-twrp/platform_manifest_twrp_omni
branch: twrp-4.4-deprecated
```

The manifest as published needs three corrections for this environment; they
live in a local copy of the manifest repo at
`/home/aa/source/twrp-4.4-manifest` (three commits):

1. **AOSP remote -> TUNA mirror.** `android.googlesource.com` is not
   reachable from here; `https://mirrors.tuna.tsinghua.edu.cn/git/AOSP` is.
2. **`bootable/recovery` is pinned to `android-7.1` upstream**, which is
   TWRP for Android 7.1 and does not build against 4.4. Changed to
   `android-4.4`.
3. **15 projects dropped** (52 -> 37). `vendor/omni` alone is ~1.7 GB and a
   recovery-only build never inherits it; together with `external/clang`,
   `external/llvm`, the clang prebuilts, `prebuilts/ndk`, `prebuilts/sdk`,
   `libcore`, `system/netd`, `external/bouncycastle` and
   `hardware/qcom/keymaster`.

```sh
mkdir -p ~/bin
curl -o ~/bin/repo https://mirrors.tuna.tsinghua.edu.cn/git/git-repo
chmod +x ~/bin/repo
export PATH=$HOME/bin:$PATH

git clone -b twrp-4.4-deprecated \
    https://github.com/minimal-manifest-twrp/platform_manifest_twrp_omni.git \
    /home/aa/source/twrp-4.4-manifest
# ... apply the three corrections above to default.xml and commit ...

cd /home/aa/source
mkdir twrp-4.4 && cd twrp-4.4
repo init -u /home/aa/source/twrp-4.4-manifest -b twrp-4.4-deprecated \
          --repo-url=https://mirrors.tuna.tsinghua.edu.cn/git/git-repo \
          --no-repo-verify --depth=1
repo sync -j2 -c --no-tags --no-clone-bundle
```

`--depth=1` must be passed to `repo init`: `repo sync` has no `--depth` flag
in repo 2.69, and without it the full 2013-era history is fetched, which
stalls on `external/clang` and friends. Synced size: ~4.1 GB.

### 6.3 Building

Everything environment-specific is handled by `twrp/build-recovery.sh`:

```sh
./build-twrp.sh b8000f      # kernel, with the TWRP overlay
./twrp/build-recovery.sh    # device tree + shims + make recoveryimage
./twrp/pack-recovery.sh /home/aa/source/twrp-4.4/out/target/product/b8000/recovery.img
```

Five workarounds, all idempotent:

| Problem | Fix |
|---|---|
| `config.mk` demands a JDK `tools.jar`, `main.mk` parses `java -version`, and `Makefile` runs `java -jar dumpkey.jar` to build `res/keys` | `twrp/host-stubs/` provides `java`, `javac`, `jar` and `dumpkey.py`; `dumpkey` is reimplemented in Python (the format is ~40 lines of integer arithmetic) |
| `vendor/omni/sepolicy/sepolicy.mk` is hard-included whenever `CUSTOM_BUILD` is set, which `envsetup.sh` sets for any `omni_*` product | create a one-line stub |
| host tools are built `-m32` and this box has no 32-bit libc | `BUILD_HOST_64bit=1` |
| GCC 10+ defaults to `-fno-common`; old headers carry tentative definitions (`checkpolicy.h`'s `te_assertions`) | add `-fcommon` to `HOST_linux-x86.mk` |
| `roomservice.py` looks for `device/*/b8000` and a deps file | device dir is named `b8000`, with `omni.dependencies` containing `[]` |

`make recoveryimage` stays Java-free: no Java source is compiled, so the
shims never have to emit a class file.

Expected result:

```
magic   ANDROID!
kernel  0x81608000  3563488 bytes
ramdisk 0x82500000  2623965 bytes
tags    0x81600100
size    6191104 / 6291456 bytes  (slack 100352)
```

Those addresses match `ubconfigs.h` exactly (`CFG_BOOTIMG_LOAD_ADDR`,
`CFG_RAMDISK_LOAD_ADDR`, `CFG_BOOTARGS_ADDR`).

---

## 7. Reference: existing community device trees

Surveyed during this port. Both are useful, both contain errors worth
knowing about.

| Repo | Notes |
|---|---|
| `TeamYogaBlade/android_device_lenovo_b8000` (2014, 21 stars) | CM10.1/CM11 tree. Its `recovery.fstab` mirrors the *stock* MTK one (system=p3, cache=p4, data=p5, sdcard=p6), which does not match this kernel's table. Its README documents the MTK ramdisk header and the Volume-Up+Volume-Down recovery combo. Marked "EXPERIMENTAL AND NOT YET WORKING". |
| `TeamYogaBlade2/android_device_lenovo_b8000` (2024) | Generated by "SebaUbuntu's TWRP device tree generator". Modern layout, but `lineage.dependencies` is empty and `extract-files.sh` references a non-existent `proprietary-files.txt`. Its `recovery.fstab` uses p6/p7/p8/p9, also wrong. `BOARD_KERNEL_BASE := 0x10000000` is the generic AOSP value; this device's lk uses `0x81608000`. Its `prebuilt/kernel` is a 3.3 MB zImage predating the TWRP config work here. |

### 7.1 Lenovo KitKat source drop (stock recovery reference)

`TeamYogaBlade2/lenovo_b6000-b8000_open_source_code_raw`, branch `full`,
cloned to `/home/aa/source/lenovo_b6000-b8000_open_source_code_raw` (4.1 GB,
161192 files). This is Lenovo's **Android 4.4.2 (SDK 19)** drop, reorganised
into an AOSP-shaped tree.

What it actually contains:

| Path | State |
|---|---|
| `build/core/` | **complete** AOSP 4.4.2 build system |
| `bootable/recovery/` | **stock Lenovo/MTK KitKat recovery source** — `lenovo_ota.cpp`, `fota/`, `sec/`, `auth/`, `libubi`, `applypatch`, `updater` |
| `kernel/`, `mediatek/` | byte-identical to this repo (same 3.4.5 kernel, same `partition_define.c`) |
| `system/core/` | partial: only `include`, `libcutils`, `libnl_2`, `sdcard`, `sh` — no `init`, `adbd`, `liblog`, `toolbox` |
| `bionic/` | partial: only `libc/kernel`, `libm/i387` — effectively no libc |
| `external/` | ~80 libs, but **missing** `stlport`, `libselinux`, `safe-iop`, `f2fs-tools`, `ntfs-3g`, `freetype`, `lzma` |
| `frameworks/base/` | only `docs/`, `media/` |
| `device/` | only `samsung/` — no Lenovo device tree |
| `lenovo/common_row/` | only `gms42/` (GMS config) |

So it still **cannot** build TWRP on its own. Its value is:

1. It settles the partition question (section 2.1) via `roots.cpp`.
2. It is the only copy of the stock recovery, useful for the `misc`/BCB
   behaviour, `init.rc` shape, and Lenovo OTA.
3. Its stock `etc/init.rc` confirms `import /init.recovery.${ro.hardware}.rc`
   and shows Lenovo loads `/sec.ko` and mknods `/dev/sec` — TWRP does not
   need either.

For the actual TWRP build, use the TWRP minimal manifest instead
(section 6.1).


Both trees name the board `blade10_row_wifi`, consistent with the stock
`ProjectConfig.mk`.

### Searching for more ROMs

Search **both** names: `MT6589` for kernel/recovery/build-tree work (it is
the real platform code name, and has a far larger ecosystem), and `MT8125`
to find sibling devices on the same silicon — ASUS ME173x (whose kernel repo
is literally titled `[MT6589 - MT8125]`), Acer A1-810, Acer V370. `MT8389`
is another alias for the same chip.

---

## 8. Status and open items

Built and measured on 2026-10-18:

| Artefact | Size | Notes |
|---|---|---|
| `kernel/arch/arm/boot/zImage` | 3 563 488 B | LZMA, no `KALLSYMS_ALL` |
| `recovery.img` | 6 191 104 B | fits 6 291 456 with 100 352 B slack |
| zImage load address | `0x81608000` | matches `CFG_BOOTIMG_LOAD_ADDR` |
| ramdisk load address | `0x82500000` | matches `CFG_RAMDISK_LOAD_ADDR` |
| tags address | `0x81600100` | matches `CFG_BOOTARGS_ADDR` |
| ramdisk payload | gzip, no MTK header | see section 6.1 |

Not yet verified on hardware:

1. **Screen orientation.** The `android-4.4` branch cannot rotate, and the
   kernel framebuffer is 800x1280 while the device is normally held
   landscape. If the UI comes out sideways, one of the three options in
   section 4.3 is needed. This is the most likely thing to need work.
2. **MTK ramdisk header.** Section 6.1 explains why lk may or may not skip
   512 bytes. A one-command check against a stock recovery dump decides it.
3. Touch axis mapping for GT928 in recovery.
4. Backlight control in recovery (path and range are confirmed, behaviour is
   not).
5. Whether the stock kernel's `fb0` exists before TWRP's `on init` runs; if
   the symlink is created before mtkfb probes, the `on fs` re-assert covers
   it, but this is worth checking in `dmesg`.

B6000 support: `build-twrp.sh b6000` already works on the kernel side
(B6000 and B8000 share every relevant kernel setting - verified by diffing
`ProjectConfig.mk` for `CUSTOM_KERNEL_LCM`, `CUSTOM_KERNEL_TOUCHPANEL`,
`LCM_WIDTH/HEIGHT`, `MTK_LCM_PHYSICAL_ROTATION`, `MTK_EMMC_SUPPORT` and
`MTK_PLATFORM`, which are identical). A `twrp/device/lenovo/b6000/`
directory still needs to be written out.
