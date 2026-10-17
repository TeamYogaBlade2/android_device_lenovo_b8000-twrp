# BoardConfig for Lenovo Yoga Tablet 10 (B8000F, WiFi)
# Target: MT6589 (MT8125) / Linux 3.4.5 / eMMC / RGB565 framebuffer
#
# This is a TWRP device-tree fragment. It is consumed by a full Android 4.4
# ROM tree that provides system/core, bionic and external/*.

TARGET_ARCH := arm
TARGET_ARCH_VARIANT := armv7-a-neon
TARGET_CPU_ABI := armeabi-v7a
TARGET_CPU_ABI2 := armeabi
TARGET_CPU_SMP := true
ARCH_ARM_HAVE_TLS_REGISTER := true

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
