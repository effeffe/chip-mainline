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

# DIPs: U-Boot reads each DIP's 1-wire EEPROM and applies the matching
# /boot/dtbs/overlays/dip-<vendor>-<product>.dtbo to the DTB. Nothing happens
# without a DIP, or if its overlay file is missing.
fdt addr ${fdt_addr_r}
setenv extension_overlay_addr 0x43400000
setenv extension_overlay_cmd 'ubifsload ${extension_overlay_addr} /boot/dtbs/overlays/${extension_overlay_name}'
extension scan
extension apply all

# Arm the SoC watchdog (16 s) right before the kernel. The kernel has sunxi_wdt
# built in (configs/linux/chip.config): it finds the watchdog running and keeps
# it fed until userspace opens /dev/watchdog, so only a hang resets the board.
# Do not arm it for a kernel with sunxi_wdt as a module: nothing would feed it
# until the module loads, and the board would reset during boot.
# On sun5i the enable bit is dropped when it is written too soon after other
# watchdog writes (read back as set, then lost), so set the interval first and
# pause before enabling: mode = 16 s (0xb << 3) | reset | enable, reload key 0xa57.
mw.l 0x01c20c94 0x58
sleep 0.1
mw.l 0x01c20c90 0x14af
mw.l 0x01c20c94 0x5b
sleep 0.1
mw.l 0x01c20c94 0x5b
bootz ${kernel_addr_r} - ${fdt_addr_r}
