# Filling the gaps in the 3.4.67 tree

`android_kernel_lenovo_b8000-new` (TeamYogaBlade2, a port of the bq Aquaris 5
kernel onto the Lenovo blade10 configuration) is the only tree found so far
whose kernel version matches the device: `3.4.67 #1 SMP PREEMPT Thu Sep 11
18:07:40 CST 2014`. Its `mediatek/config/blade10/ProjectConfig.mk` also matches
the unit exactly (`cm_hx8896a01_dsi_vdo` + `_boe`, `S7300` touch, 1280x800,
rotation 0), and `mediatek/custom/blade10/kernel/touchpanel/S7300/` holds the
project header that the 3.4.5 tree lacks.

It does not build out of the box. Three files are missing, all from the DFO
(Device Feature Option) subsystem:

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
cd ~/source/android_kernel_lenovo_b8000-new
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
  IMG=twrp/out/twrp-3.4.67-blade10.img ./twrp/build-stockkernel-twrp.sh
```

5,943,296 bytes, i.e. TWRP's *untrimmed* ramdisk, 348 KB of slack.

---

## Result: a kernel that boots, and one remaining defect

After these files are added the tree builds and the resulting kernel **boots on
the device**: the panel lights up, TWRP draws at 1280x800, USB/adb work. That
is the milestone this work was for.

Touch does not work. One real bug was found and fixed on the way
(`s7300_driver.c`, `tpd_probe()` powers the panel from VGP4 instead of VGP5 —
see `AGENTS.md` §11.2), which changed the controller's ATTN line from
permanently asserted to idle, but the data registers still read zero, so the
driver's RMI4 initialisation is incomplete for the S7300. `AGENTS.md` §11
records what was ruled out, including the fact that the shipping kernel cannot
be decompressed and therefore cannot be used as a reference.

For a device with working touch, use the image built on the **stock** 3.4.67
kernel (`twrp-otakernel-b8000f-full.img`).

## The kept change

```
mediatek/custom/common/kernel/touchpanel/S7300/s7300_driver.c
-       hwPowerOn(MT65XX_POWER_LDO_VGP4, VOL_2800, "TP");
+       hwPowerOn(MT65XX_POWER_LDO_VGP5, VOL_2800, "TP");
```

Everything else that was tried during the investigation (10 ms polling instead
of the EINT, removing the device reset, PDT/page-scan debug prints) was
reverted; those are documented in `AGENTS.md` §11 rather than left in the tree.
