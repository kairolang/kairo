// A bare freestanding target has no file system, so std::fs does not exist
// there: the import fails the build with the reason, never a failure at run time.

import std::fs

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only --target riscv64-unknown-none-elf %s 2>&1 || true; } | %FileCheck %s
// CHECK: error [R010E]: "fs does not exist on freestanding: a bare machine has no file system"
