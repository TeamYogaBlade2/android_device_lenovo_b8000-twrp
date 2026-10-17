# BoardConfig for Lenovo Yoga Tablet 10 (B8000F, WiFi)
# Target: MT6589 (MT8125) / Linux 3.4.5 / eMMC / RGB565 framebuffer
#
# This is a TWRP device-tree fragment. It is consumed by a full Android 4.4
# ROM tree that provides system/core, bionic and external/*.

# --- Architecture --------------------------------------------------------
# MT6589 = Cortex-A7 quad, armeabi-v7a + NEON
TARGET_ARCH := arm
TARGET_ARCH_VARIANT := armv7-a-neon
TARGET_CPU_ABI := armeabi-v7a
TARGET_CPU_ABI2 := armeabi
TARGET_CPU_SMP := true
ARCH_ARM_HAVE_TLS_REGISTER := true
TARGET_BOARD_PLATFORM := mt6589
TARGET_BOOTLOADER_BOARD_NAME := blade10_row_wifi
TARGET_NO_BOOTLOADER := true
TARGET_SCREEN_DENSITY := 160
ALLOW_MISSING_DEPENDENCIES := true

DEVICE_PATH := device/lenovo/b8000f

# --- Kernel image layout (MTK values, NOT the generic AOSP ones) ---------
# The MTK lk/uboot on this device loads images at RIL_SIZE + offset with
# RIL_SIZE = 0x81600000 (see
# mediatek/custom/lenovo89_tb_x10_jb2/uboot/inc/configs/ubconfigs.h):
#   CFG_BOOTIMG_LOAD_ADDR = 0x81608000
#   CFG_RAMDISK_LOAD_ADDR = 0x816F0000
#   CFG_BOOTARGS_ADDR     = 0x81600100
# Note that a generic AOSP value such as 0x10000000 would be wrong here.
# These are documented for the pack-recovery.sh flow; TWRP itself does not
# consume BOARD_KERNEL_BASE because we ship a prebuilt kernel image.
BOARD_KERNEL_BASE := 0x81608000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_RAMDISK_OFFSET := 0x00F00000
BOARD_KERNEL_TAGS_OFFSET := 0x00000100
BOARD_MKBOOTIMG_ARGS += --base $(BOARD_KERNEL_BASE)
BOARD_MKBOOTIMG_ARGS += --ramdisk_offset $(BOARD_RAMDISK_OFFSET)
BOARD_MKBOOTIMG_ARGS += --tags_offset $(BOARD_KERNEL_TAGS_OFFSET)

# --- Partitions ---------------------------------------------------------
# Sizes come from the kernel partition table
# (mediatek/platform/mt6589/kernel/drivers/dum-char/partition_define.c):
#   bootimg  6 MB (6291456)
#   recovery 6 MB (6291456)
#   android  650 MB (681574400)
#   cache    126 MB (132120576)
#   usrdata  1 GB   (1073741824)
# NOTE: bootimg and recovery are raw MTK partitions accessed as an absolute
# byte offset into /dev/block/mmcblk0, not as mmcblk0pN slots, so they are
# not listed in twrp.fstab.
BOARD_FLASH_BLOCK_SIZE := 131072
BOARD_BOOTIMAGE_PARTITION_SIZE := 6291456
BOARD_RECOVERYIMAGE_PARTITION_SIZE := 6291456
BOARD_HAS_LARGE_FILESYSTEM := true
BOARD_SYSTEMIMAGE_PARTITION_TYPE := ext4
BOARD_USERDATAIMAGE_FILE_SYSTEM_TYPE := ext4

# --- Recovery ---
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/twrp.fstab

# UI
TW_THEME := landscape_hdpi
TW_NO_SCREEN_BLANK := true
TW_SCREEN_BLANK_ON_BOOT := false
# The stock LCM is mounted 270 degrees rotated (MTK_LCM_PHYSICAL_ROTATION=270)
TW_ROTATION := 270

# Framebuffer: mtkfb exposes RGB565 (16bpp) on /dev/fb0
RECOVERY_GRAPHICS_USE_LINELENGTH := true

# Input
BOARD_HAS_NO_SELECT_BUTTON := true
TW_ALWAYS_RMRF := true

# Backlight (MTK leds class)
TW_BRIGHTNESS_PATH := /sys/class/leds/lcd-backlight/brightness
TW_MAX_BRIGHTNESS := 255
TW_DEFAULT_BRIGHTNESS := 160

# Storage
RECOVERY_SDCARD_ON_DATA := true
TW_INTERNAL_STORAGE_PATH := /data/media
TW_INTERNAL_STORAGE_MOUNT_POINT := data
TW_EXTERNAL_STORAGE_PATH := /sdcard
TW_EXTERNAL_STORAGE_MOUNT_POINT := sdcard

# Do not use MTP: this 3.4 kernel's configfs/ffs support is incomplete
TW_NO_USB_STORAGE := true
TW_EXCLUDE_MTP := true
TW_EXCLUDE_SUPERSU := true

# Crypto: the stock ROM does not use FDE on this device
TW_INCLUDE_CRYPTO := false
TW_INCLUDE_JB_CRYPTO := false
TW_CRYPTO_SYSTEM_V1 := false
TW_EXCLUDE_ENCRYPTED_BACKUPS := true

# f2fs is not present in this 3.4 kernel
TARGET_USERIMAGES_USE_F2FS := false
TARGET_USERIMAGES_USE_EXT4 := true

# Misc
TW_NO_LEGACY_PROPS := true
TW_USE_TOOLBOX := true
TW_HAS_NO_RECOVERY_PARTITION := false
TW_FLASH_FROM_STORAGE := true
TW_DISABLE_TTF := false
