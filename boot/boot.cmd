# SPDX-License-Identifier: GPL-2.0-or-later
# U-Boot boot script for the NTC CHIP: Arch Linux ARM on the NAND UBI volume.
#
# U-Boot's bootcmd has already run "ubi part UBI" and "ubifsmount ubi0:rootfs"
# when it sources this script (see configs/u-boot/nand-boot.config).
#
# The UBI partition runs in SLC mode: the device tree marks rootfs with
# "slc-mode", and CHIP_defconfig reads it the same way. For the plain MLC
# opt-in use boot-mlc.cmd instead, with a U-Boot built with nand-boot-mlc.
#
# After editing, rebuild the binary script on the CHIP:
#   mkimage -A arm -T script -C none -n "CHIP NAND boot" -d /boot/boot.cmd /boot/boot.scr

# ubi.mtd=rootfs,0,10,0,1: reserve 10 PEBs per 1024 for bad blocks (third
# field) and enable fastmap (fifth; without it Linux scans every PEB and
# drops the fastmap it finds). In SLC mode UBI counts the whole chip in 2 MiB
# PEBs, twice its real blocks, so 10 reserves 40, the datasheet's 40 of 2048
# (the default 20 reserved 80). ubi.fm_autoconvert=1 lets UBI write a fastmap
# when it finds none, so U-Boot and Linux attach without scanning every PEB.
setenv bootargs console=ttyS0,115200 ubi.mtd=rootfs,0,10,0,1 ubi.fm_autoconvert=1 root=ubi0:rootfs rootfstype=ubifs rootflags=bulk_read rw

ubifsload ${kernel_addr_r} /boot/zImage-7.3.6-chip
ubifsload ${fdt_addr_r} /boot/dtbs/sun5i-r8-chip-7.3.6.dtb
bootz ${kernel_addr_r} - ${fdt_addr_r}
