// mem::STACK_SIZE is the driver's __KAIRO_STACK_SIZE__ when a file is built
// with one, and 8 MiB on a hosted OS when it is not.

import sys::mem

fn main() -> i32 {
    if mem::STACK_SIZE != 2097152 {
        return 1
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -D __KAIRO_STACK_SIZE__=2097152 %s -o %t.exe
// RUN: %t.exe
