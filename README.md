<!-- SPDX-License-Identifier: GPL-2.0-or-later -->

# Mainline U-Boot and Linux on the NextThing Co. CHIP

Patches, scripts and notes for running the NextThing Co. CHIP (Allwinner R8,
sun5i) on mainline U-Boot (the `next` branch, towards v2027.01) and Linux
7.3.6, with Arch Linux ARM on its MLC NAND, booting on its own with no FEL and
no USB stick.

The whole story, in the order it happened, is in the blog post
[Mainline U-Boot, Linux 7.3 and Arch Linux ARM on the NTC CHIP's MLC NAND](https://effeffe.github.io/blog/2026/ntc-chip-mainline-arch-linux-arm-nand/).

**Work in progress.** The UBI partition runs in SLC mode by default: only
the first page of each pair is used, so 4 GiB on the 8 GiB Hynix NAND, and no
paired-page corruption on power loss. Plain MLC (the full 8 GiB, without that
protection) stays available as an explicit opt-in, see below.

## Boot chain

```
BootROM (mask ROM, the only closed code before Linux)
  -> U-Boot SPL, NAND blocks 0 and 1, in the BootROM's format
  -> U-Boot, NAND block 2
  -> /boot/boot.scr, read from the UBIFS root
  -> Linux 7.3.6 with Arch Linux ARM's linux-armv7 configuration
  -> Arch Linux ARM on UBIFS, on the NAND's UBI partition
```

## Status

Tested on a CHIP with the 8 GiB Hynix H27UCG8T2ETR-BC NAND. The U-Boot
patches are on `next` now; most results below were measured with earlier
versions of them on v2026.10, and the test board's NAND still holds such a
build (from 2026-11-30). The `next` build was checked loaded over FEL: the
NAND (16 KiB pages, 56-bit ECC), `reset`, fastboot, and booting Linux from
the NAND.

- standalone NAND boot: BootROM, SPL, U-Boot, `boot.scr`, kernel, login;
- U-Boot: raw NAND with 56-bit ECC per 1 KiB (`nand-ecc-maximize`), UBI and
  UBIFS reads, USB host, the fastboot gadget;
- Linux 7.3.6: NAND, UBI and UBIFS (lzo), USB host, I2C, the status LED,
  WiFi (`r8723bs`, with the fix in `patches/linux`);
- U-Boot's SLC partitions, read-only: page mapping, bad blocks, read-only UBI
  attach;
- SLC mode end to end: Linux formats and writes the UBI in SLC mode, and
  U-Boot boots the board from it;
- plain MLC, the opt-in: Linux and U-Boot both ran from a UBI on the whole
  MLC partition;
- NAND bus timings from the chip's datasheet (Linux): 50 MHz controller
  clock instead of ONFI mode 0, and UBIFS mounted with `bulk_read`;
- the same 50 MHz in U-Boot (ONFI mode 4 instead of mode 1, with EDO
  decided from the real clock), and no more probing for the HDMI
  controller the R8 doesn't have;
- a bad block table on flash, shared by U-Boot and Linux, and UBI fastmap:
  neither reads every block at boot any more, and the UBI keeps 28 blocks
  for bad block handling instead of 72.
- the SoC watchdog as a safety net: armed by `boot.cmd`, fed by the kernel
  (`sunxi_wdt` built in);
- flashing the root filesystem from the host, the way NextThing Co.'s tools
  did: a U-Boot loaded over FEL runs fastboot and writes a UBI image into the
  UBI partition in SLC mode (`scripts/fel-flash-ubi.sh`), keeping each
  eraseblock's erase counter as `ubiformat` does. A 1.4 GB image takes about
  7 minutes; U-Boot and Linux boot from the result;
- DIPs: U-Boot reads a DIP's 1-wire EEPROM and applies its overlay from
  `/boot/dtbs/overlays/` (`extension scan` in `boot.cmd`). With the VGA DIP:
  found, `dip-9d011a-2.dtbo` applied at boot, and Linux's `sun4i-drm` binds
  the VGA output (no monitor tried yet).

MLC and SLC on the same system, both still at ONFI mode 0 (128 MiB of random
data, cold cache for the read):

|                                   | MLC          | SLC          |
| --------------------------------- | ------------ | ------------ |
| Filesystem size                   | 7.3 GiB      | 3.6 GiB      |
| UBIFS mount                       | 5.3 s        | 1.6 s        |
| Kernel + userspace boot           | 18.1 + 57.0 s | 13.9 + 56.7 s |
| Write (`fsync`)                   | 3.1 MB/s     | 3.8 MB/s     |
| Read                              | 1.4 MB/s     | 1.4 MB/s     |
| Bitflips corrected during boot    | 661 815      | 29 541       |

SLC with the datasheet timings and `bulk_read`, against SLC at mode 0:

|                              | SLC, mode 0     | SLC, datasheet timings |
| ---------------------------- | --------------- | ---------------------- |
| NAND controller clock        | ~13.6 MHz       | 50 MHz                 |
| Bad-block scan done          | 8.1 s           | 4.0 s                  |
| UBIFS mounted                | 12.4 s          | 6.7 s                  |
| Kernel + userspace boot      | 13.9 + 56.7 s   | 7.3 + 46.7 s           |
| Write (`fsync`)              | 3.8 MB/s        | 7.3 MB/s               |
| Read                         | 1.4 MB/s        | 9.4 MB/s               |

On this controller CE# setup takes one clock, so the chip's 20 ns tCS sets
the clock at 50 MHz (a 40 ns read/write cycle). ONFI mode 5 would run it at
66.7 MHz, about 20% faster, but outside the datasheet.

The bad block table on flash and fastmap, against the scan at every boot
(datasheet timings in both):

|                                        | Scan, no fastmap | BBT on flash + fastmap |
| -------------------------------------- | ---------------- | ---------------------- |
| U-Boot: UBI attached                   | 3.9 s            | 0.6 s                  |
| Linux: bad blocks known                | 4.0 s (scan)     | 2.0 s (table read)     |
| Linux: UBI attached                    | 1.2 s            | 0.4 s                  |
| Linux: UBIFS mounted                   | 6.7 s            | 4.0 s                  |
| PEBs reserved for bad blocks           | 72               | 28                     |
| UBIFS size                             | 3839 MiB         | 3913 MiB               |

The reserve: in SLC mode UBI counts the whole chip in 2 MiB PEBs, twice its
real blocks, so its default of 20 per 1024 kept 80 for a chip whose datasheet
allows 40 bad blocks out of 2048; `ubi.mtd=rootfs,0,10,0,1` asks for 10 per
1024. The table takes the last four blocks, which UBI then counts as bad.

Moving an existing install to the table on flash means: back up the root
filesystem, boot the new kernel from elsewhere (it writes the table, erasing
those four blocks), reformat the UBI and restore, and flash the new U-Boot at
the same time. The previous U-Boot, which still scans, can't attach the UBI
any more: two of the four blocks still carry headers of the old UBI.

Not tested yet, or known problems:

- **Hangs: the timer tick stopped.** Before the bad block table moved to
  flash, Linux froze now and then (2 in about 40 boot-time scans, 1 in 42 warm
  reboots, once at runtime). Debug kernels with breadcrumbs in a reserved RAM
  page showed timer interrupts stopping while device interrupts went on, until
  every task waited on a timer, with no lockup report. Since the table is on
  flash (no scan at boot): no hang in 239 warm reboots, 100 of them with the
  plain kernel. The cause in the timer is not known. As a safety net U-Boot
  arms the SoC watchdog before the kernel (`boot/boot.cmd`) and the kernel,
  with `sunxi_wdt` built in, keeps it fed, so a hang becomes a reboot after
  16 s.
- **sun5i watchdog: an enable written right after other watchdog writes is
  lost.** Measured at the U-Boot prompt, each time right after a reset: the
  sequences of U-Boot's and Linux's `sunxi_wdt_start()`, written back to
  back, never armed it (0 of 3 each); a pause before the enable didn't help
  (0 of 3 with 1 ms and with 0.1 s); writing the enable again 10 ms or 0.1 s
  later did (3 of 3 each; 1 ms: 2 of 3). In Linux, opening `/dev/watchdog`
  leaves the mode register at `0x5a`, without the enable bit, and the board
  never resets (2 of 2), so a userspace or systemd watchdog does nothing on
  this board. `boot/boot.cmd` writes the enable twice, 0.1 s apart.
  The drivers now do the same (U-Boot patch 7, Linux patch 7: the enable
  written again 20 ms later): `wdt start` and opening `/dev/watchdog` reset
  the board after 16 s in 3 of 3 runs each, against 0 of 3 and 0 of 2
  without. The kernel installed on the test board doesn't carry the Linux
  patch yet.
- `reset` from the U-Boot prompt with the watchdog fix: not run repeatedly
  yet.
- The 4 GiB Toshiba TC58TEG5DCLTA00 NAND: compile-tested only.
- `nand-ecc-maximize` in U-Boot on H6/H616 (it follows Linux 7.3 there too):
  compile-tested only.
- After flashing a UBI image, the first boot can't write a UBI fastmap
  ("could not find any anchor PEB": the fastmap anchor must be in the first
  64 eraseblocks, and the image fills them). Linux frees one by itself: the
  second boot writes the fastmap, and from the third on UBI attaches from it.
- fastboot over a bad block inside an area the sparse image skips: untested,
  the flashed area has no bad blocks.
- The PocketCHIP and HDMI DIP overlays: ported from NextThing Co.'s, they
  apply to the DTB but haven't run on hardware. The HDMI one has no DDC for
  the monitor, as NTC's overlay doesn't say how it's wired.

## Layout

| Path                | What                                                                                                        |
| ------------------- | ----------------------------------------------------------------------------------------------------------- |
| `patches/u-boot/`   | 21 patches on U-Boot `next` (`592f30997f6c`, 2026-12-03; `git am`), with a cover letter: the four series prepared for upstream, in order: sunxi NAND fixes, sun5i watchdog fixes, fastboot NAND flashing and UBI erase counters, the CHIP's NAND boot and SLC mode. |
| `patches/linux/`    | 8 patches on Linux v7.3.6: datasheet timings for the Hynix NAND, the `r8723bs` fix, board DT (I2C1, LED, NAND in SLC mode, bad block table on flash), the sun4i watchdog start fix, and a `LOCAL` opt-in for plain MLC (`ubi.allow_mlc`). |
| `configs/u-boot/`   | U-Boot config fragments: `nand-boot` (boot from UBIFS, SLC), `nand-boot-mlc` (the same on plain MLC, opt-in), `fel-debug` (fastboot console), `fel-acm` (USB serial console), `fel-flash` (fastboot flashing of the UBI partition in SLC mode). |
| `configs/linux/`    | The changes on top of Arch Linux ARM's kernel configuration (the AXP209 ADC and the watchdog built in, UBI fastmap, the HDMI DIP's encoder). |
| `boot/`             | The boot scripts U-Boot runs from the root filesystem: `boot.cmd` (SLC) and `boot-mlc.cmd` (MLC opt-in). Both apply the overlay of the DIP they find. |
| `dts/overlays/`     | Overlays for NextThing Co.'s DIPs, ported from their 4.4 ones to mainline bindings: PocketCHIP (`dip-9d011a-1`; `-1-48` for the older keyboard, to install under the `-1` name), VGA (`-2`), HDMI (`-3`). |
| `scripts/`          | Build, DIP overlay, FEL, fastboot-console, fastboot flashing, NAND backup and NAND image scripts.           |
| `tools/nand/`       | Helpers for raw NAND dumps (descrambling, UBI headers, page maps, pairing checks) and the speed tests: `nandtest.sh` (raw reads), `nandwtest.sh` (raw write on the unused `env` block), `rootfs-test.sh` (UBIFS). |
| `brom/`             | Notes on the R8 BootROM, and the Ghidra and Python scripts used to analyse it (not the dump itself).        |

