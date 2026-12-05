# Prebuilt SPL and U-Boot for the NAND

The two images that run on the author's CHIP (Hynix H27UCG8T2ETR-BC, 8 GB
MLC NAND), copied from its NAND build directories:

| File                      | Goes to                          | CRC32      | Built        |
|---------------------------|----------------------------------|------------|--------------|
| `spl-400000-4000-680.bin` | blocks 0 and 1 (0x0, 0x400000), raw | `9bfd1acd` | 2026-11-27 05:27 |
| `uboot-400000.bin`        | block 2 (0x800000), with ECC     | `39f55559` | 2026-11-30 23:17 |

`spl-400000-4000-680.bin` is one 4 MiB block in the BootROM's format (4
copies of the SPL). `uboot-400000.bin` is "U-Boot 2026.10-00002-gde599e422416-dirty":
v2026.10 with this repository's U-Boot changes as they were then, a NAND-boot
build (boots from UBIFS in SLC mode; bad block table on flash, UBI fastmap,
10 PEBs per 1024 reserved for bad blocks). Both have been in daily use on that
board since they were written (SPL 2026-11-27, U-Boot 2026-12-01).

They were built from the v2026.10 versions of `patches/u-boot`, before the
patches moved to `next`: most likely the ones in commit `be7ea7f` (U-Boot)
and `83dc9d7` (SPL) of this repository. This hasn't been checked by
rebuilding.

They expect:

- the UBI partition in SLC mode (2 MiB eraseblocks, VID header at 16384),
  with the UBIFS compressed with lzo;
- `/boot/boot.scr` made from `boot/boot.cmd` (the U-Boot runs `ubi part UBI`,
  `ubifsmount ubi0:rootfs`, then sources it).

To write them, follow "Putting it on the NAND", step 3, in the top-level
README, with these two files in place of the `out/` ones. It needs a
`fel-debug` U-Boot loaded over FEL (`scripts/build-uboot.sh fel-debug`). This
erases NextThing Co.'s SPL and U-Boot: make a raw backup first
(`scripts/nand-backup.sh`).

Check the files with `sha256sum -c SHA256SUMS`.
