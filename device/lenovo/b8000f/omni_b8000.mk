# omni_b8000.mk — product definition for the TWRP-only build
#
# Deliberately minimal: this product exists to build `recoveryimage`, so it
# inherits only what the AOSP 4.4 build system needs to compute
# PRODUCT_NAME/PRODUCT_DEVICE and the recovery ramdisk contents. It does not
# inherit vendor/omni/config/common.mk, because that pulls in system-side
# copy rules (bootanimation, backuptool, init.d scripts) that a recovery-only
# build has no use for and that would add a large vendor repo dependency.

$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base.mk)
$(call inherit-product, device/lenovo/b8000f/device.mk)

PRODUCT_NAME := omni_b8000
PRODUCT_DEVICE := b8000f
PRODUCT_BRAND := Lenovo
PRODUCT_MODEL := Lenovo B8000-F
PRODUCT_MANUFACTURER := Lenovo

# The device reports itself as b8000; keep prop-based tooling happy.
PRODUCT_BUILD_PROP_OVERRIDES += \
    PRODUCT_NAME=b8000 \
    TARGET_DEVICE=b8000 \
    PRIVATE_BUILD_DESC="b8000-user 4.4.2 KOT49H 229 release-keys"

BUILD_FINGERPRINT := Lenovo/LenovoB8000-F/b8000:4.4.2/KOT49H/B8000_A442_001_028_141219_WW_W:user/release-keys

# Recovery must not try to enforce SELinux: this 3.4 kernel is built without
# CONFIG_SECURITY, and TWRP 4.4 expects permissive behaviour anyway.
ADDITIONAL_DEFAULT_PROPERTIES += \
    ro.secure=0 \
    ro.adb.secure=0 \
    ro.debuggable=1