The patches are drafts without `Signed-off-by:`; `git am -s` adds yours.
Below each patch's `---` there's a note on how it was tested.

## Building

The scripts expect the U-Boot tree in `$U_BOOT` (default `../u-boot` next to
this repository) and use `arm-linux-gnueabihf-`.

### U-Boot

```sh
git clone https://git.u-boot-project.org/u-boot/u-boot.git
cd u-boot
git switch --detach 592f30997f6c     # next, 2026-12-03
git am $(ls ../chip-mainline/patches/u-boot/*.patch | grep -v cover-letter)
cd ../chip-mainline

scripts/build-uboot.sh                 # plain build, to load over FEL
scripts/build-uboot.sh nand-boot       # the one that goes into the NAND
scripts/build-uboot.sh fel-debug       # console over fastboot, writes nothing
scripts/build-uboot.sh fel-flash       # fastboot flashing of the UBI partition
```

`scripts/fel-uboot.sh` loads a build over FEL (FEL pin, U14 pin 7, to ground
at power-up; micro-USB to the host). The console is UART1 on U14 pins 3 (TX)
and 5 (RX), 115200 8N1.

### Linux

```sh
git clone --depth 1 --branch v7.3.6 \
    https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git
cd linux
git am ../chip-mainline/patches/linux/*.patch
mkdir build-chip
curl -o build-chip/.config \
    https://raw.githubusercontent.com/archlinuxarm/PKGBUILDs/master/core/linux-armv7/config
scripts/kconfig/merge_config.sh -m -O build-chip build-chip/.config \
    ../chip-mainline/configs/linux/chip.config
make ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- O=build-chip olddefconfig
make ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- O=build-chip DTC_FLAGS=-@ -j$(nproc) zImage modules dtbs
```

