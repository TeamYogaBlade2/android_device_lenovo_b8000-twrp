# Android.mk for the Lenovo Yoga Tablet 10 (B8000F) TWRP device tree
#
# Included from a full Android 4.4 ROM tree, e.g. by adding
#   DEVICE_PATH := device/lenovo/b8000f
# to the board's device makefiles.

LOCAL_PATH := $(call my-dir)
DEVICE_PATH := $(LOCAL_PATH)

TARGET_RECOVERY_DEVICE_DIRS += $(DEVICE_PATH)

# Kernel is not built from here; the zImage comes from the kernel repo.
# See pack-recovery.sh in the kernel repo for the image generation flow.

# Device-specific init rc files shipped into the recovery ramdisk.
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/init.recovery.mt6589.rc:recovery/root/init.recovery.mt6589.rc
