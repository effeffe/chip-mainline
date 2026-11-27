// SPDX-License-Identifier: GPL-2.0-or-later
// Ghidra post-analysis script: apply names/comments from labels.tsv
// (same directory as this script). Run before BromExport.java.
//@category CHIP

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;

import ghidra.app.cmd.disassemble.DisassembleCommand;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.listing.CodeUnit;
import ghidra.program.model.listing.Function;
import ghidra.program.model.symbol.SourceType;
import ghidra.program.model.symbol.Symbol;
import ghidra.program.model.symbol.SymbolTable;
import ghidra.program.model.symbol.SymbolType;

public class BromLabels extends GhidraScript {
    @Override
    public void run() throws Exception {
        File tsv = new File(getSourceFile().getParentFile().getAbsolutePath(), "labels.tsv");
        SymbolTable st = currentProgram.getSymbolTable();
        int fns = 0, created = 0, lbls = 0;

        // pass 1: make sure every fn entry is disassembled and is a function
        try (BufferedReader r = new BufferedReader(new FileReader(tsv))) {
            String line;
            while ((line = r.readLine()) != null) {
                if (line.isEmpty() || line.startsWith("#")) continue;
                String[] f = line.split("\t");
                if (!f[1].equals("fn")) continue;
                Address a = toAddr(f[0]);
                if (getFunctionAt(a) == null) {
                    if (getInstructionAt(a) == null) {
                        new DisassembleCommand(a, null, true).applyTo(currentProgram, monitor);
                    }
                    if (createFunction(a, f[2]) != null) created++;
                }
            }
        }

        // pass 2: names and comments
        try (BufferedReader r = new BufferedReader(new FileReader(tsv))) {
            String line;
            while ((line = r.readLine()) != null) {
                if (line.isEmpty() || line.startsWith("#")) continue;
                String[] f = line.split("\t");
                Address a = toAddr(f[0]);
                String kind = f[1], name = f[2];
                String cmt = f.length > 3 && !f[3].equals("-") ? f[3] : null;

                if (kind.equals("fn")) {
                    Function fn = getFunctionAt(a);
                    if (fn == null) { printerr("no function at " + a + " for " + name); continue; }
                    fn.setName(name, SourceType.USER_DEFINED);
                    if (cmt != null) fn.setComment(cmt);
                    fns++;
                } else {
                    // drop default/auto labels (e.g. the ARM vector names Ghidra puts at 0x0..0x1c)
                    for (Symbol s : st.getSymbols(a)) {
                        if (s.getSymbolType() == SymbolType.LABEL && !s.getName().equals(name)) {
                            s.delete();
                        }
                    }
                    createLabel(a, name, true, SourceType.USER_DEFINED);
                    if (cmt != null) {
                        currentProgram.getListing().setComment(a, CodeUnit.PLATE_COMMENT, cmt);
                    }
                    lbls++;
                }
            }
        }
        println(String.format("BromLabels: %d functions named (%d created), %d labels", fns, created, lbls));
    }
}