The last patch (`LOCAL: ubi: ...`) only adds the `ubi.allow_mlc` opt-in for
plain MLC; without that parameter UBI behaves exactly as upstream.
`DTC_FLAGS=-@` keeps the symbols in the DTB, which the DIP overlays need.

### DIP overlays

```sh
scripts/build-overlays.sh              # -> build/overlays/dip-*.dtbo
```

It takes the dt-bindings headers from the Linux tree in `$LINUX` (default
`../linux`) and applies every overlay to the DTB built above with
`fdtoverlay`, which fails if a label it uses is missing.

## Putting it on the NAND

**This erases NextThing Co.'s SPL and U-Boot.** Make a raw backup first
(`scripts/nand-backup.sh`, read-only, about 25 minutes to a USB stick).
NextThing Co.'s stock image can be flashed back with `scripts/flash-stock.sh`.

1. Root filesystem. Boot Arch Linux ARM from a USB stick with the new kernel
   and DTB (root on `/dev/sda1`). Check that `/proc/mtd` shows `rootfs` with a
   2 MiB (`00200000`) erase size, which means SLC mode, then format the UBI
   partition and copy the system over:

   ```sh
   ubiformat /dev/mtd4
   ubiattach -p /dev/mtd4
   ubimkvol /dev/ubi0 -N rootfs -m
   mount -t ubifs -o compr=lzo ubi0:rootfs /mnt   # U-Boot can't read zstd
   rsync -aHAXx --numeric-ids / /mnt/
   ```

   Install the kernel as `/boot/zImage-7.3.6-chip`, the DTB as
   `/boot/dtbs/sun5i-r8-chip-7.3.6.dtb` and the DIP overlays in
   `/boot/dtbs/overlays/`, copy `boot/boot.cmd` to
   `/boot/boot.cmd`, and on the CHIP run
   `mkimage -A arm -T script -C none -n "CHIP NAND boot" -d /boot/boot.cmd /boot/boot.scr`.

   Or flash a UBI image from the host, without the USB stick: build
   `scripts/build-uboot.sh fel-flash`, put the board in FEL and run
   `scripts/fel-flash-ubi.sh rootfs.ubi`. It loads that U-Boot over FEL and
   writes the image into the UBI partition with fastboot, keeping the erase
   counters if the partition already holds a UBI; nothing else on the NAND is
   written. The image must be made for the SLC layout (2 MiB eraseblocks, VID
   header at 16384; the script's header has the `ubinize` options), with the
   UBIFS compressed with lzo and `/boot` already in place.

2. Boot loader images:

   ```sh
   scripts/mk-nand-boot-images.sh "$U_BOOT/build-chip-nand-boot" out
   ```

   `spl-400000-4000-680.bin` is one raw 4 MiB block in the BootROM's format
   (4 copies of the SPL, at the pages the BootROM tries), `uboot-400000.bin`
   is U-Boot proper padded to one block.

3. Write them from the `fel-debug` U-Boot, loaded together with the images:

   ```sh
   sunxi-fel -p uboot "$U_BOOT/build-chip-fel-debug/u-boot-sunxi-with-spl.bin" \
       write 0x46000000 out/spl-400000-4000-680.bin \
       write 0x47000000 out/uboot-400000.bin
   fastboot continue      # leaves fastboot; the prompt is on UART1
   ```

   then at the U-Boot prompt:

   ```
   nand erase 0x0 0xc00000
   nand write.raw.noverify 0x46000000 0x0 0x100
   nand write.raw.noverify 0x46000000 0x400000 0x100
   nand write 0x47000000 0x800000 0x400000
   ```

   Remove the FEL jumper and power-cycle.

### Plain MLC (opt-in)

The full 8 GiB, without protection against paired-page corruption: a power
cut while a page is being written can damage data written earlier. Only for
experiments. The same steps, with three differences:

- boot the USB-stick system for step 1 with the MLC layout and the UBI opt-in
  on the kernel command line, and check that `/proc/mtd` shows `rootfs` with a
  4 MiB (`00400000`) erase size before formatting:

  ```
  mtdparts=1c03000.nand-controller:4m(SPL),4m(SPL.backup),4m(U-Boot),4m(env),-(rootfs) ubi.allow_mlc=1
  ```

- use `boot/boot-mlc.cmd` as `/boot/boot.cmd`, which passes the same;
- build U-Boot with `scripts/build-uboot.sh nand-boot-mlc` and make the images
  from `build-chip-nand-boot-mlc`.

U-Boot and Linux must agree: a U-Boot built for SLC can't read an MLC UBI,
and the other way round. Switching modes means a reformat, and rewriting only
the U-Boot block: the SPL is the same.

## The BootROM

`brom/AUDIT.md` summarises what the R8's BootROM does on this board (no
signature checks, the NAND search order and formats, the state it hands to
the SPL, FEL), and `brom/BROM_MAP.md` maps all of it. The dump itself is
Allwinner's code and is not in this repository; `sunxi-fel read 0xffff0000
0x8000 r8-brom.bin` makes one from any board in FEL mode.

## Licence

The scripts, tools, configuration files and notes are under the GNU General
Public License, version 2 or (at your option) any later version
(`GPL-2.0-or-later`, see `LICENSE`). The patches modify U-Boot and Linux
files and keep the licence of the files they change.
