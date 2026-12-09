# TWRP port for Lenovo Yoga Tablet 10 (B8000F, WiFi)

> 本文中的 `$KERNEL`/`$TWRP44`/`$SRC` 等变量含义见 [../android-go/b8000-work/docs/PATHS.md](../android-go/b8000-work/docs/PATHS.md)。

Target device: **Lenovo Yoga Tablet 10, B8000F (Wi-Fi only)**, MTK MT8125
(built as MT6589), Linux 3.4.5, eMMC.

The primary goal is a working TWRP **without disturbing the stock system**:
the `boot` partition and the stock boot flow are left completely untouched,
and TWRP is installed into the already-existing 6 MB `recovery` partition.

**Status: working.** Display, touch, adb and no watchdog reset, verified on
the device.

---

## 0. How this port works (read this first)

TWRP is installed into the 6 MB recovery partition; `boot` and the stock
system are left untouched. Two kernels are supported: the stock 3.4.67
`zImage` lifted from `stock_recovery.img`, and a kernel compiled from
`android_kernel_lenovo_b8000-new` (also 3.4.67). The current image uses the
compiled kernel.

The panel is a Himax HX8896-A01, driven as `cm_hx8896a01_dsi_vdo` through
MTK's KitKat "LCM auto detect" framework:

```
$ strings <stock kernel> | grep -E '8896|LCM Auto Detect'
cm_hx8896a01_dsi_vdo
cm_hx8896a01_dsi_vdo_boe
[LCM Auto Detect], we have %d lcm drivers built in
[LCM Specified]	[%s]
mtkfb_find_lcm_driver
```

and the bootloader passes it on the command line:

```
lcm=1-cm_hx8896a01_dsi_vdo fps=6002 lcm_type=1 pl_t=3455 lk_t=2041
```

That driver is in **neither** open-source drop:

* the 4.2.2 drop ships only `NT35521_N070ICN_GB1_V1`. It *does* have the
  KitKat display framework, including `disp_get_lcm_name_boot()` in
  `mediatek/kernel/drivers/video/disp_drv.c`, which parses `lcm=<n>-<name>`
  from the command line and looks the driver up by name
  (`disp_drv_get_lcm_driver()`, strcmp on `.name`). With the device's
  `lcm=1-cm_hx8896a01_dsi_vdo` and no driver of that name, the lookup
  returns NULL and nothing is drawn. **Adding a driver with the right
  `.name` is therefore sufficient** — `compare_id` is not needed on this
  path;
* the 4.4 drop has the right framework but does not ship the driver, and it
  does not compile either: `arch/arm/include/asm/setup.h` includes
  `mach/dfo_boot.h` and `mach/mt_devinfo.h`, neither of which exists
  anywhere in the package.

A locally built kernel therefore lights the backlight and then trips the MTK
watchdog about 30 s later. That was measured, not inferred: it happened with
our kernel plus the stock ramdisk, so the fault was on the kernel side.

Two more facts, established later from dumps of the running device:

* the kernel the device actually runs is **3.4.67** (2014-09-11), not the
  3.4.5 (2014-04-02) in the factory flashing package under `target_bin/`;
  `boot.img` and the OTA recovery carry the same kernel (md5 `dbaabbd1...`),
  and the factory 3.4.5 kernel is a different build (md5 `8c8cdbbd...`);
* TWRP boots fine on *both*, which means the 3.4.5 kernel and the 2014-09
  bootloader do speak the same protocol. The earlier failure was therefore
  the panel driver alone, not an ATAG/DFO mismatch — that possibility can be
  ruled out.

The image is assembled from:

| Part | Source |
|---|---|
| kernel | compiled 3.4.67 `zImage` (`SRC_ZIMAGE=...`), or the stock kernel extracted from `stock_recovery.img` (`SRC_IMG=...`) |
| ramdisk | TWRP's (section 4.6) |
| addresses | `0x10008000` / `0x11000000` / `0x10000100`, 2048-byte pages |

Build it with `./build-stockkernel-twrp.sh`.

Section 3 documents the 3.4.5 kernel work; it is superseded — that tree
cannot drive this panel. Its build script is archived at
`b8000-work/poc/kernel345/build-twrp.sh` and is not part of the TWRP build.

### Kernel from source

`android_kernel_lenovo_b8000-new` is a 3.4.67 port that matches the kernel
version the device runs. The public tree carries the two DFO stubs (commit
`d27d47768ac`), so it builds as-is; `kernel/mt6589-3.4.67-missing/` keeps a
reference copy. The resulting kernel boots with display, adb and working touch.

