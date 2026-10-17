# device.mk — files shipped into the recovery ramdisk

LOCAL_PATH := device/lenovo/b8000f

# init rc for this SoC.
#
# AOSP 4.4's build/core/Makefile builds the recovery ramdisk like this:
#     cp -R $(TARGET_ROOT_OUT) $(TARGET_RECOVERY_OUT)
#     rm -f $(TARGET_RECOVERY_ROOT_OUT)/init*.rc
#     cp -f $(recovery_initrc) $(TARGET_RECOVERY_ROOT_OUT)/
#     -cp $(TARGET_ROOT_OUT)/init.recovery.*.rc $(TARGET_RECOVERY_ROOT_OUT)/
# so init.recovery.*.rc files must be staged into the MAIN ramdisk root
# ("root/..." below), not into "recovery/root/...". The 4.4 Makefile has no
# support for a recovery/root/ destination at all.
#
# TWRP's etc/init.rc starts with:
#     import /init.recovery.${ro.hardware}.rc
# and ro.hardware is derived by init from /proc/cpuinfo's "Hardware" line.
# This kernel's machine descriptor is MACHINE_START(MT6589, "MT6589")
# (mediatek/platform/mt6589/kernel/core/core.c), so the value is the
# upper-case "MT6589". Some MTK bootloaders instead pass
# androidboot.hardware=mt6589 on the kernel command line, which yields the
# lower-case form. Ship both names with identical content; whichever one
# matches is imported, the other is ignored.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/init.recovery.mt6589.rc:root/init.recovery.mt6589.rc \
    $(LOCAL_PATH)/init.recovery.mt6589.rc:root/init.recovery.MT6589.rc
