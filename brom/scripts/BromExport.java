// SPDX-License-Identifier: GPL-2.0-or-later
// Ghidra post-analysis script: decompile every function and write C + a
// function index (address, size, callers, callees) to the given output prefix.
//@category CHIP

import java.io.PrintWriter;
import java.util.Set;

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileOptions;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

public class BromExport extends GhidraScript {
    @Override
    public void run() throws Exception {
        String[] args = getScriptArgs();
        String prefix = args.length > 0 ? args[0] : "brom";

        DecompInterface ifc = new DecompInterface();
        DecompileOptions opts = new DecompileOptions();
        opts.grabFromProgram(currentProgram);
        opts.setRespectReadOnly(true);
        ifc.setOptions(opts);
        ifc.openProgram(currentProgram);

        try (PrintWriter c = new PrintWriter(prefix + ".c");
             PrintWriter idx = new PrintWriter(prefix + ".functions.txt")) {
            FunctionIterator it = currentProgram.getFunctionManager().getFunctions(true);
            while (it.hasNext() && !monitor.isCancelled()) {
                Function f = it.next();
                Set<Function> callers = f.getCallingFunctions(monitor);
                Set<Function> callees = f.getCalledFunctions(monitor);
                StringBuilder sb = new StringBuilder();
                for (Function g : callees) sb.append(g.getEntryPoint()).append(' ');
                StringBuilder cb = new StringBuilder();
                for (Function g : callees) cb.append(g.getName()).append(' ');
                idx.printf("%s %5d %-26s callers=%d calls=[%s]%n",
                    f.getEntryPoint(), f.getBody().getNumAddresses(), f.getName(),
                    callers.size(), cb.toString().trim());

                DecompileResults r = ifc.decompileFunction(f, 120, monitor);
                c.printf("/* ===== %s @ %s ===== */%n", f.getName(), f.getEntryPoint());
                if (r != null && r.decompileCompleted()) {
                    c.println(r.getDecompiledFunction().getC());
                } else {
                    c.println("/* decompile failed: " + (r == null ? "null" : r.getErrorMessage()) + " */");
                }
            }
        }
        ifc.dispose();
    }
}
