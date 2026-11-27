// SPDX-License-Identifier: GPL-2.0-or-later
// Ghidra pre-analysis script for the Allwinner R8/A13 (sun5i) BROM dump.
// Adds SRAM + peripheral memory blocks with labels, then seeds entry points.
//@category CHIP

import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.mem.Memory;
import ghidra.program.model.mem.MemoryBlock;
import ghidra.program.model.symbol.SourceType;

public class BromPre extends GhidraScript {

    private void block(String name, long base, long size, boolean volatil) throws Exception {
        Memory mem = currentProgram.getMemory();
        MemoryBlock b = mem.createUninitializedBlock(name, toAddr(base), size, false);
        b.setRead(true);
        b.setWrite(true);
        b.setVolatile(volatil);
    }

    private void label(long addr, String name) throws Exception {
        createLabel(toAddr(addr), name, true, SourceType.USER_DEFINED);
    }

    @Override
    public void run() throws Exception {
        // The dump itself is mask ROM: read-only lets the decompiler inline
        // literal-pool constants (register addresses) instead of DAT_ refs.
        MemoryBlock rom = currentProgram.getMemory().getBlock(toAddr(0xFFFF0000L));
        rom.setName("BROM");
        rom.setWrite(false);
        rom.setExecute(true);
        println("BROM block: " + rom.getStart() + " write=" + rom.isWrite());
        // SRAM A1..A4 (48 KiB) where the BROM loads SPL and keeps its stack.
        block("SRAM_A", 0x00000000L, 0xC000, false);
        // sun5i peripheral window (registers, volatile)
        block("IO", 0x01C00000L, 0x40000, true);
        // DRAM is not initialised by the BROM, but FEL can address it
        block("DRAM_hint", 0x40000000L, 0x1000, false);

        label(0x01C00000L, "SRAMC");
        label(0x01C02000L, "DMA");
        label(0x01C03000L, "NFC");          // NAND flash controller
        label(0x01C05000L, "SPI0");
        label(0x01C0F000L, "MMC0");
        label(0x01C10000L, "MMC1");
        label(0x01C11000L, "MMC2");
        label(0x01C13000L, "USB_OTG");
        label(0x01C14000L, "USB_EHCI0");
        label(0x01C20000L, "CCU");
        label(0x01C20800L, "PIO");
        label(0x01C20C00L, "TIMER");
        label(0x01C23800L, "SID");
        label(0x01C28000L, "UART0");
        label(0x01C28400L, "UART1");
        label(0x01C2AC00L, "TWI0");

        // Entry points
        String[][] entries = {
            {"0xffff0000", "vectors"},
            {"0xffff0024", "vec_hang"},
            {"0xffff002c", "vec_irq"},
            {"0xffff003c", "fel_entry"},
            {"0xffff2000", "fel_main"},
            {"0xffff4000", "brm_header_jump"},
            {"0xffff4020", "boot_entry"},
        };
        for (String[] e : entries) {
            Address a = toAddr(e[0]);
            disassemble(a);
            if (!e[1].equals("vectors")) {
                createFunction(a, e[1]);
            } else {
                createLabel(a, e[1], true, SourceType.USER_DEFINED);
            }
        }
    }
}