The panel works because that tree contains `cm_hx8896a01_dsi_vdo` — unlike the
Lenovo drops — and touch needed three separate fixes recorded in
`b8000-work/docs/archive/misc/LENOVO-SOURCE-NOTES.md` section 11.
`extract-stock-kernel.sh` documents the method used for the last one: the
shipping kernel can be decompressed (XZ at zImage+15156) and disassembled, so
its calibration constants were read out instead of guessed.

---

## 1. Repository layout

```
lenovo_b8000-twrp/
├── build-recovery.sh                  # drives `make recoveryimage`
├── build-stockkernel-twrp.sh          # kernel + ramdisk -> MTK recovery image
├── extract-stock-kernel.sh            # pull the stock kernel out of a recovery image
├── make-mtk-image.sh                  # repack into the format lk expects
├── pack-recovery.sh                   # validate + dd into the recovery slot
├── apply-twrp44-patches.sh            # apply patches/ to a freshly synced tree
├── slim-ramdisk.py                    # optional ramdisk trimming (SLIM=0 by default)
├── fbcolour.c                         # framebuffer colour-order probe
├── device/lenovo/b8000/
│   ├── BoardConfig.mk                 # TWRP board flags
│   ├── twrp.fstab                     # partition map (TWRP format)
│   ├── init.recovery.mt6589.rc        # fb0 symlink
│   ├── device.mk                      # stages the rc into the ramdisk
│   ├── omni_b8000.mk                  # product definition
│   ├── AndroidProducts.mk
│   ├── omni.dependencies
│   └── vendorsetup.sh
├── host-stubs/                        # java/javac/jar/dumpkey.py shims
├── kernel/
│   ├── twrp-kconfig-overlay           # the ONLY kernel-side change (3.4.5 tree)
│   ├── twrp-kconfig-diag
│   └── mt6589-3.4.67-missing/         # DFO stubs for the 3.4.67 tree
├── patches/                           # four fixes to the synced 4.4 tree
├── tools/
│   ├── mkimage                        # MTK image header tool (32-bit x86 ELF)
│   └── mkbootimg                      # host tool, so repacking needs no tree
└── README.md                          # this file
```

The 3.4.67 kernel itself is built with the MTK `makeMtk` wrapper from
`$KERNEL` (see `docs/FLASH-RULES.md` §7.1); the kernel-side files above are
the config overlay and the DFO stubs that tree needs.

The build tree lives outside this repo at `$TWRP44`
(synced from the TWRP minimal manifest, see section 6.4), with the manifest
repository at `$TWRP_MANIFEST`.

Community device trees surveyed during this port are listed in section 7.

---

## 2. Hardware facts (verified against this source tree)

| Item | Value | Source |
|---|---|---|
| SoC | MT8125, compiled as MT6589 | `ProjectConfig.mk`: `MTK_PLATFORM=MT6589` |
| Kernel | **Linux 3.4.67** (`#1 SMP PREEMPT Thu Sep 11 18:07:40 CST 2014`), ARMv7-A SMP 4-core, XZ-compressed zImage | `uname -a` in the device's own recovery; **not** the 3.4.5 in `kernel/Makefile`, which is an older build |
| Storage | eMMC, MBR + EBR, `CONFIG_MSDOS_PARTITION=y` | `partition_define.c` |
| Panel | **Himax HX8896-A01** (BOE), 1280x800 native, no rotation | `/data/misc/ProjectConfig.mk` from the stock `system.img`, plus `fb0` on the device; the copy in this repo names `NT35521_N070ICN_GB1_V1` at 800x1280/270 and is wrong for this unit |
| Touch | **S7300** (I2C, input subsystem) | `/data/misc/ProjectConfig.mk` from the stock image; the 3.4.67 tree carries the S7300 driver (`mediatek/custom/blade10/kernel/touchpanel/S7300/`) |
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
| `recovery` | 0 (raw) | `mmcblk0` + `0x2780000` | `0x2d80000` | 6 MB |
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

## 3. Kernel side (superseded — the 3.4.5 tree cannot drive this panel)

> **None of this is used by the TWRP build.** See section 0. It is kept
> because the technique is reusable and because the failure analysis was
> correct as far as it went — it simply could not fix the display, because
> the panel driver does not exist in either source drop.
>
> The 3.4.5 `build-twrp.sh` (archived at
> `b8000-work/poc/kernel345/build-twrp.sh`) still builds a kernel from that
> tree and still works, and `KERNEL_TREE=` lets it build the 4.4 drop instead
> (which fails on the missing headers). What it cannot do is produce a kernel
> that lights this panel.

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

`kernel/twrp-kconfig-overlay` contains three groups of entries.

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

This step is historical: the script lived in the Lenovo package repository
that was deleted on 2026-12-08. The script itself is archived at
`b8000-work/poc/kernel345/build-twrp.sh`; run it from a fresh copy of the
3.4.5 package if this path is ever needed again.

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

