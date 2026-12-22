// std::console is how std::io writes on UEFI and BIOS. Its write is declared on
// every other target too, so a call there is refused with the reason, not with
// an unknown name.
import std::console

fn main() -> i32 {
    return console::write(1, "x".bytes()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --type-check-only --target riscv64-unknown-none-elf -A SC392 %s 2>&1 || true; } | %FileCheck %s
// CHECK: :7:{{[0-9]+}}: error [SC396E]: 'write' is unavailable: std::console exists on UEFI and BIOS, where std::io writes through it: use std::io
