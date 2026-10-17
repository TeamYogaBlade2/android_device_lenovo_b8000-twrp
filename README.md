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
    └── device/lenovo/b8000f/
        ├── BoardConfig.mk               # TWRP board flags
        ├── twrp.fstab                   # partition map (TWRP format)
        ├── init.recovery.mt6589.rc      # fb0 symlink + devtmpfs
        ├── Android.mk                   # copies the rc into the ramdisk
        └── AndroidBoard.mk              # minimal board definition
```

The TWRP source itself lives outside this repo at
`/home/aa/source/twrp-android-4.4` (branch `android-4.4`).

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

### eMMC partition map

Raw (non-MBR) partitions, from
`mediatek/platform/mt6589/kernel/drivers/dum-char/partition_define.c`:

| Name | Offset | Size |
|---|---|---|
| `bootimg` | `0x2780000` | 6 MB |
| `recovery` | `0x2d80000` | 6 MB |
| `misc` | `0x3980000` | 0.5 MB |
| `logo` | `0x3a00000` | 3 MB |

MBR partitions (from `MBR_EBR_px` / `recovery.fstab`):

| Mount | Device |
|---|---|
| `/system` | `/dev/block/mmcblk0p3` |
| `/cache` | `/dev/block/mmcblk0p4` |
| `/data` | `/dev/block/mmcblk0p5` |
| `/sdcard` | `/dev/block/mmcblk0p6` |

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

### 3.2 The overlay

`twrp/kernel/twrp-kconfig-overlay` contains exactly seven entries:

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
the stock kernel by these seven symbols and nothing else.

Note on `CONFIG_USB_FUNCTIONFS`: MTK's `drivers/usb/gadget/android.c`
`#include`s `f_fs.c` directly, so FunctionFS is already compiled in. The
symbol is declared explicitly anyway for clarity and future-proofing.

### 3.3 Non-interactive kconfig

```sh
script -qec "make -j$(nproc) zImage modules" /dev/null < /dev/null
```

`script` allocates a pty, satisfying `check_stdin()`. Every prompt then falls
back to its default, which is correct because the overlay sets the TWRP
symbols explicitly.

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

---

## 4. TWRP side

### 4.1 `twrp.fstab`

Note the filename: TWRP's `twrp.cpp` renames `/etc/twrp.fstab` to
`/etc/recovery.fstab` at startup, so the device tree file must be named
`twrp.fstab`.

```
/boot        emmc   /dev/block/mmcblk0boot0
/recovery    emmc   /dev/block/mmcblk0boot0
/system      ext4   /dev/block/mmcblk0p3
/cache       ext4   /dev/block/mmcblk0p4
/data        ext4   /dev/block/mmcblk0p5
/sdcard      vfat   /dev/block/mmcblk0p6   flags=storage;display="SD card";storage
/external_sd vfat   /dev/block/mmcblk1p1  flags=storage;display="External SD";storage;removable
/usb_otg     vfat   auto                   flags=storage;display="USB OTG";storage;removable
```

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
`bits_per_pixel = 16` and RGB565 offsets
(`mtkfb.c:3075-3077`), which is exactly TWRP's `GGL_PIXEL_FORMAT_RGB_565`.

### 4.3 Rotation

The stock LCD is mounted rotated 270 degrees
(`MTK_LCM_PHYSICAL_ROTATION=270`), so `BoardConfig.mk` sets
`TW_ROTATION := 270`. If the touch axes come out swapped on device, try
`0` / `90` / `180` — this is the one setting expected to need tuning.

### 4.4 Features deliberately disabled

| Flag | Reason |
|---|---|
| `TW_INCLUDE_CRYPTO := false` | the stock ROM does not use FDE |
| `TW_EXCLUDE_MTP := true` | configfs/ffs in this 3.4 tree is not reliable |
| `TW_NO_USB_STORAGE := true` | same |
| `TARGET_USERIMAGES_USE_F2FS := false` | no f2fs in a 3.4 kernel |
| `TW_EXCLUDE_ENCRYPTED_BACKUPS := true` | follows from no crypto |

adb still works: FunctionFS is compiled into `g_android` (see 3.2).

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

The `recovery` partition is a raw MTK partition at byte offset `0x2d80000`,
size 6 MB. It is **not** an MBR slot, so there is no `mmcblk0pN` for it.

```sh
# 1. build the kernel
./build-twrp.sh b8000f

# 2. build TWRP in the ROM tree (see below), producing recovery.img

# 3. write ONLY the recovery partition
adb shell "dd if=/sdcard/recovery.img of=/dev/block/mmcblk0 \
    bs=512 seek=$((0x2d80000 / 512)) conv=notrunc"
```

`boot`, `system`, `data` are never written.

### Building TWRP itself

TWRP cannot be built standalone; it needs a full Android 4.4 tree for
`system/core`, `bionic` and `external/*`. With such a tree:

```sh
cp -a twrp/device/lenovo/b8000f <rom-tree>/device/lenovo/b8000f
cd <rom-tree>
source build/envsetup.sh
lunch <your_device>-userdebug
make recoveryimage
```

---

## 7. Known open items

1. `TW_ROTATION` needs on-device tuning (candidates: 270 / 0 / 90 / 180).
2. Touch axis mapping for GT928 in recovery is unverified.
3. Backlight path `/sys/class/leds/lcd-backlight/brightness` is a guess;
   confirm against `mediatek/custom/lenovo89_tb_x10_jb2/kernel/leds/`.
4. The 6 MB `recovery` partition may be tight for the full TWRP ramdisk;
   if `recovery.img` exceeds it, trim the theme or drop fonts.
5. B6000 support: `build-twrp.sh b6000` already works on the kernel side
   (B6000 and B8000 share every relevant kernel setting — verified by
   diffing `ProjectConfig.mk` for `CUSTOM_KERNEL_LCM`,
   `CUSTOM_KERNEL_TOUCHPANEL`, `LCM_WIDTH/HEIGHT`,
   `MTK_LCM_PHYSICAL_ROTATION`, `MTK_EMMC_SUPPORT` and `MTK_PLATFORM`,
   which are identical). A `twrp/device/lenovo/b6000/` directory still needs
   to be written out.