TWRP's `minuigraphics.c` hardcodes `open("/dev/graphics/fb0")`, but the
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
branch. A device that needs software rotation needs a patch to
`minuigraphics.c`, which this port does not have.

**Settled on the device with TWRP running:**

```
/sys/class/graphics/fb0/virtual_size     -> 1280,1600
/sys/class/graphics/fb0/stride           -> 2560
/sys/class/graphics/fb0/bits_per_pixel   -> 16
```

Reading that:

* stride 2560 bytes / 2 bytes per pixel (RGB565) = **1280 pixels per line**;
* `yres_virtual` is twice `yres` because minuitwrp double buffers, so the
  visible framebuffer is **1280x800, landscape**.

The device's *own* `ProjectConfig.mk` agrees. It is not the one in this repo
— that one describes a different variant. The real values are in
`target_bin/system.img` (the Lenovo flashing package whose `recovery.img` is
byte-identical to `stock_recovery.img`), at byte offset ~346,094,744:

```
LENOVO_BLADE10              = yes
MTK_PLATFORM                = MT6589
MTK_TABLET_HARDWARE         = mt8389
MTK_EMMC_SUPPORT            = yes
LCM_WIDTH                   = 1280
LCM_HEIGHT                  = 800
MTK_LCM_PHYSICAL_ROTATION   = 0
CUSTOM_KERNEL_LCM           = cm_hx8896a01_dsi_vdo cm_hx8896a01_dsi_vdo_boe
CUSTOM_LK_LCM               = cm_hx8896a01_dsi_vdo cm_hx8896a01_dsi_vdo_boe
CUSTOM_UBOOT_LCM            = cm_hx8896a01_dsi_vdo cm_hx8896a01_dsi_vdo_boe
CUSTOM_KERNEL_TOUCHPANEL    = S7300
CUSTOM_KERNEL_ACCELEROMETER = bma056
CUSTOM_KERNEL_ALSPS         = al3320x
```

`target_bin/lk.bin` also contains `[LK/LCM] lcm_init() enter` alongside both
panel driver names, so the panel's real initialisation happens in the
bootloader; that is why the stock kernel's own `lcm_init()` is nothing but a
power-on (verified by disassembly, see section 0).

So there is **no rotation involved at all**: the panel is natively 1280x800
landscape, mtkfb reports `MTK_FB_XRES`/`MTK_FB_YRES` directly with
`var->rotate == 0`, and the swap path in `mtkfb_check_var()` is never taken.

The tree in this repository claims `LCM_WIDTH=800`, `LCM_HEIGHT=1280`,
`MTK_LCM_PHYSICAL_ROTATION=270` and `CUSTOM_KERNEL_TOUCHPANEL=GT928`. None of
those describes this unit — section 0 explains the panel situation.

So `BoardConfig.mk` sets `DEVICE_RESOLUTION := 1280x800`, which is in the
branch's `LANDSCAPE` list. `ui.xml` then includes `landscape.xml` and the
assets come from `gui/devices/1280x800/res/`.

**How the wrong value presented, for future reference.** With the earlier
`800x1280` (portrait) theme, the UI came out undamaged, not stretched, but
confined to the left 800 px and clipped below 800 lines — exactly the
signature of a portrait asset set drawn into a landscape framebuffer. If a
port is reported as "sideways but not distorted", check
`/sys/class/graphics/fb0/virtual_size` first.

**Touch needs no adjustment.** TWRP derives pointer coordinates from the same
framebuffer geometry that it draws with, so changing the theme does not
change the mapping. Confirmed on the device.

One leftover to be aware of: the build does not clean
`TARGET_RECOVERY_ROOT_OUT/res/` when `DEVICE_RESOLUTION` changes, so a stale
`res/portrait.xml` survives a theme switch. `slim-ramdisk.py` drops it
explicitly.


### 4.4 Kernel image addresses

**Settled by the stock image.** A `recovery.img` extracted from Lenovo's
official flash package (`stock_recovery.img`, 5 376 000 bytes, gitignored -
copy it out of the package to re-run the checks below) has:

```
ANDROID! header
  kernel_addr   0x10008000      <- AOSP defaults
  ramdisk_addr  0x11000000
  tags_addr     0x10000100
  pagesize      2048
kernel  section  [MTK hdr "KERNEL"  ][zImage]
ramdisk section  [MTK hdr "RECOVERY"][cpio.gz]
```

Those are the generic AOSP values, not the `RIL_SIZE + offset` values from
`mediatek/custom/lenovo89_tb_x10_jb2/uboot/inc/configs/ubconfigs.h`
(`CFG_BOOTIMG_LOAD_ADDR = 0x81608000`, `CFG_RAMDISK_LOAD_ADDR = 0x82500000`).

