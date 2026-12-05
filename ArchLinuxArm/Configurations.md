# 
```
pacman-key --init
pacman-key --populate archlinuxarm
```
```
modprobe g_ether host_addr=de:ad:be:ef:00:00 dev_addr=de:ad:be:ef:00:01   # fixed MACs, same every boot
cat > /etc/systemd/network/usb0.network <<'EOF'
[Match]
Name=usb0

[Network]
DHCP=yes
EOF
networkctl reload
echo g_ether > /etc/modules-load.d/g_ether.conf
echo 'options g_ether host_addr=de:ad:be:ef:00:00 dev_addr=de:ad:be:ef:00:01' > /etc/modprobe.d/g_ether.conf
```
```
pacman -R linux-armv7 linux-firmware-{amdgpu,atheros,broadcom,cirrus,intel,mediatek,nvidia,other,radeon} linux-firmware
pacman -Syu base-devel mtd-utils
```
from pc:
`scp -oPubkeyAuthentication=no builds/kernel-7.3.6-staging/lib/modules/7.3.6-ARCH-dirty/kernel/drivers/staging/rtl8723bs/r8723bs.ko alarm@192.168.1.204:/home/alarm`
then
`install -m644 /home/alarm/r8723bs.ko /usr/lib/modules/7.3.6-ARCH-dirty/kernel/drivers/staging/rtl8723bs/ && depmod -a`

```
pacman -S networkmanager wpa_supplicant rsync htop wireless-regdb dialog usbutils
systemctl disable --now NetworkManager
systemctl enable --now systemd-networkd.socket
```
configure wifi (nmtui), then
```
rmmod g_ether
rm /etc/modules-load.d/g_ether.conf
```

## Move to UBI
```
ubiformat /dev/mtd4
ubiattach -p /dev/mtd4
ubimkvol /dev/ubi0 -N rootfs -m
ubinfo -a
mount -t ubifs -o compr=lzo ubi0:rootfs /mnt
dmesg | tail -15
rsync -aHAXx --numeric-ids --info=progress2 / /mnt/
ls /mnt/boot /mnt/usr/lib/modules
sync
umount /mnt
reboot
```

REBOOT TO FEL

To load the kernel from NAND with the new U-Boot, put the board in FEL and load only U-Boot:
sunxi-fel -p uboot u-boot-upstream/build-chip-fel-debug/u-boot-sunxi-with-spl.bin
fastboot continue
Then in picocom:
ubi part UBI
ubifsmount ubi0:rootfs
ubifsls /boot
ubifsload ${kernel_addr_r} /boot/zImage-7.3.6-chip
ubifsload ${fdt_addr_r} /boot/dtbs/sun5i-r8-chip-7.3.6.dtb
setenv bootargs console=ttyS0,115200 earlycon ubi.mtd=rootfs root=ubi0:rootfs rootfstype=ubifs rw
bootz ${kernel_addr_r} - ${fdt_addr_r}


```
scp -oPubkeyAuthentication=no builds/nand-flash/boot.cmd alarm@192.168.1.204:/home/alarm/
```
And on the CHIP, as root:
```
pacman -S uboot-tools
install -m644 /home/alarm/boot.cmd /boot/boot.cmd
mkimage -A arm -T script -C none -n "CHIP NAND boot" -d /boot/boot.cmd /boot/boot.scr
ls -l /boot/boot.cmd /boot/boot.scr
poweroff
```
then flash uboot and reboot


## Boot optimisations
keep systemd-networkd rather than netowrkmanager. COnnect with wifi-menu

reduce MLC wear:
`echo Storage=volatile >> /etc/systemd/journald.conf`

faster boot - disable VT console Alt+Ctrl+F1-6
`systemctl mask systemd-vconsole-setup.service`

disable graphical target:
`systemctl set-default multi-user.target`


## Zram
`pacamn -S zram-generator`
```/etc/systemd/zram-generator.conf
[zram0]
zram-size = 256
#compression-algorithm = lzo-rle zstd(level=3) (type=idle)
```

```/etc/sysctl.d/99-swappiness.conf
vm.swappiness = 180
```

```
systemctl enable --now systemd-zram-setup@zram0.service
sysctl --system
```

## YAY
```
pacman -S --needed git base-devel go
su - alarm
mkdir aur
cd aur
git clone https://aur.archlinux.org/yay.git
cd yay
makepkg -si
```

## Mali 400 GPU
`pacman -S --needed mesa mesa-utils git meson ninja libdrm`
install kmscube-git from aur

## I2C
`pacman -S i2c-tools`

## X11 and LXqt
```
pacman -S xorg xorg-apps lightdm breeze-icons oxygen-icons lxqt firefox pipewire-jack slock
su - alarm
echo "exec startlxqt" > /home/alarm/.xinitrc
exit
```
