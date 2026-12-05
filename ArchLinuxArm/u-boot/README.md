# Prebuilt U-Boot for the CHIP

Everything needed to put U-Boot and a root filesystem on the CHIP's NAND
without building U-Boot (Hynix H27UCG8T2ETR-BC, 8 GB MLC NAND, used in SLC
mode). Check the files with `sha256sum -c SHA256SUMS`.

| File | What |
|------|------|
| `spl-400000-4000-680.bin` | the SPL, one 4 MiB block in the BootROM's format (4 copies), for blocks 0 and 1 (0x0, 0x400000), written raw. CRC32 `9bfd1acd`, built 2026-11-27 05:27 |
| `uboot-400000.bin` | U-Boot for block 2 (0x800000), written with ECC: boots from UBIFS in SLC mode, bad block table on flash, UBI fastmap, 10 PEBs per 1024 reserved for bad blocks. CRC32 `39f55559`, built 2026-11-30 23:17 |
| `fel-flash/` | U-Boot to load over FEL for flashing the root filesystem with fastboot (`scripts/fel-flash-ubi.sh`); built 2026-12-05 |
| `fel-debug/` | U-Boot to load over FEL for writing the SPL and U-Boot blocks above; it never writes the NAND itself; built 2026-12-05 |
| `u-boot-v2026.10-chip.diff` | the source of `fel-flash/` and `fel-debug/`: the changes on top of U-Boot v2026.10 |

`fel-flash/` and `fel-debug/` also hold the build's `.config`:
`fel-flash-ubi.sh` reads it to check that the U-Boot can write the SLC
partition.

All of them are U-Boot v2026.10 with this repository's U-Boot changes as they
were before the patches moved to `next` ("U-Boot 2026.10-00002-gde599e422416-dirty").
`spl-400000-4000-680.bin` and `uboot-400000.bin` are the images on the
author's CHIP, in daily use since 2026-11-27 (SPL) and 2026-12-01 (U-Boot),
built from earlier states of those changes: most likely the ones in commits
`83dc9d7` (SPL) and `be7ea7f` (U-Boot) of this repository, not checked by
rebuilding. `fel-flash/` and `fel-debug/` were built with
`scripts/build-uboot.sh fel-flash` and `fel-debug` from v2026.10 +
`u-boot-v2026.10-chip.diff`.

The NAND images expect:

- the UBI partition in SLC mode (2 MiB eraseblocks, VID header at 16384),
  with a volume called `rootfs` holding a UBIFS compressed with lzo;
- `/boot/boot.scr` made from `boot/boot.cmd` (U-Boot runs `ubi part UBI`,
  `ubifsmount ubi0:rootfs`, then sources it).

## Writing the SPL and U-Boot

This erases NextThing Co.'s SPL and U-Boot: make a raw backup first
(`scripts/nand-backup.sh`). FEL jumper on (U14 pin 7 to ground), micro-USB to
the PC, power up, then from this directory:

```sh
sunxi-fel -p uboot fel-debug/u-boot-sunxi-with-spl.bin \
    write 0x46000000 spl-400000-4000-680.bin \
    write 0x47000000 uboot-400000.bin
fastboot continue      # leaves fastboot; the prompt is on UART1
```

then at the U-Boot prompt (UART1: U14 pins 3 and 5, 115200 8N1):

```
nand erase 0x0 0xc00000
nand write.raw.noverify 0x46000000 0x0 0x100
nand write.raw.noverify 0x46000000 0x400000 0x100
nand write 0x47000000 0x800000 0x400000
```

## Flashing the root filesystem

FEL jumper on, micro-USB to the PC, power up, then from `ArchLinuxArm/`:

```sh
BIN=u-boot/fel-flash/u-boot-sunxi-with-spl.bin ../scripts/fel-flash-ubi.sh ArchLinuxARM.ubi.sparse
```

Add `--check` first to only check the image and the board. Then remove the
FEL jumper and power-cycle.
