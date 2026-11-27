<!-- SPDX-License-Identifier: GPL-2.0-or-later -->

# Allwinner R8 (sun5i / A13 family) BootROM: detailed map

Board: NextThingCo CHIP. Dump: `r8-brom.bin`, 32 KiB, SHA-256 `2afb6148049ff01796fca5e60a624429f431eeab97ce721ca039ae7779b79dfc`.
FEL `ver`: `AWUSBFEX soc=00001625(A13) 00000001 ver=0001 44 08 scratchpad=00007e00`. ROM header `eGON.BRM` version `1100` / `1100` / `1625`.

This is the detailed companion to `AUDIT.md`, which has the short summary and conclusions. Everything here is original analysis.
**Don't publish `r8-brom.bin` or `out/`**: they're Allwinner's code and derived from it.

Contents:
1. [Files and how to regenerate](#1-files-and-how-to-regenerate)
2. [ROM layout](#2-rom-layout)
3. [SRAM usage](#3-sram-usage)
4. [Boot flow, top level](#4-boot-flow-top-level)
5. [boot_entry](#5-boot_entry)
6. [SD/MMC path](#6-sdmmc-path)
7. [NAND path](#7-nand-path)
8. [SPI path](#8-spi-path)
9. [eGON.BT0 header and validation](#9-egonbt0-header-and-validation)
10. [State at handoff](#10-state-at-handoff)
11. [FEL mode](#11-fel-mode)
12. [Boot-half call tree](#12-boot-half-call-tree)
13. [Hardware touched](#13-hardware-touched)
14. [Findings](#14-findings)
15. [Function and symbol reference](#15-function-and-symbol-reference)
16. [Method and confidence](#16-method-and-confidence)

---

## 1. Files and how to regenerate

```
brom/
|-- AUDIT.md                 summary + conclusions (shareable)
|-- BROM_MAP.md              this file (shareable)
|-- .gitignore               keeps *.bin and out/ out of git
|-- r8-brom.bin              the dump (PRIVATE)
|-- out/                     generated (PRIVATE)
|   |-- brom.c               Ghidra decompile of all 188 functions, with names and comments
|   |-- brom.functions.txt   index: address, size, name, callers, callees
|   `-- ghidra.log
`-- scripts/
    |-- labels.tsv           single source of truth for names/comments (functions, data, SRAM, registers)
    |-- BromPre.java         pre-analysis: ROM read-only, SRAM/IO memory blocks, entry points
    |-- BromLabels.java      post-analysis: applies labels.tsv (creates functions Ghidra missed)
    |-- BromExport.java      post-analysis: writes out/brom.c and out/brom.functions.txt
    |-- dis.py               capstone linear disassembly with literal pools resolved
    |-- stackdepth.py        worst-case stack depth over the call graph
    `-- gen_tables.py        builds the tables in section 15 from labels.tsv
```

Regenerate everything:

```sh
cd brom
sunxi-fel read 0xffff0000 0x8000 r8-brom.bin          # board in FEL mode
/opt/ghidra/support/analyzeHeadless /tmp/ghidra-proj brom -import r8-brom.bin -overwrite \
    -loader BinaryLoader -loader-baseAddr 0xffff0000 -processor ARM:LE:32:v7 \
    -scriptPath "$PWD/scripts" -preScript BromPre.java \
    -postScript BromLabels.java -postScript BromExport.java "$PWD/out/brom" -deleteProject
python3 -I scripts/stackdepth.py r8-brom.bin out/brom.functions.txt boot_select
python3 -I scripts/gen_tables.py scripts/labels.tsv out/brom.functions.txt   # section 15
python3 -I scripts/dis.py r8-brom.bin 0x4020 0x94                            # e.g. boot_entry
```

---

## 2. ROM layout

The ROM is two independent programs: **FEL** (USB recovery) in the lower 16 KiB and the **boot path** in the upper 16 KiB.
They share nothing except the vector table and the final `jump_to`. 120 functions are in the FEL half and 68 in the boot half.

```
 0xFFFF0000 +--------------------------------------------+
            | vectors: reset, undef, svc, pabort,        |  reset -> reset_trampoline -> 0xFFFF4000
            | dabort, reserved, irq, fiq, +0x20 FEL      |  irq   -> irq_entry -> usb_irq_handler
            | vec_hang (b .)                             |  all other exceptions -> b .
 0xFFFF003C | fel_entry                                  |
 0xFFFF014C | FEL libc (memcpy8/memset8/delays)          |
 0xFFFF0200 | AW USB transport (AWUC/AWUS)               |
 0xFFFF04C0 | FEL protocol: verify/ready/ver/            |
            |   write/read/exec, dispatcher, loop        |
 0xFFFF0928 | INTC + CPSR helpers                        |
 0xFFFF0968 | USB device stack (Mentor MUSB core):       |
            |   descriptors, EP0 enumeration, bulk       |
            |   EPs, IRQ handler, PHY/ISCR, PLL1 bump    |
 0xFFFF2000 | fel_main                                   |
 0xFFFF2240 | MUSB FIFO / IRQ-ack helpers                |
 0xFFFF243C | flat MMU table builder                     |
 0xFFFF24D8 | memcpy_fast                                |
 0xFFFF25E4 | CP15 cache/TLB/CPSR library (20 funcs,     |
            |   none of them called: dead code)          |
 0xFFFF28E8 +--------------------------------------------+
            | zeros                                      |
 0xFFFF4000 +--------------------------------------------+
            | eGON.BRM header: b boot_entry,             |
            |   "eGON.BRM", 0x20, "1100","1100","1625"   |
 0xFFFF4020 | boot_entry, boot_select                    |
 0xFFFF4144 | SD/MMC driver (PIO) + boot_try_mmc         |
 0xFFFF528C | NAND driver + boot_try_nand                |
 0xFFFF5DE8 | SPI driver + boot_try_spi                  |
 0xFFFF6374 | eGON checks, delay, FEL pin, memcpy,       |
            |   jump_to (mov pc, r0)                     |
 0xFFFF6594 | tables: mmc_clkcfg_template,               |
            |   nand_cfg_table[17], spi_read_methods     |
 0xFFFF685B | (last non-zero byte)                       |
            | zeros                                      |
 0xFFFF7FFF +--------------------------------------------+
            (0xFFFF8000+ reads back as zeros: not ROM)
```

---

## 3. SRAM usage

SRAM A on sun5i is 48 KiB at `0x0000–0xBFFF`: A1 16 KiB, A2 16 KiB, A3 13 KiB, A4 3 KiB. Normal boot and FEL use it very differently.

```
             0x0000      0x2000      0x4000      0x6000      0x7000     0x8000             0xC000
             |           |           |           |           |          |                  |
 NORMAL      [=== SPL image loaded here: 0 .. len ===>                 ]|                  |
 BOOT                                                     BROM stack <==|sp=0x8000         |
                                                   worst case 352 B: 0x7EA0..0x7FFF        |
                                                                        |                  |
 FEL         [<IRQ stk|          |           |      <==SVC stack|ctx scr|=== MMU table ====]
             0  0x2000                               0x7000  0x7D00 0x7E00 0x8000   0xBFFF
                                                     (fel_main frames, USB buffers)
```

| Address | Normal boot | FEL |
|---|---|---|
| `0x0000` | SPL load + entry (`spl_load_base`) | free for the host (SPL goes here) |
| `0x0004` / `0x000C` / `0x0010` | header: magic / checksum / length | (same, if an SPL is uploaded) |
| `0x0028` | **`boot_media` byte written by the BootROM** | not written |
| `0x2000` | – | IRQ-mode stack top (grows down) |
| `0x7000` | – | SVC-mode stack top: descriptors, endpoint table, xfer objects, buffers |
| `0x7D00` | – | `fel_ctx` pointer |
| `0x7D04` | – | `fel_xfer_desc` {addr, len, 2} |
| `0x7E00` | – | `fel_scratchpad`, 256 B of `0xCC` (advertised by FEL verify) |
| `0x7EA0–0x7FFF` | BootROM stack, worst case (SD path) | – |
| `0x8000–0xBFFF` | – | 16 KiB first-level page table (4096 × 1 MiB sections) |

This is why `sunxi-fel` relocates the BootROM's IRQ and SVC stack areas and handles the MMU before uploading an SPL. It's also why
U-Boot limits the sun5i SPL to `0x5FA0` bytes. On the **normal** boot path the real ceiling is about `0x7E00` (section 14, finding 4).

---

## 4. Boot flow, top level

```
                      power-on / reset                (SCTLR.V = 1: vectors at 0xFFFF0000)
                             |
  0xFFFF0000  vectors[0]     |  b reset_trampoline
  0xFFFF0028  reset_trampoline  ldr pc, =0xFFFF4000
  0xFFFF4000  brm_header_jump   b boot_entry          ("eGON.BRM" header follows)
  0xFFFF4020  boot_entry        CPU/clock/watchdog setup, sp = 0x8000        (section 5)
                             |
  0xFFFF40B4  boot_select    v
                     +--------------------------------------+
                     | fel_pin_asserted()                   |
                     |   SRAMC_VER (0x01C00024) bit 8,      |
                     |   4 samples, 60-loop delay each      |
                     +--------------------------------------+
                        |            |
     all 4 samples = 0  |            | at least one sample = 1
     (FEL pin strapped) |            v
  +---------------------+    (1) boot_try_mmc(0)  SDC0  PF0-PF5   --ok--> boot_media = 0 --+
  |                                  | fail                                                |
  |                          (2) boot_try_nand()  NAND  PC0-PC19  --ok--> boot_media = 1 --+
  |                                  | fail                                                |
  |                          (3) boot_try_mmc(2)  SDC2  PC6-PC11  --ok--> boot_media = 2 --+
  |                                  | fail                                                |
  |                          (4) boot_try_spi()   SPI0  PC0-PC3   --ok--> boot_media = 3 --+
  |                                  | fail                                                |
  +----------------------------------+                                                     |
  |                                                                                        |
  v                                                                                        v
 jump_to(0xFFFF0020)                                                          jump_to(0x00000000)
 fel_vector -> fel_entry -> fel_main -> fel_loop                              SPL in SRAM A1, never returns
 (section 11)                                                                 (state: section 10)

  On the CHIP: (1) talks to the RTL8723BS WiFi and fails, (2) is the real boot device,
  and (3)/(4) reuse NAND bus pins with NAND CE0 left deselected (section 13).
```

Every `boot_try_*` disables its controller and returns the pins to their reset state before returning, **on success too**.
So a failed attempt leaves nothing behind for the next medium or for SPL.

---

## 5. boot_entry

```
boot_entry (0xFFFF4020)
 |- delay: 1250 iterations
 |- CPSR: mode = SVC (0x13), I = F = 1 (IRQ/FIQ masked), E = 0 (little-endian)
 |- SCTLR &= ~(M | C | Z | I)            MMU, D-cache, branch prediction, I-cache off
 |                                       (V is NOT cleared: vectors stay in the ROM)
 |- WDOG_MODE (0x01C20C94) &= ~1         watchdog disabled
 |- CCU_CPU_AHB_APB0 &= ~0x333           AXI /1, AHB /1, APB0 /2
 |                                       CPU clock source untouched = reset default OSC24M -> 24 MHz
 |- CCU_AHB_GATING0 |= bit 6 (DMA)
 |- CCU_APB0_GATING |= bit 5 (PIO)
 |- sp = 0x8000
 `- boot_select()                        does not return
```

---

## 6. SD/MMC path

`boot_try_mmc(port)` with port 0 (SDC0, `0x01C0F000`) or 2 (SDC2, `0x01C11000`). The bus is 1-bit, all transfers are
**PIO through the FIFO** (no DMA), and the module clock is OSC24M.

```
boot_try_mmc(port)
 |
 |- mmc_init(port)
 |   |- mmc_pins_clk_on        SDC0: PF0-PF5 -> mux 2, pull-ups     SDC2: PC6-PC11 -> mux 3, pull-ups
 |   |                         AHB gate MMCx on, SDx_CLK = OSC24M, no divider (24 MHz)
 |   |- mmc_controller_reset   GCTRL soft+FIFO+DMA reset, clear RINT, FIFO thresholds
 |   |- mmc_card_identify
 |   |   |- mmc_set_clock(div 0x3C)          24 MHz / 120 = 200 kHz, bus width 1
 |   |   |- mmc_detect_type                  CMD0; CMD8(0x1AA) echoed -> SD v2
 |   |   |                                   else CMD55+ACMD41 ok -> SD v1, else -> MMC
 |   |   |- SD : sd_init_acmd41              CMD55+ACMD41 (HCS if CMD8 ok), <= 200 tries
 |   |   |  MMC: mmc_init_cmd1               CMD1 0x40FF8000, <= 200 tries
 |   |   |                                   CCS / sector-mode bit -> block addressing
 |   |   |- mmc_cmd2_all_send_cid            CMD2
 |   |   `- mmc_cmd3_get_rca                 CMD3, RCA = resp >> 16
 |   `- mmc_card_setup                       CMD7 select, divider 1 -> 12 MHz, block size 512
 |
 |- try edge = 0, then edge = 1:  mmc_set_latch_edge(edge)          GCTRL bit 9
 |      mmc_read_blocks(sector 16, 8 blocks -> 0x0)                 CMD18 + auto-stop, 4 KiB
 |- egon_check_magic(0x0, "eGON.BT0")
 |- len = hdr.length;  require len <= 0x8000 and len % 512 == 0
 |- try edge = 0, then edge = 1:
 |      mmc_read_blocks(sector 16, len / 512 -> 0x0)
 |- egon_check_sum(0x0, len)
 |- hdr.boot_media = port   (strb at 0x28)
 `- mmc_exit(port)           pins back to reset defaults (PF_CFG0 = 0x00404044 / PC_CFG = 0),
                             gate + module clock off (always runs, success or failure)
```

`mmc_read_blocks` uses CMD17 for one block and CMD18 plus auto-stop for more. It sends a byte address (sector × 512) unless the card
reported block addressing. `mmc_send_cmd` checks response timeout, response error and response CRC, and `mmc_read_data_pio`
checks data CRC, data timeout, FIFO under/overrun, start-bit and end-bit errors (`RINT & 0xAA80`).

---

## 7. NAND path

### 7.1 Search loops

```
boot_try_nand
 |
 |- nand_try_page0                                    PASS 1: page 0 with every configuration
 |    for cfg = 0 .. 16:
 |       nand_cfg_load(cfg)                           copy nand_cfg_table[cfg] (0x28 B) to the stack
 |       nand_controller_config(cfg)                  (7.3)
 |       r = nand_try_copy(cfg, page 0)
 |       nand_controller_off()
 |       if r == ok: return ok
 |
 `- nand_scan_copies                                  PASS 2: the other 7 copy positions
      for cfg = 0 .. 16:
         nand_cfg_load(cfg); nand_controller_config(cfg)
         for page = 64, 128, 192, 256, 320, 384, 448:
             r = nand_try_copy(cfg, page)
             if r == ok:  nand_controller_off(); return ok
             if r == 2:   break            controller/DMA timeout: give up on this cfg
             (r == 3 ECC failure or -1 bad header/checksum: try the next page)
         nand_controller_off()
      return fail
```

Worst case before falling through to SDC2: 17 + 17 × 7 = **136 attempts**, each re-initialising the controller.

### 7.2 Where the copies must be (Hynix 8 GiB MLC: 16 KiB page, 256 pages = 4 MiB per block)

```
 row (page) addresses the BROM reads; "page" = physical NAND page, column 0

            +-------- 1 MiB --------+-------- 1 MiB --------+-------- 1 MiB --------+-------- 1 MiB --------+
 block 0    | page   0   copy 0     | page  64   copy 1     | page 128   copy 2     | page 192   copy 3     |
 0x000000   | (pass 1)              | (pass 2)              | (pass 2)              | (pass 2)              |
            +-----------------------+-----------------------+-----------------------+-----------------------+
 block 1    | page 256   copy 4     | page 320   copy 5     | page 384   copy 6     | page 448   copy 7     |
 0x400000   | (pass 2)              | (pass 2)              | (pass 2)              | (pass 2)              |
            +-----------------------+-----------------------+-----------------------+-----------------------+

 One copy with cfg 0 (64-bit ECC / 1 KiB, "1 KiB page" mode):

   NAND page  P+0 : [ 1 KiB SPL bytes 0x0000-0x03FF | ECC | ignored ............................ ] 16 KiB
   NAND page  P+1 : [ 1 KiB SPL bytes 0x0400-0x07FF | ECC | ignored ............................ ]
   ...
   NAND page  P+n : n = len / 1 KiB - 1          (a 24 KiB SPL uses 24 of the 64 pages in its slot)
```

This is exactly NTC's layout: each copy padded to 64 pages, 4 copies per block, written at `0x0` and `0x400000`.
It's also what `sunxi-spl-image-builder -c 64/1024 -p 16384 -o 1664 -u 1024 -e 4194304 -b -s` produces, before NTC's padding and repetition.

### 7.3 Controller setup for one configuration

```
nand_controller_config(cfg)
 |- nand_controller_on
 |   |- nand_pins_on        PC_CFG0/1 = 0x22222222, PC_CFG2 = 0x2222 (PC0-PC19 -> NAND)
 |   |                      PC_DRV0/1 = 0x55555555 / 0x55, PC_PULL0/1 = 0x5140 / 0x16
 |   |- AHB gate NAND (bit 13) toggled on, NAND_SCLK = OSC24M / 2 = 12 MHz (N=0, M=1)
 |   |- AHB gate DMA on
 |   `- NFC_CTL = 3         enable + reset
 |- if cfg.reset: nand_reset_chip          command 0xFF (only cfg 0)
 |- nand_ecc_setup(cfg.ecc_bits, cfg.ecc_blk, cfg.rand)
 |      NFC_ECC_CTL = (keep bits 16-31 = seed) | mode << 12 | blk512 << 5 | rand << 9 | ECC_EN
 |      mode: 24 bit -> 1, 40 bit -> 4, 64 bit -> 8
 |- NFC_CTL: page size field (bits 8-11) from cfg.page/512, DDR type (bits 18-19) = cfg.ddr_type,
 |           bus width 8, CE0, RAM method (bit 14)
 |- NFC_TIMING_CTL: DDR delay/timing (only when ddr_type == 3, Toggle DDR)
 `- NFC_SPARE_AREA = page bytes
```

The randomizer seed bits are never written. `nand_controller_off` → `nand_ecc_ctl_reset` writes the reset value `0x4A800008` back,
so every page uses seed **0x4A80**, i.e. U-Boot's `brom_scrambler_seeds[] = { 0x4a80 }` (`-b`).

### 7.4 One page read

```
nand_read_page_1k(row, dst, 5cyc)             (nand_read_page_512 is identical with 512 B ECC blocks)
 |- NFC_CTL |= bit 14                     data through DMA
 |- n = nand_page_bytes() / 1024          ECC blocks per "page" (1 in 1 KiB mode)
 |- nand_ddma_setup(dst, bytes)           DDMA0: NFC_IO_DATA (0x01C03030) -> dst
 |- NFC_RCMD_SET   = 0x00E00530          read 00h/30h, random data out 05h/E0h
 |- NFC_SECTOR_NUM = n
 |- nand_wait_cmdfifo
 |- NFC_ADDR_LOW   = row << 16            (column 0)
 |- NFC_ADDR_HIGH  = row >> 16
 |- NFC_CMD        = 0x87E80000 | (3 + 5cyc) << 16
 |                   page op | data-swap | SEQ | CMD2 | wait R/B | CMD1 | data | send addr
 |                   address cycles = 4 (5cyc = 0) or 5 (5cyc = 1)
 |- nand_wait_all: cmd FIFO, CMD_INT, DDMA idle   (bounded; timeout -> return 2)
 `- NFC_ECC_ST & ((1 << n) - 1) != 0 -> return 3 (uncorrectable), else 0
```

### 7.5 nand_cfg_table (17 entries at 0xFFFF65AC)

Fields: `read_fn, ddr_type, reset, ddr_dly, ddr_tim, page/512, 5cyc, ecc_bits, rand, ecc_blk`.

| cfg | read_fn | DDR type | reset | DDR dly/tim | "page" read | addr cyc | ECC | ECC blk | rand |
|---:|---|---|:-:|---|---|:-:|---:|---:|:-:|
| **0** | **1k** | **SDR** | **yes** | – | **1 KiB** | **5** | **64** | **1024** | **on** |
| 1 | 512 | SDR | – | – | 1 KiB | 5 | 64 | 512 | on |
| 2 | 1k | SDR | – | – | 1 KiB | 4 | 64 | 1024 | on |
| 3 | 512 | SDR | – | – | 1 KiB | 4 | 64 | 512 | on |
| 4 | 1k | SDR | – | – | 8 KiB | 5 | 24 | 1024 | on |
| 5 | 1k | SDR | – | – | 8 KiB | 5 | 40 | 1024 | on |
| 6 | 1k | SDR | – | – | 4 KiB | 5 | 64 | 1024 | on |
| 7 | 512 | SDR | – | – | 4 KiB | 5 | 64 | 512 | on |
| 8 | 1k | Toggle | – | 1 / 0x3F | 1 KiB | 5 | 64 | 1024 | on |
| 9 | 1k | Toggle | – | 2 / 0x3F | 1 KiB | 5 | 64 | 1024 | on |
| 10 | 1k | Toggle | – | 3 / 0x3F | 1 KiB | 5 | 64 | 1024 | on |
| 11 | 512 | Toggle | – | 1 / 0x3F | 1 KiB | 5 | 64 | 512 | on |
| 12 | 512 | Toggle | – | 2 / 0x3F | 1 KiB | 5 | 64 | 512 | on |
| 13 | 512 | Toggle | – | 3 / 0x3F | 1 KiB | 5 | 64 | 512 | on |
| 14 | 512 | Toggle | – | 1 / 0x3F | 4 KiB | 5 | 64 | 512 | on |
| 15 | 512 | Toggle | – | 2 / 0x3F | 4 KiB | 5 | 64 | 512 | on |
| 16 | 512 | Toggle | – | 3 / 0x3F | 4 KiB | 5 | 64 | 512 | on |

With "page" sizes of 4 KiB and 8 KiB the image length is divided by 4 KiB or 8 KiB, so those configurations expect images built for that page size.
The CHIP image (and U-Boot's `NAND_SUNXI_SPL_*` = 64 / 1024 / 1024) matches **cfg 0, the first one tried**.

### 7.6 nand_try_copy

```
nand_try_copy(cfg, page)
 |- r = cfg.read_fn(page, 1, dst 0x0, cfg.5cyc)    first "page" -> header
 |     r == 2 / 3 -> return r
 |- egon_check_magic;  len % 1024 == 0             NO upper bound on len
 |- pages = len / nand_page_bytes()
 |- r = cfg.read_fn(page, pages, dst 0x0, cfg.5cyc)
 |- egon_check_sum(0x0, len)
 `- hdr.boot_media = 1;  return ok
```

---

## 8. SPI path

```
boot_try_spi
 |- spi_controller_on
 |   |- AHB gate SPI0 (bit 20), SPI0_CLK on (OSC24M)
 |   |- spi_pins_on        PC0-PC3 -> mux 3 (MOSI, MISO, CLK, CS0), pull-up on PC3
 |   |- AHB gate DMA
 |   |- SPI0_CLK_CTL = 0x1001   -> 24 MHz / (2 x (1+1)) = 6 MHz
 |   |- SPI0_DMA_CTL = 0x202     RX + TX DMA requests
 |   `- SPI0_CTL     = 0x4831F   master, enable, ...
 |- for method in spi_read_methods = { spi_read_03, spi_read_e8 }:
 |     method(addr 0, dst 0x0, 1 unit)               unit = 256 B
 |     egon_check_magic;  len % 512 == 0             NO upper bound on len
 |     method(addr 0, dst 0x0, len / 256 units)
 |     egon_check_sum -> ok: hdr.boot_media = 3; break
 `- spi_controller_off      DMA requests off, SPI off, pins back to reset, gates off

 spi_read_03 : [03h, A23..A16, A15..A8, 00h], reads in chunks of <= 2 KiB (standard SPI NOR)
 spi_read_e8 : [E8h, page << 9 (3 bytes), 4 dummy], 256 B per page       (AT45-style DataFlash)
 spi_xfer_dma: SPI0_BC/TC, NDMA1 TX (cmd buffer -> SPI0_TXDATA), NDMA0 RX (SPI0_RXDATA -> dst),
               start XCH, wait NDMA1, NDMA0, TC, then the INT_STA busy bit
```

---

## 9. eGON.BT0 header and validation

```
 offset  size  field (U-Boot struct boot_file_head)  BootROM use
 0x00    4     b_instruction                         executed: jump_to(0) lands here
 0x04    8     magic = "eGON.BT0"                    egon_check_magic (exact 8-byte compare)
 0x0C    4     check_sum                             egon_check_sum
 0x10    4     length                                alignment / bounds (table below)
 0x14    4     pub_head_size / "SPL" + version       ignored
 0x18    4     fel_script_address                    ignored (sunxi-fel / U-Boot use)
 0x1C    4     fel_uEnv_length                       ignored
 0x20    4     dt_name_offset                        ignored
 0x24    4     dram_size                             ignored
 0x28    4     boot_media                            WRITTEN (strb, low byte) after a successful load
```

`egon_check_sum(buf, len)`:

```
 saved = word[0x0C]; word[0x0C] = 0x5F0A6C39
 sum = 0; for each 32-bit word w in buf[0 .. len): sum += w
 word[0x0C] = saved
 ok  <=>  sum == saved
```

| Medium | First read | Length rule | Max length checked | Reads from |
|---|---|---|---|---|
| SD/MMC | 8 × 512 B | `len % 512 == 0` | `len <= 0x8000` | sector 16 (byte 8 KiB) |
| NAND | 1 "page" | `len % 1024 == 0` | **none** | pages 0, 64 … 448 |
| SPI | 256 B | `len % 512 == 0` | **none** | address 0 |

There is no other check: no hash, signature, key or eFuse/SID read (the SID block at `0x01C23800` is never accessed). `egon_check_image`
(magic plus checksum in one call) exists but is never called.

---

## 10. State at handoff

| | Normal boot → SPL | FEL `0x102` exec → host code |
|---|---|---|
| How | `jump_to(0)` = `mov pc, r0`; never returns | `blx addr` from `fel_handle_request`; **returning goes back to the FEL loop** |
| CPU mode | SVC, IRQ and FIQ masked | SVC, **IRQ enabled** (USB0 IRQ live in INTC), FIQ masked |
| MMU / caches | off / off | **MMU on** (flat map, table at 0x8000); caches off; L2 off |
| SCTLR.V | 1 (vectors in ROM) | 1 |
| CPU clock | OSC24M **24 MHz**; AXI /1, AHB /1, APB0 /2 | **PLL1 480 MHz**; AXI /4, AHB /2, APB0 /2 |
| sp | `0x7FF8` (after `boot_select`'s push) | inside the FEL SVC stack (< 0x7000) |
| Watchdog | off | off (boot_entry always runs before FEL) |
| Boot medium | controller off, pins at reset defaults | – |
| Clock gates left on | PIO; DMA unless NAND/SPI was tried (their exit turns DMA off) | USB0, PHY, PIO; DMA only if FEL was entered by the pin (before any medium was tried) |
| SRAM in use | only the image; dead BROM stack at the top of A2 | IRQ stack ≤ 0x2000, SVC stack ≤ 0x7000, 0x7D00–0x7EFF, page table 0x8000–0xBFFF |
| `0x28` | boot_media byte | untouched |

U-Boot SPL's `start.S` masks IRQ/FIQ, clears SCTLR.V and sets VBAR before doing anything else, so neither the
live FEL IRQ nor the ROM vectors can be reached once SPL runs. The CHIP takes the normal-boot column every time it boots from NAND.

---

## 11. FEL mode

### 11.1 Entry and initialisation

```
 boot_select fallback / FEL pin            sunxi-fel "spl" / U-Boot "go 0xffff0020"
                 \                          /
                  v                        v
 0xFFFF0020  fel_vector:  b fel_entry
 0xFFFF003C  fel_entry
   |- IRQ mode:  sp = 0x2000
   |- SVC mode (I/F masked): sp = 0x7000
   |- ACTLR.L2EN = 0;  SCTLR M/C/Z/I = 0;  SCTLR.V = 1
   |- CCU_CPU_AHB_APB0: CPU <- OSC24M, AHB /2
   |- CCU_USBPHY_CFG: PHY special clock (bit 8), delay, AHB gate USB0, PHY0 reset release (bit 0)
   |- TLB invalidate; TTBCR = 0; TTBR0 = 0x8000
   |- mmu_init_table:   4096 x 1 MiB identity sections, strongly ordered, AP = RW, domain 15;
   |                    0x000xxxxx (SRAM) and 0xFFFxxxxx (ROM) -> normal, non-cacheable
   |- DACR = 0x55555555 (all client);  SCTLR.M = 1
   `- fel_main
        |- fel_scratch_fill            0x7E00..0x7EFF = 0xCC
        |- build on the SVC stack: device/config/interface/2 endpoint descriptors,
        |  endpoint table, 3 xfer objects (EP0, bulk OUT, bulk IN), buffers;  fel_ctx (0x7D00) -> them
        |- irq_disable
        |- fel_usb_init
        |   |- musb_device_init
        |   |   |- INTC_EN0..2 = 0
        |   |   |- musb_disable_hs           POWER.HSENAB = 0  -> full speed (12 Mbit/s) only
        |   |   |- SRAMC_CTRL1 |= 1           SRAM block mapped to the USB controller
        |   |   |- FIFO sizes/addresses, EP0 + bulk IRQ enables, musb_config_bulk_eps
        |   |   |- usb_phy_connect
        |   |   |    ISCR: force ID high (device), DP/DM pull-ups, force VBUS valid if not sensed,
        |   |   |    wait for a session, pull-ups off, then
        |   |   |    fel_clock_up: PLL1 = 0x80001400 (24 MHz x 20 = 480 MHz), CPU <- PLL1
        |   |   `- POWER |= 0x40              soft-connect: host now sees 1f3a:efe8
        |   |- intc_enable_usb0              INTC_EN1 bit 6 (IRQ 38)
        |   `- irq_enable
        `- fel_loop:  for (;;) { fel_loop_hook(); fel_handle_request(); }
```

### 11.2 USB device as enumerated

```
 Device     bcdUSB 0x0110, class 0, EP0 64 B, VID 0x1F3A, PID 0xEFE8, bcdDevice 0x02B3,
            no strings (string 0 = LANGID 0x0409 only), 1 configuration
 Config     1 interface, bus powered, 300 mA
 Interface  class/subclass/protocol FF/FF/FF, 2 endpoints
 EP 0x01    bulk OUT, 64 B
 EP 0x82    bulk IN,  64 B
 EP0 reqs   GET_DESCRIPTOR (device/config/string 0), SET_ADDRESS, SET_CONFIGURATION, SET_INTERFACE,
            bRequest 0xFE -> one byte 0; other requests are acknowledged and ignored
            (only a SETUP packet that isn't 8 bytes is stalled)
```

### 11.3 One FEL request

```
  host (sunxi-fel)                                          BootROM
  ------------------------------------------------------------------------------------------
  AWUC {"AWUC", 0x12 = host->dev, len 16} --bulk OUT--> awuc_receive
  FEL request (16 B)                      --bulk OUT--> fel_recv_request
                                          <--bulk IN--- AWUS (13 B, "AWUS")       awus_send_status

  FEL request = { u16 cmd, u16 tag, u32 addr, u32 len, u32 pad }

  fel_handle_request(cmd):
     0x001 verify     reply 32 B: "AWUSBFEX", 0x00162500, 1, 1, 0x44, 8, scratchpad 0x7E00
     0x003 is_ready   reply {2, 500}
     0x004 get_ver    reply {1, 0}
     0x101 write      one AW transaction:  host data -> [addr, addr+len)       no range check
     0x103 read       one AW transaction:  [addr, addr+len) -> host            no range check
     0x102 exec       status first, musb_wait_tx_done, then  blx addr          no check
     0x002, 0x010, other: nothing, status = 1

  AWUC {"AWUC", 0x11 = dev->host, len 8}  --bulk OUT-->
                                          <--bulk IN--- FEL status {0xFFFF, tag, state} (8 B)
                                          <--bulk IN--- AWUS
```

### 11.4 Interrupt path

```
 IRQ -> vec_irq (0x18) -> irq_entry (0x2C): push r0-r12, lr; usb_irq_handler(); ldm ..., pc}^

 usb_irq_handler
  |- INTRUSB: bus reset -> EP0 state reset, FADDR = 0, bulk EPs re-configured
  |           suspend / resume -> acknowledged
  |- INTRTX bit 0 (EP0) -> usb_ep0_irq: SETUP decode (11.2), data stages, deferred SET_ADDRESS
  `- INTRTX / INTRRX bits 1..5 -> usb_bulk_irq -> musb_tx_packet / musb_rx_packet
                                    -> xfer_complete -> epN_xfer_done (busy = 0)
```

The foreground waits on `xfer->busy` (`xfer_wait_idle`), so all actual data movement happens in the IRQ handler.

---

## 12. Boot-half call tree

Generated from `out/brom.functions.txt`; the indirect calls (`cfg.read_fn`, SPI methods) are filled in by hand.

```
boot_entry
`-- boot_select
    |-- fel_pin_asserted
    |   `-- delay_loop
    |-- boot_try_mmc
    |   |-- mmc_init
    |   |   |-- mmc_pins_clk_on
    |   |   |-- mmc_controller_reset
    |   |   |-- mmc_card_identify
    |   |   |   |-- memcpy_words                 (mmc_clkcfg_template)
    |   |   |   |-- mmc_set_clock --- mmc_update_clock
    |   |   |   |-- mmc_detect_type ------------ mmc_cmd0_go_idle, mmc_send_cmd
    |   |   |   |-- sd_init_acmd41 ------------- mmc_cmd0_go_idle, mmc_send_cmd
    |   |   |   |-- mmc_init_cmd1 -------------- mmc_cmd0_go_idle, mmc_send_cmd
    |   |   |   |-- mmc_cmd2_all_send_cid ------ mmc_send_cmd
    |   |   |   `-- mmc_cmd3_get_rca ----------- mmc_send_cmd
    |   |   `-- mmc_card_setup
    |   |       |-- mmc_cmd7_select ------------ mmc_send_cmd
    |   |       `-- mmc_set_clock -------------- mmc_update_clock
    |   |-- mmc_set_latch_edge
    |   |-- mmc_read_blocks
    |   |   `-- mmc_read_data_pio -------------- mmc_send_cmd
    |   |-- egon_check_magic
    |   |-- egon_check_sum
    |   `-- mmc_exit --------------------------- mmc_pins_clk_off
    |-- boot_try_nand
    |   |-- nand_try_page0 / nand_scan_copies    (same callees)
    |   |   |-- nand_cfg_load ------------------ memcpy_words (nand_cfg_table[i])
    |   |   |-- nand_controller_config
    |   |   |   |-- nand_controller_on --------- nand_pins_on
    |   |   |   |-- nand_reset_chip ------------ nand_wait_cmdfifo, nand_wait_cmd_done
    |   |   |   `-- nand_ecc_setup
    |   |   |-- nand_try_copy
    |   |   |   |-- [cfg.read_fn] nand_read_pages_1k | nand_read_pages_512
    |   |   |   |   `-- nand_read_page_1k | nand_read_page_512
    |   |   |   |       |-- nand_page_bytes
    |   |   |   |       |-- nand_ddma_setup
    |   |   |   |       |-- nand_wait_cmdfifo
    |   |   |   |       |-- nand_wait_all -- nand_wait_cmdfifo, nand_wait_cmd_done, nand_wait_ddma
    |   |   |   |       `-- bits_low         (ECC status mask)
    |   |   |   |-- egon_check_magic
    |   |   |   |-- nand_page_bytes
    |   |   |   `-- egon_check_sum
    |   |   `-- nand_controller_off -------- nand_ecc_ctl_reset, nand_pins_off
    |-- boot_try_spi
    |   |-- spi_controller_on ---------------- spi_pins_on
    |   |-- spi_get_read_method                (spi_read_methods)
    |   |-- [method] spi_read_03 | spi_read_e8
    |   |   `-- spi_xfer_dma ----------------- ndma1_wait, ndma0_wait, spi_wait_tc, spi_wait_int_idle
    |   |-- egon_check_magic
    |   |-- egon_check_sum
    |   `-- spi_controller_off --------------- spi_pins_off
    `-- jump_to                                (0x00000000 or fel_vector)
```

Worst-case stack below `0x8000` (`scripts/stackdepth.py`): SD path **352 B**
(`boot_select 8 → boot_try_mmc 80 → mmc_init 16 → mmc_card_identify 40 → sd_init_acmd41 168 → mmc_cmd0_go_idle 24 → mmc_send_cmd 16`),
NAND path 192 B, SPI path 88 B.

---

## 13. Hardware touched

### 13.1 Pins

| Pins | Function set | When | Restored to |
|---|---|---|---|
| PF0–PF5 | mux 2 (SDC0), pull-ups | SDC0 attempt | `PF_CFG0 = 0x00404044` (reset: JTAG on PF0/1/3/5, UART0 on PF2/4), no pulls |
| PC0–PC19 | mux 2 (NAND), drive 1, pulls | each NAND config | `PC_CFG* = 0`, reset drive/pull values |
| PC6–PC11 | mux 3 (SDC2), pull-ups | SDC2 attempt | `PC_CFG0/1 = 0`, `PC_PULL0 = 0x5140` |
| PC0–PC3 | mux 3 (SPI0), pull-up on PC3 | SPI attempt | `PC_CFG0 = 0`, `PC_PULL0 = 0x5140` |
| SRAMC_VER bit 8 | read only (FEL pin) | first | – |
| **Port A, B, D, E, G** | **never touched** | | |

**The NAND is never selected during the SDC2/SPI0 probes.** PC4 (NCE0) isn't part of those muxes and keeps its reset pull-up
(`PC_PULL0 = 0x5140` has a pull-up on PC4). The NAND therefore ignores the CLE/ALE/WE/RE toggling on PC0–PC3 and PC6–PC11.

### 13.2 Peripheral blocks

| Block | Boot path | FEL |
|---|---|---|
| CCU | dividers, gates (DMA, PIO, MMC0, MMC2, NAND, SPI0), module clocks | dividers, USB gates/PHY, **PLL1 = 480 MHz** |
| Watchdog | disabled | – |
| PIO | ports C and F | – |
| SD/MMC 0 and 2 | PIO reads | – |
| NFC + DDMA0 | NAND | – |
| SPI0 + NDMA0/1 | SPI | – |
| SRAM controller | FEL pin read | SRAM → USB mapping |
| USB OTG (MUSB) + ISCR | – | device mode |
| INTC | – | all off, then USB0 only |
| **SID / eFuse, TWI (AXP209), UART, DRAM controller, RTC, timers, other PLLs** | **never** | **never** |

---

## 14. Findings

1. **No authentication anywhere.** The only checks are the `eGON.BT0` magic and an additive checksum. The SID/eFuse block is never read,
   and no code path has a "secure" mode. `egon_check_image` is unused.
2. **It touches very little hardware.** There's no PMIC (TWI) access, no DRAM initialisation, no UART output, and no PLL changes on the boot path.
   Each storage attempt cleans up after itself.
3. **The vectors stay in the ROM** (SCTLR.V = 1 at handoff). In the ROM, every exception except IRQ hangs (`b .`), and IRQ goes into the FEL USB handler.
   U-Boot clears V and sets VBAR at once.
4. **Image size limits don't account for the BootROM's own stack.** The NAND and SPI paths have no maximum at all, and SD allows up to `0x8000`.
   The live stack reaches down to `0x7EA0` (SD), so an image longer than about **0x7E00** would overwrite the stack during the read.
   That isn't a security boundary, since nothing is authenticated, but it makes **~31 KiB the real ceiling**. U-Boot's `0x5FA0` is well inside it.
5. **NAND copy search:** physical pages 0, 64, …, 448 (two 4 MiB blocks on this Hynix), 17 controller configurations, cfg 0 first
   (64-bit/1 KiB ECC, 1 KiB per page, randomizer with the fixed seed 0x4A80, NAND RESET first). This matches NTC's and U-Boot's `-b` layout.
6. **The SDC2/SPI0 fallbacks can't disturb the NAND**: CE0 stays deasserted, see 13.1.
7. **FEL is full access and unauthenticated by design.** Read, write and execute work at any address and length. Exec is a *call*, which is how
   SPL returns into FEL. FEL also turns the MMU on, enables IRQs, and **raises the CPU to 480 MHz via PLL1**, unlike the normal boot path (24 MHz).
8. **FEL USB is full-speed only** (HSENAB cleared, bcdUSB 1.10, 64-byte bulk), which explains slow `sunxi-fel` transfers.
9. **Dead code:** a 20-function CP15 cache/TLB/CPSR library at `0x25E4–0x28E4`, plus `egon_check_image`. None of it is reachable.
10. **Port E is never configured**, so SD on PE4–PE9 can't boot from ROM: SD on port E needs the "almost SD boot" approach, with the SPL in NAND and U-Boot and the system on the SD card.

---

## 15. Function and symbol reference

Generated by `scripts/gen_tables.py` from `scripts/labels.tsv`, which also drives the Ghidra names in `out/brom.c`.
"Bytes" is the Ghidra function body size; "Callers" counts direct calls only (NAND/SPI read methods are called indirectly through tables).

#### exception vectors / trampolines (FEL half)

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF0000` | `vectors` | data |  | ARM exception vector table (SCTLR.V=1 at reset, so the CPU uses 0xFFFF0000) |
| `FFFF0004` | `vec_undef` | 4 | 0 | Undefined instruction -> b vec_hang |
| `FFFF0008` | `vec_svc` | 4 | 0 | SVC -> b vec_hang |
| `FFFF000C` | `vec_pabort` | 4 | 0 | Prefetch abort -> b vec_hang |
| `FFFF0010` | `vec_dabort` | 4 | 0 | Data abort -> b vec_hang |
| `FFFF0014` | `vec_reserved` | 4 | 0 | Reserved -> b vec_hang |
| `FFFF0018` | `vec_irq` | 4 | 0 | IRQ -> irq_entry (only used by FEL's USB driver) |
| `FFFF001C` | `vec_fiq` | 4 | 0 | FIQ -> b vec_hang |
| `FFFF0020` | `fel_vector` | data |  | Documented FEL entry: b fel_entry. U-Boot SPL / sunxi-fel jump here to (re)enter FEL |
| `FFFF0024` | `vec_hang` | 4 | 0 | b . (infinite loop) |
| `FFFF0028` | `reset_trampoline` | 4 | 0 | ldr pc,=0xffff4000 (reset vector target) |
| `FFFF002C` | `irq_entry` | 16 | 0 | IRQ prologue: save regs, call usb_irq_handler, return with ^ |
| `FFFF003C` | `fel_entry` | 260 | 0 | FEL init: SVC/IRQ stacks, caches off, CPU on OSC24M, USB PHY clocks, flat MMU at 0x8000, MMU on |

#### FEL: small libc

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF014C` | `memcpy8` | 40 | 4 | byte-wise memcpy(dst, src, n) |
| `FFFF0174` | `memset8` | 32 | 9 | byte-wise memset(dst, c, n) |
| `FFFF0194` | `delay_10k` | 32 | 1 | busy loop, 10000 iterations |
| `FFFF01B4` | `delay_n10k` | 40 | 0 | delay_10k() x n |
| `FFFF01DC` | `fel_loop_hook` | 4 | 1 | empty hook, called every FEL loop iteration |
| `FFFF01E0` | `fel_init_hook` | 4 | 1 | empty hook, called at end of fel_usb_init |
| `FFFF01E4` | `xfer_wait_idle` | 28 | 3 | spin until xfer->busy (+0x18) != 1 |

#### FEL: AW USB transport (AWUC / AWUS)

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF0200` | `awuc_req_clear` | 40 | 1 | zero a 0x22-byte AWUC request buffer |
| `FFFF0228` | `xfer_setup` | 32 | 3 | xfer = {buf, len, 0, done=0, busy=1} |
| `FFFF0248` | `awuc_receive` | 128 | 1 | receive the 32-byte AWUC request on bulk OUT |
| `FFFF02C8` | `awuc_data_phase` | 108 | 1 | move data on bulk IN (dir=1) or OUT (dir=0) |
| `FFFF0334` | `awuc_dispatch_dir` | 112 | 1 | AWUC cmd 0x11 = device->host (IN), 0x12 = host->device (OUT) |
| `FFFF03A4` | `awus_send_status` | 112 | 1 | send the 13-byte "AWUS" status on bulk IN |
| `FFFF0414` | `aw_usb_transaction` | 84 | 7 | one AWUC -> data -> AWUS round trip |
| `FFFF0468` | `aw_usb_transaction_w` | 28 | 1 | wrapper around aw_usb_transaction |
| `FFFF0484` | `fel_buf_desc` | 60 | 7 | fill the static {addr, len, 2} descriptor at SRAM 0x7d04 (no range checks) |

#### FEL: protocol

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF04C0` | `fel_cmd_verify` | 128 | 1 | FEL 0x001: reply "AWUSBFEX", SoC 0x1625, ver 1, 0x44, 8, scratchpad 0x7e00 |
| `FFFF0540` | `fel_cmd_get_ver` | 76 | 1 | FEL 0x004: reply {1, 0} |
| `FFFF058C` | `fel_cmd_is_ready` | 76 | 1 | FEL 0x003: reply {2, 500} |
| `FFFF05D8` | `fel_cmd_write` | 100 | 1 | FEL 0x101 (download): host data -> any address |
| `FFFF063C` | `fel_cmd_read` | 100 | 1 | FEL 0x103 (upload): any address -> host |
| `FFFF06A0` | `fel_cmd_exec_addr` | 40 | 1 | FEL 0x102: fetch the execute address from the request |
| `FFFF06E0` | `fel_send_status` | 84 | 1 | send the 8-byte FEL status {0xffff, tag, state} |
| `FFFF0734` | `fel_recv_request` | 68 | 1 | receive the 16-byte FEL request |
| `FFFF0778` | `fel_handle_request` | 360 | 1 | FEL dispatcher: 0x001/0x003/0x004/0x101/0x102/0x103; others return status 1 |
| `FFFF08E0` | `fel_loop` | 36 | 1 | for (;;) { fel_loop_hook(); fel_handle_request(); } |
| `FFFF0904` | `ep0_xfer_done` | 12 | 0 | xfer callback: busy = 0 |
| `FFFF0910` | `ep2_xfer_done` | 12 | 0 | xfer callback: busy = 0 |
| `FFFF091C` | `ep1_xfer_done` | 12 | 0 | xfer callback: busy = 0 |

#### FEL: CPU / INTC helpers

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF0928` | `intc_enable_usb0` | 24 | 1 | INTC_EN1 \|= 0x40 (IRQ 38 = USB0) |
| `FFFF0940` | `irq_disable` | 20 | 5 | CPSR.I = 1 |
| `FFFF0954` | `irq_enable` | 20 | 2 | CPSR.I = 0 |

#### FEL: USB device stack (Mentor MUSB core)

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF0968` | `musb_set_index` | 12 | 6 | USB_EPIND = ep |
| `FFFF0974` | `musb_get_index` | 12 | 2 | return USB_EPIND |
| `FFFF0980` | `usb_desc_device` | 100 | 1 | device descriptor: bcdUSB 0x0110, ep0 64, VID 0x1f3a PID 0xefe8 bcdDevice 0x02b3 |
| `FFFF09E4` | `usb_desc_config` | 64 | 1 | config descriptor: 1 interface, bus powered, 300 mA |
| `FFFF0A24` | `usb_desc_interface` | 64 | 1 | interface descriptor: class ff/ff/ff, 2 endpoints |
| `FFFF0A64` | `usb_desc_ep_out` | 52 | 1 | endpoint 0x01 bulk OUT, 64 bytes |
| `FFFF0A98` | `usb_desc_ep_in` | 52 | 1 | endpoint 0x82 bulk IN, 64 bytes |
| `FFFF0ACC` | `usb_ep_pair` | 12 | 1 | {ep_in, ep_out} |
| `FFFF0AD8` | `usb_stub_a` | 4 | 1 | empty |
| `FFFF0ADC` | `usb_stub_b` | 4 | 1 | empty |
| `FFFF0AE0` | `usb_stub_c` | 4 | 1 | empty |
| `FFFF0AE4` | `usb_ep_table_init` | 152 | 1 | endpoint state table (ep0 + 2 bulk) |
| `FFFF0B7C` | `usb_ctx_init` | 40 | 1 | USB context: buffers + xfer objects |
| `FFFF0BA4` | `xfer_ep0_init` | 44 | 1 | control xfer object, callback ep0_xfer_done |
| `FFFF0BD0` | `xfer_ep1_init` | 48 | 1 | bulk OUT xfer object, callback ep1_xfer_done |
| `FFFF0C00` | `xfer_ep2_init` | 48 | 1 | bulk IN xfer object, callback ep2_xfer_done |
| `FFFF0C30` | `usb_bind_xfers` | 20 | 1 | attach xfer objects to the endpoint table |
| `FFFF0C44` | `musb_disable_hs` | 28 | 1 | USB_POWER &= ~HSENAB (0x20): FEL is full-speed only |
| `FFFF0C60` | `fel_clock_up` | 112 | 1 | PLL1 = 0x80001400 (24 MHz x 20 = 480 MHz); CPU <- PLL1, AXI /4, AHB /2, APB0 /2 |
| `FFFF0CD0` | `usb_iscr_force_id` | 24 | 1 | USB_ISCR \|= FORCE_ID_HIGH (device mode) |
| `FFFF0CE8` | `usb_iscr_dpdm_pullup` | 60 | 1 | USB_ISCR \|= DPDM_PULLUP_EN, then also bits 10-11 |
| `FFFF0D24` | `usb_iscr_force_vbus` | 72 | 1 | if DEVCTL VBUS level != valid: USB_ISCR \|= FORCE_VBUS_HIGH |
| `FFFF0D6C` | `usb_iscr_dpdm_off` | 24 | 1 | USB_ISCR &= ~DPDM_PULLUP_EN |
| `FFFF0D84` | `usb_session_valid` | 56 | 1 | DEVCTL: B-device && session |
| `FFFF0DBC` | `usb_phy_connect` | 96 | 1 | INTC off, force ID/VBUS, wait for the session, then fel_clock_up() |
| `FFFF0E1C` | `musb_ep_config` | 144 | 1 | program MAXP and enable the endpoint interrupt |
| `FFFF0EAC` | `musb_config_bulk_eps` | 36 | 2 | musb_ep_config for both bulk endpoints |
| `FFFF0ED0` | `musb_device_init` | 180 | 1 | SRAMC: SRAM -> USB, FIFO layout, IRQ enables, connect, soft-connect |
| `FFFF0F84` | `fel_usb_init` | 56 | 1 | musb_device_init + INTC USB0 + CPU IRQ on |
| `FFFF0FBC` | `musb_ep_fifo` | 204 | 2 | endpoint -> FIFO register address (USB_OTG + 4*ep) |
| `FFFF1088` | `usb_stub_d` | 4 | 1 | empty |
| `FFFF108C` | `xfer_complete` | 40 | 2 | xfer->busy = v; call xfer->callback |
| `FFFF10B4` | `musb_tx_packet` | 384 | 3 | IN: copy the next packet into the FIFO, set TxPktRdy |
| `FFFF1234` | `musb_rx_packet` | 448 | 3 | OUT: drain the FIFO into the xfer buffer |
| `FFFF13F4` | `usb_xfer_submit` | 500 | 1 | start a transfer on an endpoint |
| `FFFF15E8` | `usb_xfer_submit_w` | 36 | 4 | wrapper around usb_xfer_submit |
| `FFFF160C` | `usb_ctrl_state_init` | 20 | 1 | zero 3 words |
| `FFFF1620` | `musb_ep0_read_setup` | 124 | 1 | read the 8-byte SETUP packet from FIFO0 |
| `FFFF169C` | `usb_build_config_desc` | 172 | 1 | concatenate config+interface+2 endpoint descriptors (32 bytes) |
| `FFFF1778` | `usb_ep0_get_descriptor` | 376 | 1 | GET_DESCRIPTOR (device/config/string 0 = LANGID 0x0409); bRequest 0xFE -> 1 byte 0 |
| `FFFF18F0` | `usb_ep0_irq` | 776 | 1 | EP0 state machine: SET_ADDRESS/SET_CONFIGURATION/SET_INTERFACE/GET_DESCRIPTOR |
| `FFFF1BF8` | `usb_bulk_irq` | 296 | 1 | bulk endpoint interrupt: continue the RX/TX transfer |
| `FFFF1D20` | `usb_irq_handler` | 712 | 1 | top-level USB interrupt: reset/suspend/resume, EP0, bulk endpoints |
| `FFFF1FE8` | `fel_scratch_fill` | 24 | 1 | memset(0x7e00, 0xcc, 0x100) |
| `FFFF2000` | `fel_main` | 576 | 1 | build descriptors and xfer objects on the stack, fel_usb_init(), fel_loop() |
| `FFFF2240` | `musb_wait_tx_done` | 84 | 1 | wait for TXCSR.TxPktRdy == 0 (bounded) |
| `FFFF2294` | `musb_get_intrusb` | 36 | 2 | cached read of USB_INTRUSB |
| `FFFF22B8` | `musb_ack_intrtx` | 32 | 1 | clear a TX interrupt bit |
| `FFFF22D8` | `musb_ack_intrusb` | 32 | 1 | clear a USB interrupt bit |
| `FFFF22F8` | `musb_fifo_write` | 112 | 1 | copy bytes into an endpoint FIFO |
| `FFFF2368` | `musb_fifo_read` | 212 | 1 | copy bytes out of an endpoint FIFO |

#### FEL: MMU / caches (CP15)

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF243C` | `mmu_section_normal` | 52 | 1 | page-table entry for a 1 MiB section: TEX=1 (normal, non-cacheable) |
| `FFFF2470` | `mmu_build_flat_table` | 60 | 1 | 4096 x 1 MiB identity sections at 0x8000, strongly ordered, AP=RW, domain 15 |
| `FFFF24AC` | `mmu_mark_sram_brom` | 24 | 1 | sections 0x000xxxxx (SRAM) and 0xfffxxxxx (BROM) -> normal |
| `FFFF24C4` | `mmu_init_table` | 16 | 1 | mmu_build_flat_table + mmu_mark_sram_brom |
| `FFFF24D8` | `memcpy_fast` | 268 | 1 | optimised memcpy (unrolled LDM/STM) |
| `FFFF25E4` | `cp15_bp_enable` | 56 | 0 | SCTLR.Z = 1 (unused) |
| `FFFF261C` | `cp15_icache_enable` | 24 | 0 | SCTLR.I = 1 (unused) |
| `FFFF2634` | `cp15_dcache_enable` | 24 | 0 | SCTLR.C = 1 (unused) |
| `FFFF264C` | `cp15_l2_enable` | 24 | 0 | ACTLR.L2EN = 1 (unused) |
| `FFFF2664` | `cp15_mmu_enable` | 24 | 0 | SCTLR.M = 1 (unused) |
| `FFFF267C` | `cp15_caches_mmu_off` | 48 | 0 | ACTLR.L2EN = 0; SCTLR M/C/Z/I = 0 (unused) |
| `FFFF26AC` | `v7_dcache_clean_inv_all` | 148 | 1 | set/way clean+invalidate of all data caches (unused) |
| `FFFF2740` | `icache_invalidate_all` | 20 | 1 | ICIALLU (unused) |
| `FFFF2754` | `cache_flush_all` | 20 | 0 | icache_invalidate_all + v7_dcache_clean_inv_all (unused) |
| `FFFF2768` | `cache_sync_range` | 64 | 0 | DCCMVAU + ICIMVAU per 64 B line, then BPIALL (unused) |
| `FFFF27A8` | `dcache_flush_range` | 44 | 0 | DCCIMVAC per line (unused) |
| `FFFF27D4` | `dcache_clean_range` | 44 | 0 | DCCMVAC per line (unused) |
| `FFFF2800` | `dcache_inval_range` | 64 | 0 | DCIMVAC per line, partial lines cleaned first (unused) |
| `FFFF2840` | `tlb_invalidate_all` | 24 | 0 | ITLBIALL + DTLBIALL (unused) |
| `FFFF2858` | `irq_enable_save` | 24 | 0 | CPSR.I = 0 (unused) |
| `FFFF2870` | `irq_disable_save` | 24 | 0 | CPSR.I = 1 (unused) |
| `FFFF2888` | `fiq_enable_save` | 24 | 0 | CPSR.F = 0 (unused) |
| `FFFF28A0` | `fiq_disable_save` | 24 | 0 | CPSR.F = 1 (unused) |
| `FFFF28B8` | `cp15_high_vectors_on` | 24 | 0 | SCTLR.V = 1 (unused) |
| `FFFF28D0` | `cp15_high_vectors_off` | 24 | 0 | SCTLR.V = 0 (unused) |

#### boot half: entry and selection

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF4000` | `brm_header_jump` | 4 | 0 | first word of the eGON.BRM header: b boot_entry |
| `FFFF4004` | `egon_brm_magic` | data |  | "eGON.BRM" + 0x20 + "1100" "1100" "1625" |
| `FFFF4020` | `boot_entry` | 140 | 0 | reset path: SVC + IRQ/FIQ masked, MMU/caches off, watchdog off, clocks /1, sp=0x8000 |
| `FFFF40B4` | `boot_select` | 140 | 1 | FEL pin -> SDC0 -> NAND -> SDC2 -> SPI0 -> FEL; jump_to(0) on success |

#### boot half: SD/MMC (PIO, 1-bit bus)

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF4144` | `mmc_cmd0_go_idle` | 116 | 3 | CMD0 with the 80-clock init sequence |
| `FFFF41B8` | `mmc_cmd7_select` | 156 | 1 | CMD7 select card (arg = RCA << 16) |
| `FFFF4254` | `mmc_detect_type` | 320 | 1 | CMD0, CMD8(0x1AA) -> SD v2; else CMD55+ACMD41 -> SD v1; else MMC |
| `FFFF4394` | `sd_init_acmd41` | 512 | 1 | CMD55+ACMD41 loop (<= 200 tries), HCS if CMD8 answered; CCS -> block addressing |
| `FFFF4594` | `mmc_init_cmd1` | 280 | 1 | CMD1 loop (<= 200 tries), sector-mode bit -> block addressing |
| `FFFF46AC` | `mmc_cmd2_all_send_cid` | 136 | 1 | CMD2 |
| `FFFF4734` | `mmc_cmd3_get_rca` | 168 | 1 | CMD3; RCA = resp >> 16 |
| `FFFF47DC` | `mmc_card_identify` | 248 | 1 | 200 kHz clock, detect type, init, CID, RCA |
| `FFFF48D4` | `mmc_card_setup` | 128 | 1 | CMD7, then 12 MHz, block size 512, max timeouts |
| `FFFF4954` | `mmc_init` | 112 | 1 | mmc_pins_clk_on + mmc_controller_reset + identify + setup |
| `FFFF49C4` | `mmc_exit` | 20 | 1 | mmc_pins_clk_off |
| `FFFF49D8` | `mmc_read_blocks` | 260 | 1 | CMD17 (1 block) / CMD18 + auto-stop (n blocks); byte or block address |
| `FFFF4ADC` | `mmc_set_latch_edge` | 36 | 1 | GCTRL bit 9 (Linux: SDXC_POSEDGE_LATCH_DATA); reads are tried with 0, then 1 |
| `FFFF4B10` | `mmc_update_clock` | 104 | 1 | CMD reg = 0x80202000 (update clock only), wait; HLE -> error |
| `FFFF4B78` | `mmc_pins_clk_on` | 156 | 1 | SDC0: PF0-5 mux 2 + pull-ups; SDC2: PC6-11 mux 3 + pull-ups; AHB gate, CLK = OSC24M |
| `FFFF4C14` | `mmc_controller_reset` | 116 | 1 | GCTRL soft/FIFO/DMA reset, clear RINT, AHB access, FIFO thresholds |
| `FFFF4C88` | `mmc_pins_clk_off` | 120 | 1 | restore pins to reset defaults (PF_CFG0 0x00404044 / PC 0), gates off |
| `FFFF4D00` | `mmc_set_clock` | 224 | 2 | card clock off, divider, on (24 MHz / 2n); bus width 1; block size; timeout |
| `FFFF4DE0` | `mmc_send_cmd` | 332 | 8 | issue a command, wait CMD_DONE, check RTO/RE/RCE, read the response |
| `FFFF4F2C` | `mmc_read_data_pio` | 416 | 1 | byte count, command, poll FIFO level, copy words from FIFO (+0x100), check DCRC/DRTO/... |
| `FFFF50EC` | `boot_try_mmc` | 400 | 1 | read 8 sectors at sector 16 -> magic, len <= 0x8000, 512-aligned -> read len -> checksum -> boot_media |

#### boot half: NAND

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF528C` | `nand_try_copy` | 300 | 2 | at page P: read 1 page -> magic, len 1 KiB-aligned (no max) -> read len -> checksum -> boot_media=1 |
| `FFFF53B8` | `nand_scan_copies` | 136 | 1 | pass 2: for cfg 0..16, for page 64..448 step 64: nand_try_copy |
| `FFFF5440` | `nand_try_page0` | 100 | 1 | pass 1: for cfg 0..16: nand_try_copy(page 0) |
| `FFFF54A4` | `boot_try_nand` | 52 | 1 | nand_try_page0 \|\| nand_scan_copies |
| `FFFF54E4` | `nand_cfg_load` | 40 | 2 | copy nand_cfg_table[i] (0x28 bytes) to the stack |
| `FFFF5510` | `bits_low` | 48 | 2 | x & ((1 << n) - 1) |
| `FFFF5540` | `nand_ddma_setup` | 56 | 2 | DDMA0: NFC_IO_DATA -> SRAM dst, n bytes, start |
| `FFFF5578` | `nand_wait_ddma` | 52 | 1 | wait DDMA0 busy == 0 (bounded; 2 = timeout) |
| `FFFF55AC` | `nand_wait_cmd_done` | 52 | 2 | wait NFC_ST.CMD_INT (bounded) |
| `FFFF55E0` | `nand_wait_cmdfifo` | 52 | 4 | wait NFC_ST.CMD_FIFO not full (bounded) |
| `FFFF5614` | `nand_wait_all` | 96 | 2 | cmd FIFO, command done, DMA done |
| `FFFF5674` | `nand_reset_chip` | 72 | 1 | NAND command 0xFF (RESET), wait |
| `FFFF56BC` | `nand_read_page_1k` | 324 | 1 | read one page with 1 KiB ECC blocks: addr row = page, SEQ read, DDMA; ECC_ST -> 3 on error |
| `FFFF5800` | `nand_read_page_512` | 324 | 1 | same with 512 B ECC blocks |
| `FFFF5944` | `nand_read_pages_1k` | 92 | 0 | read n consecutive pages (1 KiB ECC) |
| `FFFF59A0` | `nand_read_pages_512` | 92 | 0 | read n consecutive pages (512 B ECC) |
| `FFFF5A18` | `nand_pins_on` | 60 | 1 | PC0-19 mux 2, drive 1, pulls |
| `FFFF5A54` | `nand_controller_on` | 152 | 1 | pins, AHB gate, NAND_SCLK from OSC24M, NFC_CTL = enable\|reset |
| `FFFF5AEC` | `nand_pins_off` | 56 | 1 | PC pins back to reset defaults |
| `FFFF5B24` | `nand_ecc_ctl_reset` | 16 | 1 | NFC_ECC_CTL = 0x4a800008 (reset value; seed 0x4a80) |
| `FFFF5B34` | `nand_controller_off` | 88 | 2 | ECC reset, NFC off, clock + gates off, pins off |
| `FFFF5B8C` | `nand_ecc_setup` | 172 | 1 | ECC_CTL: enable, mode (24/40/64), 512/1024 block, randomizer enable |
| `FFFF5C38` | `nand_controller_config` | 308 | 2 | apply a cfg: controller on, optional reset, ECC, page size, DDR type/timing, spare offset |
| `FFFF5D6C` | `nand_page_bytes` | 96 | 5 | NFC_CTL page size field -> 1 KiB / 4 KiB / 8 KiB |

#### boot half: SPI NOR / DataFlash

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF5DE8` | `boot_try_spi` | 204 | 1 | for method 0..1: read 256 B at 0 -> magic, 512-aligned (no max) -> read len -> checksum -> boot_media=3 |
| `FFFF5EC0` | `spi_pins_on` | 36 | 1 | PC0-3 mux 3, pull-up on CS0 |
| `FFFF5EE4` | `spi_controller_on` | 96 | 1 | gates, SPI0 clock, pins, SPI_CLK = 6 MHz, DMA requests, master enable |
| `FFFF5F44` | `spi_pins_off` | 24 | 1 | PC pins back to reset defaults |
| `FFFF5F5C` | `spi_controller_off` | 92 | 1 | DMA requests off, SPI off, pins off, gates off |
| `FFFF5FB8` | `ndma0_wait` | 52 | 1 | wait NDMA0 busy == 0 |
| `FFFF5FEC` | `ndma1_wait` | 52 | 1 | wait NDMA1 busy == 0 |
| `FFFF6020` | `spi_wait_int_idle` | 60 | 1 | wait SPI_INT_STA bit 31 clear |
| `FFFF605C` | `spi_wait_tc` | 52 | 1 | wait SPI_INT_STA.TC (bit 16) |
| `FFFF6090` | `spi_xfer_dma` | 396 | 2 | BC/TC, NDMA1 TX cmd, NDMA0 RX data, XCH, wait |
| `FFFF621C` | `spi_read_03` | 152 | 0 | READ (0x03) + 24-bit address, 2 KiB chunks; count in 256 B units |
| `FFFF62B4` | `spi_read_e8` | 136 | 0 | legacy DataFlash 0xE8 continuous read, 256 B per 512 B address step |
| `FFFF633C` | `spi_get_read_method` | 28 | 1 | {spi_read_03, spi_read_e8}[i] |

#### boot half: image check and utilities

| Address | Name | Bytes | Callers | Description |
|---|---|---:|---:|---|
| `FFFF6374` | `egon_check_magic` | 76 | 4 | memcmp(hdr + 4, "eGON.BT0", 8) |
| `FFFF63C0` | `egon_check_sum` | 148 | 4 | sum32 of image with hdr[0x0c] = 0x5F0A6C39 == stored checksum |
| `FFFF6454` | `egon_check_image` | 72 | 0 | magic + checksum (no callers) |
| `FFFF64A0` | `delay_loop` | 24 | 1 | busy loop n iterations |
| `FFFF64B8` | `fel_pin_asserted` | 80 | 1 | 4 samples of SRAMC_VER bit 8; returns nonzero (-1) if all 4 are 0 |
| `FFFF650C` | `memcpy_words` | 132 | 2 | memcpy with LDM/STM |
| `FFFF6590` | `jump_to` | 4 | 1 | mov pc, r0 (only ever 0x0 or fel_vector) |
| `FFFF6594` | `mmc_clkcfg_template` | data |  | {div 0, 0, 1, 512, 0xffffff, 0xff}; div patched to 0x3c (200 kHz) for identification |
| `FFFF65AC` | `nand_cfg_table` | data |  | 17 x 0x28: {read_fn, ddr_type, reset, ddr_dly, ddr_tim, page/512, 5cyc, ecc_bits, rand, ecc_blk} |
| `FFFF6854` | `spi_read_methods` | data |  | {spi_read_03, spi_read_e8} |

#### SRAM (data at fixed addresses)

| Address | Name | Notes |
|---|---|---|
| `00000000` | `spl_load_base` | SPL is loaded here and entered here (eGON header start) |
| `00000004` | `egon_hdr_magic` | "eGON.BT0" |
| `0000000C` | `egon_hdr_checksum` | checksum word |
| `00000010` | `egon_hdr_length` | image length |
| `00000028` | `egon_hdr_boot_media` | written by BROM: 0 SDC0, 1 NAND, 2 SDC2, 3 SPI0 |
| `00002000` | `fel_irq_stack_top` | FEL IRQ-mode stack top |
| `00007000` | `fel_svc_stack_top` | FEL SVC-mode stack top |
| `00007D00` | `fel_ctx` | pointer to the FEL USB context (on the FEL stack) |
| `00007D04` | `fel_xfer_desc` | static {addr, len, 2} buffer descriptor |
| `00007E00` | `fel_scratchpad` | 256 B, filled with 0xcc; reported by FEL verify |
| `00008000` | `boot_stack_top` | boot path sp; FEL also puts its 16 KiB MMU table here |

#### peripheral registers

| Address | Name | Notes |
|---|---|---|
| `01C00004` | `SRAMC_CTRL1` | bit 0: map SRAM block to USB0 (FEL) |
| `01C00024` | `SRAMC_VER` | bit 8 = FEL / boot-select pin level |
| `01C02000` | `DMA_IRQ_EN` | DMA base |
| `01C02100` | `NDMA0_CFG` | normal DMA channel 0 (SPI RX) |
| `01C02104` | `NDMA0_SRC` |  |
| `01C02108` | `NDMA0_DST` |  |
| `01C0210C` | `NDMA0_BC` |  |
| `01C02120` | `NDMA1_CFG` | normal DMA channel 1 (SPI TX) |
| `01C02124` | `NDMA1_SRC` |  |
| `01C02128` | `NDMA1_DST` |  |
| `01C0212C` | `NDMA1_BC` |  |
| `01C02300` | `DDMA0_CFG` | dedicated DMA channel 0 (NAND) |
| `01C02304` | `DDMA0_SRC` |  |
| `01C02308` | `DDMA0_DST` |  |
| `01C0230C` | `DDMA0_BC` |  |
| `01C02318` | `DDMA0_PARA` |  |
| `01C03000` | `NFC_CTL` | enable, reset, page size, DDR type, RAM method |
| `01C03004` | `NFC_ST` | status |
| `01C0300C` | `NFC_TIMING_CTL` | DDR delay / timing |
| `01C03014` | `NFC_ADDR_LOW` | column \| row << 16 |
| `01C03018` | `NFC_ADDR_HIGH` | row >> 16 |
| `01C0301C` | `NFC_SECTOR_NUM` | ECC blocks per read |
| `01C03024` | `NFC_CMD` | command |
| `01C03028` | `NFC_RCMD_SET` | read commands 00h/30h, 05h/E0h |
| `01C03030` | `NFC_IO_DATA` | data port (DMA source) |
| `01C03034` | `NFC_ECC_CTL` | ECC enable/mode/block, randomizer enable + seed |
| `01C03038` | `NFC_ECC_ST` | per-block ECC error bits |
| `01C030A0` | `NFC_SPARE_AREA` | spare area offset |
| `01C05000` | `SPI0_RXDATA` |  |
| `01C05004` | `SPI0_TXDATA` |  |
| `01C05008` | `SPI0_CTL` |  |
| `01C05010` | `SPI0_INT_STA` |  |
| `01C05014` | `SPI0_DMA_CTL` |  |
| `01C0501C` | `SPI0_CLK_CTL` |  |
| `01C05020` | `SPI0_BC` | burst count |
| `01C05024` | `SPI0_TC` | transmit count |
| `01C0F100` | `MMC0_FIFO` | SD0 data FIFO (MMC2 FIFO is +0x2000) |
| `01C13040` | `USB_POWER` | MUSB POWER (HSENAB = 0x20, soft-connect = 0x40) |
| `01C13041` | `USB_DEVCTL` | MUSB DEVCTL |
| `01C13042` | `USB_EPIND` | MUSB endpoint index |
| `01C13044` | `USB_INTRTX` |  |
| `01C13046` | `USB_INTRRX` |  |
| `01C13048` | `USB_INTRTXE` |  |
| `01C1304A` | `USB_INTRRXE` |  |
| `01C1304C` | `USB_INTRUSB` |  |
| `01C13050` | `USB_INTRUSBE` |  |
| `01C13080` | `USB_TXMAXP` |  |
| `01C13082` | `USB_CSR0_TXCSR` |  |
| `01C13084` | `USB_RXMAXP` |  |
| `01C13086` | `USB_RXCSR` |  |
| `01C13088` | `USB_COUNT` | COUNT0 / RXCOUNT |
| `01C13090` | `USB_TXFIFOSZ` |  |
| `01C13092` | `USB_TXFIFOADD` |  |
| `01C13094` | `USB_RXFIFOSZ` |  |
| `01C13096` | `USB_RXFIFOADD` |  |
| `01C13098` | `USB_FADDR` | function address (SET_ADDRESS) |
| `01C13400` | `USB_ISCR` | Allwinner PHY/ID/VBUS force register |
| `01C20000` | `CCU_PLL1_CFG` | PLL1 (CPU) |
| `01C20054` | `CCU_CPU_AHB_APB0` | CPU clock source + AXI/AHB/APB0 dividers |
| `01C20060` | `CCU_AHB_GATING0` | bit 0 USB0, 6 DMA, 8 MMC0, 10 MMC2, 13 NAND, 20 SPI0 |
| `01C20068` | `CCU_APB0_GATING` | bit 5 PIO |
| `01C20080` | `CCU_NAND_SCLK` |  |
| `01C20088` | `CCU_SD0_CLK` |  |
| `01C20090` | `CCU_SD2_CLK` |  |
| `01C200A0` | `CCU_SPI0_CLK` |  |
| `01C200CC` | `CCU_USBPHY_CFG` |  |
| `01C20440` | `INTC_EN0` |  |
| `01C20444` | `INTC_EN1` |  |
| `01C20448` | `INTC_EN2` |  |
| `01C20848` | `PC_CFG0` | PC0-7 function |
| `01C2084C` | `PC_CFG1` | PC8-15 function |
| `01C20850` | `PC_CFG2` | PC16-19 function |
| `01C2085C` | `PC_DRV0` |  |
| `01C20860` | `PC_DRV1` |  |
| `01C20864` | `PC_PULL0` | reset 0x00005140 |
| `01C20868` | `PC_PULL1` |  |
| `01C208B4` | `PF_CFG0` | PF0-5 function (reset 0x00404044 = JTAG + UART0) |
| `01C208D0` | `PF_PULL0` |  |
| `01C20C94` | `WDOG_MODE` | watchdog mode (bit 0 enable) |

---

## 16. Method and confidence

- **Tools:** Ghidra 12.2 headless (ARM:LE:32:v7, ROM block read-only so literal pools resolve to register addresses),
  capstone 5 for linear disassembly, and Python for the stack-depth and table generators.
- **Register names** were cross-checked against the R8 User Manual (CCU: PLL1, CPU/AHB/APB0, gates; PIO reset values),
  U-Boot (`clock_sun4i.h`, `sunxi_image.h`, `sunxi_nand_spl.c`, `sunxi-spl-image-builder.c`) and Linux
  (`sunxi-mmc.c`, `sunxi_nand.c` bit layout, `phy-sun4i-usb.c` ISCR bits, `musb_regs.h`).
- **High confidence:** the boot flow and order, every validation rule, the NAND search order, configurations and page read sequence, pin usage,
  handoff state, the FEL command set and its lack of checks, and the clock values.
- **Medium confidence:** the finer meaning of some FEL USB internals (endpoint-table layout, the exact roles of `usb_stub_*`, ISCR bits 10–11),
  the exact semantics of `SPI0_CTL = 0x4831F`, and the DataFlash addressing of `spi_read_e8`. None of these affect the conclusions.
- **Not covered:** the A13/R8 has no other ROM (no secure ROM, no AR100), and the SRAM at `0xFFFF8000+` reads back as zeros.
