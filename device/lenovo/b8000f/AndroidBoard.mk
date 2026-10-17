# AndroidBoard.mk for Lenovo Yoga Tablet 10 (B8000F)
#
# Minimal board definition so that TWRP's build system can locate the
# device tree and the required fstab.

LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)

TARGET_RECOVERY_FSTAB := $(LOCAL_PATH)/twrp.fstab