They cannot be real DRAM addresses either way: this kernel's
`mediatek/platform/mt6589/kernel/core/Makefile.boot` sets
`zreladdr-y := 0x80008000`, so DRAM starts at `0x80000000` and `0x10008000`
is below it. The zImage is relocatable (`start = 0` in its header) and
decompresses itself to `0x80008000` regardless of where it was loaded.

Conclusion: lk ignores the header addresses and uses its own compile-time
constants, and Lenovo's build simply left mkbootimg at its defaults. The
final image therefore reproduces the stock header verbatim via
`make-mtk-image.sh`, which is zero-risk whatever lk actually does.

`UBOOT`'s `ubconfigs.h` is not authoritative for this device: the README in
this repository notes that "uboot had been phase out from jb", so lk is the
bootloader.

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

The recovery partition is 6 291 456 bytes (`mmcblk0p4`, confirmed with
`/proc/partitions` on the device). The stock kernel is 4 226 504 bytes of
zImage, which leaves roughly 2.06 MB for the ramdisk — and TWRP's stock
ramdisk is 2 623 982 bytes gzipped, so about 565 KB has to go.

With the compiled 3.4.67 kernel (3,942,256 B zImage) the image is
5,795,840 B and the ramdisk is used untrimmed (`SLIM=0`). The trimming below
applies to the stock-kernel fallback.

Recompression does not help: the stock kernel ships no LZMA or XZ initramfs
decoder (checked against the kernel binary: only gzip and LZO strings are
present), and LZO compresses worse than gzip.

Current budget:

| Item | Bytes |
|---|---|
| recovery partition | 6 291 456 |
| kernel, stock, MTK-wrapped | 4 227 016 |
| ramdisk, gzip, MTK-wrapped | 2 015 567 |
| **final image** | **6 246 400** (slack 45 056) |

Two layers of trimming are in play.

**Build switches** (in `BoardConfig.mk`, they stop files being produced):

| Switch | Removes |
|---|---|
| `TW_DISABLE_TTF := true` | `libft2.so` (321 KB) + the `.ttf` fonts (125 KB) |
| `BOARD_HAS_NO_REAL_SDCARD := true` | `parted` (339 KB) |
| `TW_NO_EXFAT := true` | `mkexfatfs`, `libexfat.so` (48 KB) |
| `TW_NO_EXFAT_FUSE := true` | `exfat-fuse` (98 KB) |

`TW_NO_EXFAT_FUSE` has its own switch: setting only `TW_NO_EXFAT` still
leaves `exfat-fuse` in `LOCAL_ADDITIONAL_DEPENDENCIES` and the build fails
with "No rule to make target 'exfat-fuse'".

**`slim-ramdisk.py`**, run by `build-stockkernel-twrp.sh`, which edits
the newc cpio stream in place. Editing in place matters: unpacking to a
directory and repacking loses inode numbers, uid/gid and mtimes unless done
as root, and this host has no root. The script only touches the entries it
lists; everything else keeps its original header bytes.

| Dropped | Why |
|---|---|
| `healthd` | TWRP reads `/sys/class/power_supply` itself; its two `init.rc` references are removed too |
| `dosfsck`, `mkdosfs`, `dosfslabel` | only reached from `gui/action.cpp:752`, guarded by `Path_Exists`. Cost: cannot format a card as FAT |
| `e2fsck`, `mke2fs`, `tune2fs`, `libext2_*` | ~174 KB. `recovery` does not link `libext2fs`; only these three tools do. Formatting still works via `make_ext4fs` (`libext4_utils`). Cost: the Repair menu item |
| `sepolicy`, `*_contexts` | only safe for a kernel built without SELinux (the 3.4.5 tree). The factory and 3.4.67 kernels load policy, so the current build keeps them (`SLIM=0`) |
| `erase_image`, `flash_image`, `dump_image` | MTK bml/mtd helpers; this is pure eMMC and TWRP writes images itself |
| `libutils`, `libbmlutils`, `libflashutils`, `libmmcutils`, `libusbhost` | nothing in the ramdisk resolves them |
| `res/portrait.xml` | stale artifact of the previous `DEVICE_RESOLUTION` |
| `keyboard1-4.png` → 64-colour palette | 260 KB → 102 KB of already-compressed PNG that gzip cannot touch; flat UI artwork, visually identical |
| `curtain.jpg` → quality 40 | 54 KB → 24 KB. It is drawn 1:1 at 1280x800 (`gui.cpp` `curtainSet()`), so it cannot be scaled down |

