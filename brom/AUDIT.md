<!-- SPDX-License-Identifier: GPL-2.0-or-later -->

# Allwinner R8 (sun5i) BootROM audit: NTC CHIP

Date: 2026-11-25. Dumped over FEL from this board, then analysed with Ghidra 12.2 (headless) and capstone.

> `r8-brom.bin` and `out/` (decompiled C) are Allwinner's copyrighted code and derived from it.
> **Do not publish or commit them.** These notes are original analysis and may be shared.
>
> **Detailed map:** `BROM_MAP.md` has ASCII maps of every path, labels for all 188 functions, the call tree,
> the NAND config table and the handoff state. Names are applied in Ghidra from `scripts/labels.tsv`.

## Dump

| | |
|---|---|
| Command | `sunxi-fel read 0xffff0000 0x8000 r8-brom.bin` (read twice, identical) |
| Size | 32768 bytes (0xFFFF0000–0xFFFF7FFF); used ranges +0x0000–0x28E7 (FEL) and +0x4000–0x685B (boot), zeros elsewhere; 0xFFFF8000+ reads as zero |
| SHA-256 | `2afb6148049ff01796fca5e60a624429f431eeab97ce721ca039ae7779b79dfc` |
| FEL `ver` | `AWUSBFEX soc=00001625(A13) 00000001 ver=0001 44 08 scratchpad=00007e00` |
| Header @ +0x4000 | `eGON.BRM`, version strings `1100` `1100` `1625` |
| ISA | ARM (A32) only; no Thumb code found |

Reproduce: `scripts/BromPre.java` (memory map and labels) and `scripts/BromExport.java` (decompile everything)
through `analyzeHeadless … -loader BinaryLoader -loader-baseAddr 0xffff0000 -processor ARM:LE:32:v7`.
For a quick look, `scripts/dis.py r8-brom.bin <off> <len>` gives a linear disassembly with literal pools resolved.

## Layout

| Range | Contents |
|---|---|
| +0x0000–0x0027 | Exception vectors. Reset → `ldr pc,=0xffff4000`. IRQ → FEL USB handler. Undefined/SVC/aborts/FIQ → `b .` (hang at +0x24). +0x20 is the **FEL entry** (`b 0xffff003c`). |
| +0x003c–0x28e7 | **FEL**: stacks (IRQ sp=0x2000, SVC sp=0x7000), a flat MMU table at SRAM 0x8000, USB OTG driver, INTC, FEL protocol. |
| +0x4000–0x685b | **Boot path**: `eGON.BRM` header, media probing, NAND/MMC/SPI drivers, checksum, NAND config table. |

## Boot path (reset → SPL)

`boot_entry` (+0x4020):
1. Busy-wait, then SVC mode with IRQ/FIQ masked and little-endian.
2. SCTLR: MMU, D-cache, I-cache and branch prediction **off**. **V (high vectors) is left at 1.**
3. Watchdog off (`0x01c20c94` bit 0 cleared).
4. CPU/AXI/AHB/APB dividers reset (`CCU+0x54 &= ~0x333`). DMA and PIO clock gates on.
5. `sp = 0x8000` (the stack grows down into SRAM A2), then call the selector.

Selector (+0x40b4), first match wins:

| # | Medium | Pins | Notes |
|---|---|---|---|
| 0 | **FEL pin** | `SRAMC+0x24` bit 8 | Sampled 4×. FEL only if all 4 reads are 0 (the FEL pin strapped low). |
| 1 | SDC0 | PF0–PF5 mux 2 | On the CHIP this is the RTL8723BS SDIO WiFi, so it always fails. |
| 2 | **NAND** (CE0, 8-bit) | PC0–PC19 mux 2 | The only bootable medium on the CHIP. |
| 3 | SDC2 | PC6–PC11 mux 3 | Shares the NAND bus; not wired on the CHIP. |
| 4 | SPI0 | PC0–PC3 mux 3 | Shares the NAND bus; not wired on the CHIP. |
| — | none worked | | jump to FEL (`0xffff0020`) |

