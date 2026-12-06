# BoardConfig.mk — Lenovo Yoga Tablet 10 (B8000F, WiFi)
# Target: MT6589 (MT8125), Linux 3.4.5, eMMC, RGB565 framebuffer
#
# Consumed by a TWRP 4.4 build tree
# (minimal-manifest-twrp/platform_manifest_twrp_omni, branch
# twrp-4.4-deprecated). See twrp/README.md.
#
# Every variable below was checked against the android-4.4 TWRP source; the
# ones that branch does not understand (TW_THEME, TW_ROTATION,
# TW_DEFAULT_BRIGHTNESS, BOARD_HAS_NO_SELECT_BUTTON) are deliberately absent.

# --- Architecture --------------------------------------------------------
TARGET_ARCH := arm
TARGET_ARCH_VARIANT := armv7-a-neon
TARGET_CPU_ABI := armeabi-v7a
TARGET_CPU_ABI2 := armeabi
TARGET_CPU_SMP := true
# MT6589 is a quad-core Cortex-A7. bionic's arch-arm/arm.mk requires one of
# its known values and rejects an empty one.
TARGET_CPU_VARIANT := cortex-a7
ARCH_ARM_HAVE_TLS_REGISTER := true
TARGET_BOARD_PLATFORM := mt6589
TARGET_BOOTLOADER_BOARD_NAME := blade10_row_wifi
TARGET_NO_BOOTLOADER := true
TARGET_SCREEN_DENSITY := 160
ALLOW_MISSING_DEPENDENCIES := true

# Build everything with GCC. This tree has no external/clang or
# prebuilts/clang (they are 3 GB of toolchain that a recovery-only build does
# not need), and WITHOUT_CLANG makes build/core/binary.mk drop LOCAL_CLANG.
WITHOUT_CLANG := true
# build/core/binary.mk adds libcompiler_rt-extras to every device build.
# That module is clang-only, and its sole function (__mulodi4) is only needed
# by -ftrapv code, which nothing here uses. This switch is the official way to
# skip it.
WITHOUT_LIBCOMPILER_RT := true

DEVICE_PATH := device/lenovo/b8000

# --- Recovery UI ---------------------------------------------------------
# TWRP 4.4 has no runtime rotation support whatsoever; it ships fixed asset
# sets selected by DEVICE_RESOLUTION, so this has to match the framebuffer
# geometry exactly.
#
# The panel scans 800x1280 natively (LCM_WIDTH=800, LCM_HEIGHT=1280) but is
# mounted rotated 270 degrees, and mtkfb reflects that through check_var():
#
#     case 90: case 270:
#         var->xres = MTK_FB_YRES;      // 1280
#         var->yres = MTK_FB_XRES;      // 800
#
# so the framebuffer TWRP opens is 1280x800, landscape.  Measured on the
# device: with a 800x1280 (portrait) theme the UI rendered undamaged but
# left-aligned and clipped, i.e. 800 px wide inside 1280 and 1280 px tall
# inside 800 -- exactly the signature of a portrait asset set on a landscape
# framebuffer.
#
# 1280x800 is in TWRP 4.4's LANDSCAPE asset list (gui/Android.mk), which
# pulls gui/devices/landscape/res/landscape.xml plus
# gui/devices/1280x800/res/.  Touch coordinates need no adjustment: TWRP
# derives them from the same framebuffer geometry that it draws with.
DEVICE_RESOLUTION := 1280x800

# mtkfb initialises the framebuffer with bits_per_pixel = 16 and RGB565
# offsets (mtkfb.c), which is TWRP's default GGL_PIXEL_FORMAT_RGB_565. Do
# not define RECOVERY_BGRA or RECOVERY_RGBX.
RECOVERY_GRAPHICS_USE_LINELENGTH := true
TW_NO_SCREEN_BLANK := true
TW_SCREEN_BLANK_ON_BOOT := false

# --- Backlight -----------------------------------------------------------
# LED class device name comes from the generated customer leds table
# (mediatek/custom/out/lenovo89_tb_x10_jb2/kernel/leds/cust_leds.c:
#  {"lcd-backlight", ...}). Max level is 255 (LED_FULL in leds.c).
TW_BRIGHTNESS_PATH := /sys/class/leds/lcd-backlight/brightness
TW_MAX_BRIGHTNESS := 255

# --- Storage -------------------------------------------------------------
# /sdcard is the usrdata partition itself (mmcblk0p7), not the /data/media
# directory -- this device has no separate internal FAT partition, and the
# stock 4.4 fstab's mmcblk0p8 does not exist here.
#
# TW_DATA_SDCARD_BIND (patched into bootable/recovery, see Setup_Data_Media)
# makes TWRP mount mmcblk0p7 exactly once, at /data, and then bind-mount it at
# /sdcard.  That gives a single "Internal Storage" entry in Select Storage.
#
# RECOVERY_SDCARD_ON_DATA must NOT be set: bootable/recovery/Android.mk tests
# `ifneq ($(RECOVERY_SDCARD_ON_DATA),)`, i.e. any non-empty value -- even
# `false` -- defines it and forces the old /data/media + /emmc layout.
TW_DATA_SDCARD_BIND := true
TW_INTERNAL_STORAGE_PATH := /data/media
TW_INTERNAL_STORAGE_MOUNT_POINT := data
TW_EXTERNAL_STORAGE_PATH := /sdcard
TW_EXTERNAL_STORAGE_MOUNT_POINT := sdcard