**`libdl.so` and `liblog.so` must stay.** No top-level binary has them in
`DT_NEEDED`, but `libc.so` itself does, so the linker needs them. The first
version of this script removed them; the dependency audit caught it.

**Two removals were wrong and were reverted after TWRP ran:**

* `pigz` — `twrpTar.cpp:853` forks it (`execlp("pigz", "pigz", "-", NULL)`)
  to compress backups, and `sbin/gzip`, `sbin/gunzip` and `sbin/unpigz` are
  symlinks into it. Without it, compressed backups fail silently.
* `toolbox` — the build points `sbin/ls`, `getprop`, `setprop`, `start`,
  `stop`, `restorecon`, `setenforce`, `chcon`, `runcon` and the
  `set/getsebool` pairs at toolbox, **not** at busybox. Removing it leaves
  12 dangling symlinks and takes `ls` out of the TWRP shell.

**2026-12-08 fixes (two real failures):**

* A **factory 4.4.2 kernel** with a `SLIM=1` ramdisk **boot-loops right after
  the logo**: the factory kernel has SELinux enabled and the slimmed ramdisk
  drops `/sepolicy`, so TWRP's `init` logs
  `SELinux: Failed to load policy; rebooting into recovery mode` and reboots.
  The earlier statement that "the stock kernel has `CONFIG_SECURITY=n`" only
  holds for the 3.4.5 tree built from source. The default is now `SLIM=0`.
* The ramdisk XZ stream must use **CRC32**: `xz` defaults to CRC64, which the
  kernel's XZ decoder does not support, and decompression failure looks the
  same (logo then reboot). The script now pins `xz -9 -C crc32 -T0`.

Because of those two, `build-stockkernel-twrp.sh` now ends with a
dangling-symlink audit of the cpio it just packed, and fails the build if any
remain.

Not fitted, and not planned: `/data` decryption. The device has full-disk
encryption on, which needs `TW_INCLUDE_CRYPTO` and `libcrypto.so` from
`external/openssl` — over a megabyte, against 45 KB of slack.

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

`pack-recovery.sh` handles this. Dry run by default, so nothing touches
the device unless `--flash` is passed:

```sh
./build-recovery.sh              # builds TWRP + device tree, needs a zImage
./build-stockkernel-twrp.sh      # <- the flashable image
```

`build-recovery.sh` still needs *some* zImage to exist because
`TARGET_PREBUILT_KERNEL` is set, but its kernel never reaches the device:
`build-stockkernel-twrp.sh` repacks the ramdisk with the kernel selected by
`SRC_ZIMAGE` or `SRC_IMG` (section 0). Use the 3.4.67 `zImage` from
`makeMtk` (see `docs/FLASH-RULES.md` §7.1), or point
`TARGET_PREBUILT_KERNEL` anywhere.

Flash `out/twrp-stockkernel-b8000f.img`.

What it does:

* refuses images larger than 6291456 bytes (the 6 MB partition),
* refuses anything that does not start with `ANDROID!`,
* warns when the payloads lack the MTK headers,
* writes to `/dev/block/mmcblk0` at byte offset `0x2780000`
  (`seek=80896` with `bs=512`).

### 6.1 The exact dd commands

**Why the partition offset is not the scatter address.** MTK's scatter /
partition table uses a logical address space where offset 0 is the preloader,
which on eMMC actually lives in hardware boot partition 1. The kernel's
dumchar driver therefore subtracts `MBR_START_ADDR` before touching the block
device:

```c
case USER:
    sprintf(dumchar_devices[i].actname, "/dev/block/mmcblk0");
    dumchar_devices[i].start_address = PartInfo[i].start_address - MBR_START_ADDR;
...
    pos = *f_pos + dev->start_address;
    vfs_read(fo->act_filp, buf, count, &pos);
```

`MBR_START_ADDR` is set at runtime from the `mbr` entry, i.e. `0x600000`.
So for every partition:

```
mmcblk0 offset = scatter address - 0x600000
```

The table below checks out contiguous end-to-end
(`offset + size == next offset` for every row), which is what confirms the
model:

| partition | scatter address | `mmcblk0` offset | `seek` @512 |
|---|---|---|---|
| `mbr` | `0x00600000` | `0x00000000` | 0 |
| `bootimg` | `0x02780000` | `0x02180000` | 68608 |
| **`recovery`** | **`0x02d80000`** | **`0x02780000`** | **80896** |
| `sec_ro` | `0x03380000` | `0x02d80000` | 93184 |
| `misc` | `0x03980000` | `0x03380000` | 105472 |
| `android` | `0x04780000` | `0x04180000` | 134144 |

**Get a root shell first.** This firmware has no `su`; on the Android side
root comes from the `iovyroot` exploit and every privileged command has to be
wrapped in it:

