#!/bin/bash
rm -f ArchLinuxARM-armv7-latest.tar.gz.md5
wget http://os.archlinuxarm.org/os/ArchLinuxARM-armv7-latest.tar.gz.md5
if md5sum -c ArchLinuxARM-armv7-latest.tar.gz.md5; then
  echo "Current image valid, exiting"
  exit 0
fi
rm -f ArchLinuxARM-armv7-latest.tar.gz
rm -f ArchLinuxARM-armv7-latest.tar.gz.sig
wget http://os.archlinuxarm.org/os/ArchLinuxARM-armv7-latest.tar.gz.sig
wget http://os.archlinuxarm.org/os/ArchLinuxARM-armv7-latest.tar.gz
gpg --verify ArchLinuxARM-armv7-latest.tar.gz.sig ArchLinuxARM-armv7-latest.tar.gz
md5sum -c ArchLinuxARM-armv7-latest.tar.gz.md5
echo "md5 sum OK"
date > ArchLinuxARM-armv7-latest.tar.gz.date
