// A program that counts with an `atomic i64` links with no operating system:
// nothing it calls is in a library.

pub var ticks: atomic i64 = 0

pub fn tick() -> i64 {
    ticks += 1
    return ticks
}

fn main() -> i32 {
    return if (tick() == 1) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding -O0 -o %t.d/i686.elf --cache-dir %t.d/c
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding -O2 -o %t.d/i686o.elf --cache-dir %t.d/c
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding -O0 -o %t.d/x64.elf --cache-dir %t.d/c
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding -O2 -o %t.d/x64o.elf --cache-dir %t.d/c
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding --emit=llvm-ir -o %t.d/i686.ll --cache-dir %t.d/c
// RUN: %FileCheck %s --check-prefix=IR < %t.d/i686.ll
// IR: atomicrmw add ptr {{.*}}, i64 {{.*}} seq_cst, align 8