On success: `mov pc, r0` with r0 = **0x00000000**, i.e. into the SPL just loaded at the start of SRAM A1.
The **boot-source byte** is written to SRAM `0x28` (eGON header offset 0x28):
0 = SDC0, 1 = NAND, 2 = SDC2, 3 = SPI0. U-Boot's `sunxi_get_boot_source()` reads this.

### Image validation (all media)

- The magic `eGON.BT0` must be at header offset +4 (8-byte compare).
- The length is the word at +0x10.
- The checksum (+0x63c0) is the plain 32-bit sum of all words with the field at +0x0c temporarily set to `0x5F0A6C39`, compared against the stored value.
- **That is all.** There's no hash, no signature, no key, no SID/eFuse read (the SID block is never touched) and no secure-boot mode. Any correctly checksummed image runs.

| Medium | Alignment | Max length | Source |
|---|---|---|---|
| SD/MMC | 512 B | **≤ 0x8000** | Starts at sector 16 (8 KiB). Reads 8 sectors first, then the full length. Tries 2 bus settings. |
| NAND | 1 KiB | **no upper bound** | See below. |
| SPI | 512 B | **no upper bound** | Two read variants. |

Finding: the NAND and SPI paths don't bound the length, and the SD bound (0x8000) ignores the stack. The BootROM's
worst-case stack is 352 B below 0x8000 (`scripts/stackdepth.py`, SD path), so an image longer than about **0x7E00** would
overwrite live stack during its own load. That isn't a security boundary, since the image isn't authenticated anyway,
but it makes ~31 KiB the real ceiling on every medium. U-Boot's `SPL_MAX_SIZE=0x5fa0` (set by FEL's stack layout) is well inside it.

### NAND algorithm (most relevant for NAND boot)

- Pins: PC0–PC19 to mux 2, drive strength 1, pull-ups on CE/RB. NFC clock from OSC24M.
- There's a table of **17 configurations** at +0x65ac, 0x28 bytes each:
  `{read_fn, ddr_type, do_reset, ddr_delay, ddr_timing, page_size/512, 5-cycle-addr, ecc_strength, random_en, ecc_block}`.

| cfg | ECC | ECC block | "page" (bytes read per page) | addr cycles | mode |
|---|---|---|---|---|---|
| **0** | **64-bit** | **1024** | **1 KiB** | 5 | SDR, NAND RESET (0xFF) first |
| 1 | 64 | 512 | 1 KiB | 5 | SDR |
| 2–3 | 64 | 1024 / 512 | 1 KiB | 4 | SDR |
| 4–5 | 24 / 40 | 1024 | 8 KiB | 5 | SDR |
| 6–7 | 64 | 1024 / 512 | 4 KiB | 5 | SDR |
| 8–13 | 64 | 1024 / 512 | 1 KiB | 5 | Toggle DDR, delay 1/2/3 |
| 14–16 | 64 | 512 | 4 KiB | 5 | Toggle DDR, delay 1/2/3 |

- Each "page" read is a page command with SEQ and the `00h/30h` read pair. Column 0, row = physical page number. DDMA0 copies the data to SRAM.
  In 1 KiB mode only **the first 1 KiB of each physical page** is used, whatever the real page size. That's
  why `-u 1024` works on the 16 KiB-page Hynix.
- The randomizer is **always on**, and the seed bits of `ECC_CTL` are never written, so the hardware reset seed
  (0x4a80) applies to every page. That's exactly U-Boot's `sunxi-spl-image-builder -b` (`brom_scrambler_seeds[] = {0x4a80}`).
- Search order:
  1. Pass 1 tries **page 0** with configs 0…16.
  2. Pass 2 tries each config again at **pages 64, 128, 192, 256, 320, 384, 448** (every 64 pages).
  - On a controller timeout it moves to the next config. On an ECC failure or bad header/checksum it moves to the next copy.
