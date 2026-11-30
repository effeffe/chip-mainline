# SPDX-License-Identifier: GPL-2.0-or-later
# U-Boot boot script for the NTC CHIP: Arch Linux ARM on the NAND UBI volume,
# with the UBI partition in SLC mode.
#
# U-Boot's bootcmd has already run "ubi part UBI" and "ubifsmount ubi0:rootfs"
# when it sources this script (see configs/u-boot/nand-boot-slc.config).
#
# mtdparts= replaces the partitions from the device tree (Linux tries the
# command line first): same layout, with "slc" on rootfs. It must match the
# U-Boot build, which reads the same partition in SLC mode.
#
# After editing, rebuild the binary script on the CHIP:
#   mkimage -A arm -T script -C none -n "CHIP NAND boot (SLC)" -d /boot/boot.cmd /boot/boot.scr

# Single quotes: the parentheses must not reach the hush parser.
setenv bootargs 'console=ttyS0,115200 mtdparts=1c03000.nand-controller:4m(SPL),4m(SPL.backup),4m(U-Boot),4m(env),-(rootfs)slc ubi.mtd=rootfs root=ubi0:rootfs rootfstype=ubifs rw'

ubifsload ${kernel_addr_r} /boot/zImage-7.3.6-chip
ubifsload ${fdt_addr_r} /boot/dtbs/sun5i-r8-chip-7.3.6.dtb
bootz ${kernel_addr_r} - ${fdt_addr_r}
