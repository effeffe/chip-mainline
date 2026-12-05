# How to make the ArchLinuxARM flashable image
## First step - UBOOT
Go back, comp[ile and flash uboot

## Ideal scenario
```
./DownloadArchLinuxARMv7.sh
sudo rm -Rf ArchLinuxARM
mkdir ArchLinuxARM
sudo bsdtar -xpf ArchLinuxARM-armv7-latest.tar.gz -C ArchLinuxARM
sudo mkfs.ubifs -m 16384 -e 2064384 -c 2048 -x lzo -r ArchLinuxARM -o rootfs.ubifs
ubinize -o ArchLinuxARM.ubi -p 2MiB -m 16384 -O 16384 ubinize.cfg
img2simg ArchLinuxARM.ubi ArchLinuxARM.ubi.sparse 2097152
sudo rm -Rf ArchLinuxARM
echo "You can now flash ArchLinuxARM.ubi.sparse via fastboot"
```

## Actual scenario
ArchLinuxARM own kernel does not run on chip because it is not compiled with nand support.
As a result, you need to compile  the kernel first, add it to the image, and then flash. I have uploaded my own copy of the kernel I compiled.

install the arm-linux-gnueabihf-gcc toolchain, which is also available as a binary (warmly reccommend to reduce compile time).
You will also need `qemu-user-static` from extra for chroot

Go to `ArchLinuxArm/linux-chip`, then compile with
```
makepkg --config makepkg-armv7h.conf
```

Once done, you need to download and extract the archlinux armv7 tarball
```
./DownloadArchLinuxARMv7.sh
mkdir ArchLinuxARM
sudo bsdtar -xpf ArchLinuxARM-armv7-latest.tar.gz -C ArchLinuxARM
```
then chroot with

