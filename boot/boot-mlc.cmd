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