```sh
adb shell /data/local/tmp/iovyroot "dd if=/dev/block/mmcblk0 of=/sdcard/x.img ..."
```

From an already-running TWRP that is unnecessary — TWRP's `adbd` is root, so
plain `adb shell "..."` works. Flashing from inside TWRP is the easier route
and is what was used during bring-up.

**Back up the stock recovery first** (6 MB):

```sh
adb shell /data/local/tmp/iovyroot "dd if=/dev/block/mmcblk0 \
    of=/sdcard/stock-recovery-backup.img bs=512 skip=80896 count=12288"
adb pull /sdcard/stock-recovery-backup.img
```

`count=12288` is `6291456 / 512`.

**Flash TWRP:**

```sh
adb push out/twrp-stockkernel-b8000f.img /sdcard/twrp.img
adb shell /data/local/tmp/iovyroot "dd if=/sdcard/twrp.img \
    of=/dev/block/mmcblk0 bs=512 seek=80896 conv=notrunc"
```

`conv=notrunc` matters: without it `dd` truncates the block device.

**Verify the write landed** by reading back exactly the image length
(6 246 400 / 512 = 12199 sectors) and comparing:

```sh
adb shell /data/local/tmp/iovyroot "dd if=/dev/block/mmcblk0 bs=512 \
    skip=80896 count=12199 | md5sum"
md5sum out/twrp-stockkernel-b8000f.img
```

**Always double-check the offset before writing.** Writing at the wrong
offset can destroy `sec_ro`, `misc`, `logo` or `system`; the recovery
partition is only 6 MB wide.

### 6.2 Why `fastboot flash recovery` does not work

Two independent blockers, both visible in the LK sources in this tree.

**1. LK does not allow fastboot to write the recovery partition.**
`mediatek/custom/lenovo89_tb_x10_jb2/lk/inc/mt_partition.h`:

```c
struct part_name_map{
	char fb_name[32];        /* partition name used by fastboot */
	char r_name[32];         /* real partition name */
	char *partition_type;
	int partition_idx;
	int is_support_erase;    /* partition support erase in fastboot */
	int is_support_dl;       /* partition support download in fastboot */
};
```

`lk/partition.c` sets, for `recovery`, both flags to 0:

| partition | erase | download |
|---|---|---|
| `boot` | 1 | 1 |
| `system` | 1 | 1 |
| `cache` | 1 | 1 |
| `userdata` | 1 | 1 |
| **`recovery`** | **0** | **0** |
| `misc`, `logo`, `preloader`, `uboot`, ... | 0 | 0 |

**2. Getting into fastboot at all is impractical.**
`lk/init.c` `fastboot_trigger()` offers two routes:

```c
if (Check_RTC_PDN1_bit13()) { g_boot_mode = FASTBOOT; ... }   /* RTC flag */

while (get_timer(begin) < 50) {                               /* 50 ms window */
    if (mtk_detect_key(MT_CAMERA_KEY)) { g_boot_mode = FASTBOOT; ... }
}
```

The tablet has power and volume keys only; `mtk_kpd.h`'s wake-key list is
`{ KEY_ENDCALL, KEY_POWER }` and there is no camera key, so the key route is
unusable. The RTC route needs the running system to pre-set PDN1 bit 13
(normally `adb reboot bootloader`), and this kernel contains no code that
writes that bit.

`fastboot_oem_register()` is an empty function, so there is no OEM command
to work around either.

Enabling fastboot for `recovery` would mean patching LK and reflashing the
`uboot` partition. That is a bootloader-level change and a much larger risk
than writing a 6 MB partition at a known offset, so this port does not do it.

### 6.3 MTK 512-byte payload headers (resolved)

Confirmed from `stock_recovery.img` (extract it from Lenovo's official flash
package; it is gitignored): **both** payloads inside the Android boot image
carry MTK's `mkimage` header, not just the ramdisk.

```
kernel  section: magic 0x58881688, size 4225992, name "KERNEL",   then zImage
ramdisk section: magic 0x58881688, size 1144679, name "RECOVERY", then cpio.gz
```

Layout of one header: `u32 magic | u32 payload_size | char name[?]`, zero
padded (0xff after the name in this build) to 512 bytes. The ANDROID!
header's `kernel_size` / `ramdisk_size` include those 512 bytes, so
`kernel_size - 512 == hdr.size` holds for both.

**This wrap is mandatory.** The kernel cannot absorb it: `init/initramfs.c`
in this tree is unmodified 3.4 and would report `"junk in compressed
archive"` on a leading MTK header. So lk is the component that strips it, and
it must therefore be present.

`make-mtk-image.sh` produces the final image:

