# How to make the ArchLinuxARM flashable image
## First step - UBOOT
Go back, comp[ile and flash uboot

## Ideal scenario
```
./DownloadArchLinuxARMv7.sh
sudo rm -Rf ArchLinuxARM
mkdir ArchLinuxARM
sudo bsdtar -xpf ArchLinuxARM-armv7-latest.tar.gz -C ArchLinuxARM
sudo mkfs.ubifs -m 16384 -e 2064384 -c 2048 -x lzo -r ArchLinuxARM -o ArchLinuxARM.ubifs
ubinize -o ArchLinuxARM.ubi -p 2MiB -m 16384 -O 16384 ubinize.cfg
img2simg ArchLinuxARM.ubi ArchLinuxARM.ubi.sparse 2097152
sudo rm -Rf ArchLinuxARM
```
You can now flash ArchLinuxARM.ubi.sparse via fastboot

## Actual scenario
ArchLinuxARM own kernel does not run on chip because it is not compiled with nand support.
As a result, you need to compile  the kernel first, add it to the image, and then flash. I have uploaded my own copy of the kernel I compiled.

### Requirements
install the `arm-linux-gnueabihf-gcc` toolchain (AUR), which is also available as a binary (warmly reccommend to reduce compile time):
`yay -S arm-linux-gnueabihf-gcc-bin arm-linux-gnueabihf-glibc-bin arm-linux-gnueabihf-binutils-bin arm-linux-gnueabihf-glibc-headers-bin`
And for chroot and ubifs tools:
`pacman -S arch-install-scripts qemu-user-static qemu-user-static-binfmt mtd-utils android-tools`

## Process
Go to `ArchLinuxArm/linux-chip`, then compile with
```
makepkg --config makepkg-armv7h.conf
```
(requirements are uboot-tools, bc, dtc)

Once done, go to the ArchLinuxArm directory (`cd ..`). You need to download and extract the archlinux armv7 tarball
```
./DownloadArchLinuxARMv7.sh
mkdir ArchLinuxARM
sudo bsdtar -xpf ArchLinuxARM-armv7-latest.tar.gz -C ArchLinuxARM
```
then chroot with

```
cp linux-chip/linux-chip-7.3.6-1-armv7h.pkg.tar.zst ArchLinuxARM/
sudo arch-chroot ArchLinuxARM
pacman-key --init
pacman-key --populate archlinuxarm
pacman -R linux-armv7 linux-firmware-{amdgpu,atheros,broadcom,cirrus,intel,mediatek,nvidia,other,radeon} linux-firmware
pacman -U /linux-chip-7.3.6-1-armv7h.pkg.tar.zst
rm /linux-chip-7.3.6-1-armv7h.pkg.tar.zst
exit
sudo umount ArchLinuxARM -R
```

You can now continue backaging as above
```
sudo mkfs.ubifs -m 16384 -e 2064384 -c 2048 -x lzo -r ArchLinuxARM -o ArchLinuxARM.ubifs
ubinize -o ArchLinuxARM.ubi -p 2MiB -m 16384 -O 16384 ubinize.cfg
img2simg ArchLinuxARM.ubi ArchLinuxARM.ubi.sparse 2097152
sudo rm -Rf ArchLinuxARM
```

Now, set the board to FEL and flash.
If you compiled uboot, run
```
U_BOOT=/path/to/your/u-boot ../scripts/fel-flash-ubi.sh ArchLinuxARM.ubi.sparse
```

If you are using precompiled in u-boot, run
```
BIN=u-boot/fel-flash/u-boot-sunxi-with-spl.bin ../scripts/fel-flash-ubi.sh ArchLinuxARM.ubi.sparse
```

## Notes
Please look at Configurations.md for suggested configs and setups
