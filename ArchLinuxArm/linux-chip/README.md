# linux-chip

An Arch Linux ARM kernel package for the CHIP, cross-compiled on an x86_64 PC:
Linux 7.3.6 with `../../patches/linux`, Arch Linux ARM's `linux-armv7`
configuration (`config.alarm`) and `../../configs/linux/chip.config`. It
replaces `linux-armv7`, which can't boot from the CHIP's NAND, and installs:

| File                             | What                                              |
|----------------------------------|---------------------------------------------------|
| `/boot/zImage`                   | the kernel                                        |
| `/boot/dtbs/sun5i-r8-chip.dtb`   | the board DTB, with symbols for the DIP overlays  |
| `/boot/dtbs/overlays/dip-*.dtbo` | the DIP overlays, applied by U-Boot when a DIP is found |
| `/boot/boot.cmd`, `/boot/boot.scr` | `../../boot/boot.cmd` (SLC mode) loading the two files above |
| `/usr/lib/modules/7.3.6-1-chip/` | the modules                                       |

No initramfs is needed or made.

## Building

On an x86_64 Arch Linux PC with `base-devel`, `bc`, `dtc`, `uboot-tools` and
an ARM hard-float cross compiler (`arm-linux-gnueabihf-gcc`, e.g. the AUR's
`arm-linux-gnueabihf-gcc-bin`; another prefix goes in `CROSS_COMPILE`):

```sh
cd ArchLinuxArm/linux-chip
makepkg --config makepkg-armv7h.conf
```

The result is `linux-chip-7.3.6-1-armv7h.pkg.tar.zst`. makepkg checks the
kernel tarball's signature: if it doesn't know the key, import the kernel
developers' keys with `gpg --locate-keys torvalds@kernel.org gregkh@kernel.org`.

## Into a new Arch Linux ARM root filesystem

With the armv7 tarball unpacked in `rootfs/` (see `../README.md`), and
`qemu-user-static-binfmt` and `arch-install-scripts` on the PC so that the
ARM `pacman` can run there:

```sh
sudo cp linux-chip-7.3.6-1-armv7h.pkg.tar.zst rootfs/root/
sudo arch-chroot rootfs pacman -U /root/linux-chip-7.3.6-1-armv7h.pkg.tar.zst
#   linux-chip and linux-armv7 are in conflict. Remove linux-armv7? [y/N] y
sudo rm rootfs/root/linux-chip-7.3.6-1-armv7h.pkg.tar.zst
```

Then make the UBI image from `rootfs/` as in `../README.md`. U-Boot attaches
the volume called `rootfs` (`ubifsmount ubi0:rootfs`, `root=ubi0:rootfs`), so
`vol_name` in `ubinize.cfg` must be `rootfs`, and the UBIFS must use lzo
(`mkfs.ubifs -x lzo`): U-Boot can't read zstd.

## On a CHIP that already runs

`pacman -U linux-chip-7.3.6-1-armv7h.pkg.tar.zst` on the CHIP. If the boot
files were installed by hand before, pacman refuses to overwrite them; let it:

```sh
pacman -U --overwrite '/boot/boot.*' --overwrite '/boot/dtbs/overlays/*' \
    linux-chip-7.3.6-1-armv7h.pkg.tar.zst
```

The new `boot.scr` loads `/boot/zImage` and `/boot/dtbs/sun5i-r8-chip.dtb`;
the hand-installed kernel, DTB and modules can go once the new kernel has
booted.

`/boot/boot.cmd` is a configuration file of the package: after editing it,
run `mkimage -A arm -T script -C none -n "CHIP NAND boot" -d /boot/boot.cmd
/boot/boot.scr`. For the plain MLC opt-in, take the `bootargs` line of
`../../boot/boot-mlc.cmd`; the U-Boot must then be a `nand-boot-mlc` build.

## Updating the package

For a new kernel version: `pkgver`, the tarball's `sha256sums` entry
(`updpkgsums`), the patches in `../../patches/linux`, and Arch Linux ARM's
`config` for that version as `config.alarm`.