1. `mediatek/build/tools/mkimage <zImage> KERNEL`
2. `mediatek/build/tools/mkimage <ramdisk-recovery.img> RECOVERY`
3. `mkbootimg` with the stock header values from section 4.4

`mediatek/build/tools/mkimage` is a 32-bit x86 ELF, but it runs on this host
(the 32-bit runtime libraries it needs are present even though the 32-bit
*development* headers are not).

Verified structural match against the stock image:

| | stock | ours |
|---|---|---|
| magic / pagesize | `ANDROID!` / 2048 | same |
| header addresses | `0x10008000` / `0x11000000` / `0x10000100` | same |
| kernel MTK header | `KERNEL`, size = `ksize - 512` | same |
| ramdisk MTK header | `RECOVERY`, size = `rsize - 512` | same |
| ramdisk payload | gzip (`1f8b`) | same |
| zImage magic / start | `0x016f2818` / `0` (relocatable) | same |

### 6.4 Build tree

TWRP cannot be built standalone; it needs an Android 4.4 tree for
`build/`, `system/core`, `bionic` and `external/*`.

Do **not** try to assemble this by hand from the Lenovo source drops - both
of them are incomplete (see section 7.1). Use TWRP's own minimal manifest
instead, which is curated for exactly this purpose:

```
https://github.com/minimal-manifest-platform_manifest_twrp_omni
branch: twrp-4.4-deprecated
```

The manifest as published needs three corrections for this environment; they
live in a local copy of the manifest repo at
`$TWRP_MANIFEST` (three commits):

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
    https://github.com/minimal-manifest-platform_manifest_twrp_omni.git \
    $TWRP_MANIFEST
# ... apply the three corrections above to default.xml and commit ...

cd $SRC
mkdir twrp-4.4 && cd twrp-4.4
repo init -u $TWRP_MANIFEST -b twrp-4.4-deprecated \
          --repo-url=https://mirrors.tuna.tsinghua.edu.cn/git/git-repo \
          --no-repo-verify --depth=1
