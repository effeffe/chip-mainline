# SPDX-License-Identifier: GPL-2.0-or-later
# U-Boot boot script for the NTC CHIP, plain MLC opt-in: Arch Linux ARM on a
# UBI that uses the whole MLC partition (8 GiB on the Hynix NAND), with no
# protection against paired-page corruption on power loss.
#
# Needs a U-Boot built with configs/u-boot/nand-boot-mlc.config, which has
# already run "ubi part UBI" and "ubifsmount ubi0:rootfs" on the MLC layout.
#
# mtdparts= replaces the device tree partitions (Linux tries the command line
# first) with the same layout without "slc", and ubi.allow_mlc=1 lets UBI
# attach it (LOCAL patch; without it UBI refuses plain MLC, as upstream does).
#
# After editing, rebuild the binary script on the CHIP:
#   mkimage -A arm -T script -C none -n "CHIP NAND boot (MLC)" -d /boot/boot.cmd /boot/boot.scr

# Single quotes: the parentheses must not reach the hush parser.
setenv bootargs 'console=ttyS0,115200 mtdparts=1c03000.nand-controller:4m(SPL),4m(SPL.backup),4m(U-Boot),4m(env),-(rootfs) ubi.allow_mlc=1 ubi.mtd=rootfs root=ubi0:rootfs rootfstype=ubifs rootflags=bulk_read rw'

ubifsload ${kernel_addr_r} /boot/zImage-7.3.6-chip
ubifsload ${fdt_addr_r} /boot/dtbs/sun5i-r8-chip-7.3.6.dtb
bootz ${kernel_addr_r} - ${fdt_addr_r}