# --- Recovery fstab ------------------------------------------------------
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/twrp.fstab

# --- Kernel image layout (MTK values, NOT the generic AOSP ones) ---------
# The MTK lk/uboot loads images at RIL_SIZE + offset with
# RIL_SIZE = 0x81600000
# (mediatek/custom/lenovo89_tb_x10_jb2/uboot/inc/configs/ubconfigs.h):
#   CFG_BOOTIMG_LOAD_ADDR = 0x81608000
#   CFG_RAMDISK_LOAD_ADDR = 0x81F00000
#   CFG_BOOTARGS_ADDR     = 0x81600100
#
# mkbootimg computes <addr> = base + <offset>, and the kernel offset defaults
# to 0x8000, so the base must be RIL_SIZE itself (0x81600000), not
# CFG_BOOTIMG_LOAD_ADDR.
# TWRP itself does not consume these (we ship a prebuilt kernel), but they
# document how recovery.img must be packed by twrp/pack-recovery.sh.
BOARD_KERNEL_BASE := 0x81600000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_RAMDISK_OFFSET := 0x00F00000
BOARD_KERNEL_TAGS_OFFSET := 0x00000100

# mkbootimg only applies the offsets if they are passed explicitly.
BOARD_MKBOOTIMG_ARGS += --ramdisk_offset $(BOARD_RAMDISK_OFFSET)
BOARD_MKBOOTIMG_ARGS += --tags_offset $(BOARD_KERNEL_TAGS_OFFSET)

# TWRP does not build a kernel; it packs the prebuilt zImage produced by
# ./build-twrp.sh in the kernel repo. twrp/build-recovery.sh copies it here.
TARGET_PREBUILT_KERNEL := $(DEVICE_PATH)/prebuilt/zImage
BOARD_KERNEL_IMAGE_NAME := zImage

# --- Partitions ----------------------------------------------------------
# Sizes from
# mediatek/platform/mt6589/kernel/drivers/dum-char/partition_define.c.
# bootimg and recovery are raw MTK partitions reached as an absolute byte
# offset into /dev/block/mmcblk0, so they are not in twrp.fstab.
BOARD_FLASH_BLOCK_SIZE := 131072
BOARD_BOOTIMAGE_PARTITION_SIZE := 6291456
BOARD_RECOVERYIMAGE_PARTITION_SIZE := 6291456
BOARD_HAS_LARGE_FILESYSTEM := true
BOARD_SYSTEMIMAGE_PARTITION_TYPE := ext4
BOARD_USERDATAIMAGE_FILE_SYSTEM_TYPE := ext4

# --- Features ------------------------------------------------------------
TARGET_USERIMAGES_USE_EXT4 := true
# No f2fs in a 3.4 kernel.
TARGET_USERIMAGES_USE_F2FS := false

# The stock ROM does not use FDE, and the kernel has no SELinux.
TW_INCLUDE_CRYPTO := false
TW_INCLUDE_JB_CRYPTO := false
TW_EXCLUDE_ENCRYPTED_BACKUPS := true

# configfs/ffs in this 3.4 tree is not dependable for MTP or UMS, but adb
# still works: MTK's g_android #includes f_fs.c directly.
TW_NO_USB_STORAGE := true
TW_EXCLUDE_MTP := true
TW_EXCLUDE_SUPERSU := true

# This tree's userspace predates the legacy-property bridge; turning the
# bridge off avoids the /dev/__properties__ rename dance in twinstall.cpp.
TW_NO_LEGACY_PROPS := true

# Use busybox, not toolbox. This is what the twrp-4.4-deprecated manifest is
# set up for: it deliberately comments out external/mksh, and TWRP's
# prebuilt/Android.mk only pulls in mksh when TW_USE_TOOLBOX is true.
# external/busybox is part of the manifest and provides busybox-full.links.
TW_USE_TOOLBOX := false
TW_ALWAYS_RMRF := true

# --- Size trimming (6 MiB recovery partition) -----------------------------
# Each of these removes a sizeable binary from the ramdisk:
#   TTF off        -> libft2.so (321 KB) + RobotoCondensed-Regular.ttf (125 KB)
#   no real sdcard -> parted (339 KB)
#   no exfat       -> mkexfatfs, exfat-fuse, libexfat.so (146 KB)
TW_DISABLE_TTF := true
BOARD_HAS_NO_REAL_SDCARD := true
TW_NO_EXFAT := true
# exfat-fuse is gated by its own switch; without this the recovery module
# still lists it as a dependency and the build fails.
TW_NO_EXFAT_FUSE := true

# There is a recovery partition, but TWRP cannot address it through the
# fstab (raw offset access only). Leave this false so TWRP does not hide
# any UI; flashing is handled out of band by twrp/pack-recovery.sh.
TW_HAS_NO_RECOVERY_PARTITION := false
