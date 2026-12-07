# Filling the gaps in the 3.4.67 tree

`android_kernel_lenovo_b8000-new` (TeamYogaBlade2, a port of the bq Aquaris 5
kernel onto the Lenovo blade10 configuration) is the only tree found so far
whose kernel version matches the device: `3.4.67 #1 SMP PREEMPT Thu Sep 11
18:07:40 CST 2014`. Its `mediatek/config/blade10/ProjectConfig.mk` also matches
the unit exactly (`cm_hx8896a01_dsi_vdo` + `_boe`, `S7300` touch, 1280x800,
rotation 0), and `mediatek/custom/blade10/kernel/touchpanel/S7300/` holds the
project header that the 3.4.5 tree lacks.

**Status: the public tree now has these files** (commit `d27d47768ac`,
"mt6589: supply the missing DFO pieces so blade10 builds"), so a fresh clone
builds as-is. The copies here are a reference for what was missing and why;
you do not need to install them again.

Originally it did not build out of the box. Three files were missing, all from
the DFO (Device Feature Option) subsystem:

| File | Goes to |
|---|---|
| `mach/dfo_boot.h` | `mediatek/platform/mt6589/kernel/core/include/mach/` |
| `dfo_stub.c` | `mediatek/kernel/kernel/`, plus `obj-y += dfo_stub.o` in that directory's `Makefile` |

`mach/dfo_boot_default.h` is **not** missing: the build generates it into
`out/target/product/blade10/obj/KERNEL_OBJ/include/mach/`. Do not add one --
it contains the table *definition* and adding a second copy breaks the build
(`unknown type name 'tag_dfo_boot'`).

`dfo_boot.h` only has to provide `tag_dfo_boot`, used as a member of the tag
union in `arch/arm/include/asm/setup.h` and indexed as `->name[j]` /
`->value[j]`. `dfo_query()` is called for real by
`mediatek/kernel/drivers/eccci/ccci_dfo.c`; returning -1 means "no DFO value"
and every caller keeps its compiled-in default.

## Build

```sh
cd $KERNEL
export PATH=$PWD/prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.6/bin:$PATH
./makeMtk -t -o=TARGET_BUILD_VARIANT=user blade10 n k
```

Roughly 15 minutes cold. Output:
`out/target/product/blade10/obj/KERNEL_OBJ/arch/arm/boot/zImage`
(3,404,768 bytes, XZ-compressed -- `piggy.xzkern`, the same compression the
shipped 3.4.67 kernel uses).

Sanity checks on the result:

```
strings vmlinux | grep 'Linux version'     -> 3.4.67
strings vmlinux | grep -E '^cm_hx8896a01_dsi_vdo(_boe)?$'
strings vmlinux | grep -x s7300
```

MTK's size guard also has to hold:
`Image + zImage - 0x8000 < CONFIG_RAMDISK_OFFSET (0xF00000)`.
Here 10,324,612 + 3,404,768 - 32,768 = 13,696,612, i.e. 2 MB to spare.

## Package as TWRP

```sh
SRC_ZIMAGE=<tree>/.../arch/arm/boot/zImage SLIM=0 \
  IMG=out/twrp-3.4.67-blade10.img ./build-stockkernel-twrp.sh
```

5,943,296 bytes, i.e. TWRP's *untrimmed* ramdisk, 348 KB of slack.

---

## Result: a kernel that boots, displays and has working touch

After these files are added the tree builds and the resulting kernel is fully
usable on the device: the panel lights up at 1280x800, USB/adb work, and touch
tracks the finger accurately.

Getting there took three separate fixes, all in the S7300 touch driver:

| Fix | File |
|---|---|
| Poll the chip at 10 ms instead of waiting for the attention interrupt, which never reaches the CPU | `mediatek/custom/common/kernel/touchpanel/S7300/s7300_driver.c` |
| Use the vendor's calibration matrix `{2382,0,0,0,2618,0,0,0}` instead of the inherited `{1279,...}` that halved both axes | `mediatek/custom/blade10/kernel/touchpanel/S7300/tpd_custom_s7300.h` |
| Power stays on VGP4 2.8 V + VGP6 1.8 V, as the vendor does — a detour through VGP5 was wrong for this unit and has been reverted | same `.c` |

`AGENTS.md` section 11 has the full story, including how the calibration
constants were read out of the shipping kernel by decompressing its zImage
(`twrp/extract-stock-kernel.sh`) and disassembling `tpd_local_init`.

Built zImage: 3.4 MB, XZ-compressed like the vendor kernel, and the MTK size
guard passes with 2 MB to spare. With TWRP's untrimmed ramdisk the image is
5,943,296 bytes.

A kernel built on the **vendor** 3.4.67 kernel remains available as
`twrp-otakernel-b8000f-full.img` and is the conservative choice.