repo sync -j2 -c --no-tags --no-clone-bundle
```

`--depth=1` must be passed to `repo init`: `repo sync` has no `--depth` flag
in repo 2.69, and without it the full 2013-era history is fetched, which
stalls on `external/clang` and friends. Synced size: ~4.1 GB.

The synced tree needs four local fixes (three patch files); they are kept
here as patches and applied with:

```sh
TWRP_TREE=$PWD/twrp-4.4 ./apply-twrp44-patches.sh
```

| Patch | What it fixes |
|---|---|
| `patches/bootable-recovery.patch` | `TW_DATA_SDCARD_BIND`: B8000 has no separate internal FAT partition, so mount `usrdata` once at `/data` and bind `/data/media/0` at `/sdcard` |
| `patches/build-host-fcommon.patch` | GCC 10+ `-fno-common` vs old tentative definitions in `external/checkpolicy` |
| `patches/system-core-adb-payload.patch` | adb `MAX_PAYLOAD` 4 KB -> 1 MB (recovery transfers) |

The build tree is **not** kept in this repository (it is ~4.1 GB and
reproducible from the manifest). The `out/` artifacts it produces are also
not kept; `build-stockkernel-twrp.sh` accepts `SRC_RAMDISK=` for a saved
`ramdisk-recovery.img` and ships its own `tools/mkbootimg`, so repacking an
image does not need the tree at all.

### 6.5 Building

Everything environment-specific is handled by `build-recovery.sh`,
and the flashable image is assembled by `build-stockkernel-twrp.sh`:

```sh
./build-recovery.sh            # TWRP source tree -> recovery/root + ramdisk-recovery.img
./build-stockkernel-twrp.sh    # graft the kernel, repack, verify
```

`build-recovery.sh` also produces `recovery-mtk.img` (our kernel + full
TWRP ramdisk). It is an intermediate only: the ramdisk does not fit
alongside the larger stock kernel, and the flashable image is assembled by
`build-stockkernel-twrp.sh`.

Environment and device workarounds, all idempotent:

| Problem | Fix |
|---|---|
| `config.mk` demands a JDK `tools.jar`, `main.mk` parses `java -version`, and `Makefile` runs `java -jar dumpkey.jar` to build `res/keys` | `host-stubs/` provides `java`, `javac`, `jar` and `dumpkey.py`; `dumpkey` is reimplemented in Python (the format is ~40 lines of integer arithmetic) |
| `vendor/omni/sepolicy/sepolicy.mk` is hard-included whenever `CUSTOM_BUILD` is set, which `envsetup.sh` sets for any `omni_*` product | create a one-line stub |
| host tools are built `-m32` and this box has no 32-bit libc | `BUILD_HOST_64bit=1` |
| GCC 10+ defaults to `-fno-common`; old headers carry tentative definitions (`checkpolicy.h`'s `te_assertions`) | add `-fcommon` to `HOST_linux-x86.mk` |
| `roomservice.py` looks for `device/*/b8000` and a deps file | device dir is named `b8000`, with `omni.dependencies` containing `[]` |
| B8000 has no separate internal FAT partition; TWRP would list an empty internal storage | `TW_DATA_SDCARD_BIND` (`patches/bootable-recovery.patch`): mount `usrdata` once at `/data`, bind `/data/media/0` at `/sdcard` |
| stock adb `MAX_PAYLOAD` is 4 KB, very slow for recovery transfers | 1 MB payload (`patches/system-core-adb-payload.patch`) |

`make recoveryimage` stays Java-free: no Java source is compiled, so the
shims never have to emit a class file.

The build produces `recovery.img` (plain AOSP) and `recovery-mtk.img` (with
MTK payload headers). `build-stockkernel-twrp.sh` re-checks the same layout
on its own output, as described in section 6.3:

```
magic   ANDROID!
kernel  0x10008000  3564000 bytes   (512 B MTK header + zImage)
ramdisk 0x11000000  2624492 bytes   (512 B MTK header + cpio.gz)
tags    0x10000100
size    6193152 / 6291456 bytes  (slack 98304)
```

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
cloned to `$FACTORY_RAW` (4.1 GB,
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
(section 6.3).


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

**Working on the device as of 2026-10-28.**

| Artefact | Size | Notes |
|---|---|---|
| `out/twrp-stockkernel-b8000f.img` | 6 246 400 B | flash this; 45 056 B slack |
| kernel | 4 226 504 B | unmodified, lifted from `stock_recovery.img` |
| ramdisk (gzip) | 2 015 055 B | after `slim-ramdisk.py` |
| header addresses | `0x10008000` / `0x11000000` / `0x10000100` | matches the stock image |
| payload headers | `KERNEL` / `RECOVERY`, 512 B each | matches the stock image |

Verified on the device:

* boots to the TWRP UI, landscape 1280x800, fills the screen;
* touch maps correctly with no adjustment;
* `adb` enumerates and the shell has `ls`, `getprop`, `setprop`;
* no watchdog reset — the kernel owns the WDT;
* `/cache` (`mmcblk0p6`) mounts read-write.

Deliberately out of scope:

* **`/data` is encrypted.** Full-disk encryption is enabled on this unit, so
  TWRP cannot mount it; `mount -t ext4 /dev/block/mmcblk0p7 /data` returns
  `Invalid argument`. Supporting it needs `TW_INCLUDE_CRYPTO` plus
  `libcrypto.so` from `external/openssl`, which is over a megabyte against
  45 KB of slack. Consequences: no internal-storage backups, and TWRP
  settings do not persist across reboots. Backups need a microSD card
  (`/external_sd`, `mmcblk1p1`) or USB OTG.
* The Repair and format-as-FAT menu entries (section 4.6).

Open items:

1. **Stock recovery restore.** The stock system's `init.rc:1155` runs
   `flash_recovery` → `/system/etc/install-recovery.sh`, which writes
   `/system/recovery-from-boot.p` back over the recovery partition. TWRP
   renames that file to `.bak` (`twrp.cpp:330`) but only if it can mount
   `/system`. Check with

   ```
   adb shell "mount -t ext4 -o ro /dev/block/mmcblk0p5 /system && ls -l /system/recovery-from-boot.*"
   ```

   If only `.p` is present, rename it by hand. Note that checking before
   `/system` is mounted proves nothing — the glob simply fails.
2. **`/sdcard`.** `twrp.fstab` points it at `mmcblk0p8`, which does not exist
   here: the partition table stops at `p7` and internal storage lives under
   `/data/media`, which is encrypted anyway. The entry is dead until either
   decryption or `TW_INTERNAL_STORAGE_PATH` is sorted out.
3. **Backlight.** `TW_BRIGHTNESS_PATH` is
   `/sys/class/leds/lcd-backlight/brightness` with `TW_MAX_BRIGHTNESS 255`
   and the panel comes up lit, but the slider has not been exercised.

B6000: `device/lenovo/b6000/` still needs to be written out. The
relevant `ProjectConfig.mk` settings (`CUSTOM_KERNEL_LCM`,
`CUSTOM_KERNEL_TOUCHPANEL`, `LCM_WIDTH/HEIGHT`,
`MTK_LCM_PHYSICAL_ROTATION`, `MTK_EMMC_SUPPORT`, `MTK_PLATFORM`) are
identical between the two projects, but the B6000 runs the same stock 4.4
kernel, so the panel question from section 0 applies there too and has to be
checked against that unit's own `lcd=` command line.
