// The staged tree ships the sys library as Scripts/sys_gen.py generates it, in
// lib/sys beside lib/std, so a program imports sys with no --sys-dir.

import sys::handle

fn main() -> i32 {
    try {
        handle::write(handle::stdout(), b"sys from the staged tree\n")
    } catch {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: sys from the staged tree