- With 16 KiB pages (256 pages per 4 MiB block), those positions are pages 0/64/128/192 of **block 0** and the same pages of **block 1**.
  NTC's layout (each copy padded to 64 pages, 4 copies per block, written at 0x0 and 0x400000) fills all 8 positions.
- Our SPL settings (`NAND_SUNXI_SPL_ECC_STRENGTH=64`, `ECC_SIZE=1024`, `USABLE_PAGE_SIZE=1024`) match
  **config 0**, the first one tried.
- **The NAND is never selected during the SDC2/SPI0 probes.** PC4 (NCE0) isn't muxed for those and keeps its
  reset pull-up, so a failed boot can't send stray commands to the NAND.

## State handed to SPL

| Item | State at `mov pc, r0` |
|---|---|
| CPU | SVC mode, IRQ/FIQ masked, ARM state, little-endian |
| MMU / caches / BP | off |
| **SCTLR.V** | **1**: exception vectors still point into the BootROM (undefined/abort → `b .`, IRQ → FEL handler). U-Boot `start.S` clears V and sets VBAR (`CONFIG_HAS_VBAR=y`). |
| Clocks | CPU on its reset source, OSC24M = 24 MHz (**the boot path never touches a PLL**; only FEL does). AXI/AHB /1, APB0 /2. PIO gate on |
| Watchdog | disabled |
| Storage controller | clock-gated off again, pins restored to **reset defaults** (also after failures) |
| DRAM, PMIC (TWI/AXP209), UART | **never touched**: no console output, no voltage changes |
| SRAM 0x28 | boot-source byte |

All indirect branches in the boot path go through constant ROM tables (NAND/SPI read callbacks) or the final
jump, which only ever receives `0x0` or `0xffff0020`. No code path in the boot half can return to code outside
the BootROM other than the loaded SPL.

## FEL mode

Entered by the FEL pin, or when every medium fails. Also reachable on purpose by jumping to `0xffff0020`, which is how
U-Boot SPL returns to FEL after `sunxi-fel spl`.

USB device `1f3a:efe8`. Commands decoded in the dispatcher (+0x0778):

| Cmd | Meaning |
|---|---|
| 0x001 | verify device (`AWUSBFEX` + SoC ID 0x1625, scratchpad 0x7e00) |
| 0x002 | not implemented (status 1) |
| 0x003 | is ready |
| 0x004 | get command-set version |
| 0x010 | not implemented (status 1) |
| 0x101 | **write** host data to any address/length |
| 0x102 | **execute** at any address |
| 0x103 | **read** any address/length (how this dump was made) |

Execute is a *call* (`blx`), so returning goes back into the FEL loop. FEL also turns the MMU on (flat map, table at
0x8000), enables IRQs, runs USB at full speed only, and **raises the CPU to 480 MHz via PLL1**. The normal boot path
stays at 24 MHz.

There are **no address or length checks** on read/write/execute. FEL is an unauthenticated, full-access recovery port
by design: physical access plus the FEL pin means arbitrary code execution. That's what makes the open dev loop
possible, and it's also why the board has no secure-boot story at all.

## Conclusions for the project

1. The only closed code is about 20 KiB of mask ROM code and data (0x28E8 + 0x285C bytes). On a normal boot they run for well under a second:
   reset, NAND probe, checksum, jump. They don't configure the PMIC, DRAM or PLLs and don't leave anything
   resident: no interrupts are enabled, and the vectors become unused once U-Boot clears SCTLR.V.
2. There's no hidden authentication, eFuse policy or "secure" mode. The boot chain from SPL onward is entirely
   whatever we build.
3. Phase 4 NAND layout requirements, now confirmed from the ROM itself:
   - boot0 image: `-b`, randomizer on with a fixed seed, ECC 64/1024, 1 KiB used per page
   - copies at pages 0, 64, 128, 192 (block 0) and 256, 320, 384, 448 (block 1)
   - SPL length 1 KiB-aligned and well below 0x7000
4. SD boot on PE stays impossible from ROM. Port E is never configured and there's no other SD slot in the list.
