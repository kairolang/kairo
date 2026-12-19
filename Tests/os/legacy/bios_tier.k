// The BIOS calls by tier: 64-bit code cannot call the BIOS, so every call of
// os::legacy's int areas is a compile error there naming the tiers that can;
// int13::chain leaves for real-mode code for good, so 32-bit protected mode
// has the rest but not chain. 16-bit code has all of them (import_areas.k).

import os::legacy::int10
import os::legacy::int13

fn main() -> i32 {
    unsafe int10::teletype('x' as u8)
    unsafe int13::chain(0x7C00, 0x80)
}

// X64: error [SC396E]: 'teletype' is unavailable: the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)
// X64: error [SC396E]: 'chain' is unavailable: the BIOS is called in real mode

// I686-NOT: 'teletype'
// I686: error [SC396E]: 'chain' is unavailable: chain leaves for real-mode code for good, which only 16-bit code does: --target=i686-unknown-none-code16
// I686-NOT: error

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only --target=x86_64-unknown-none-elf --freestanding %s 2>&1 || true; } | %FileCheck --check-prefix=X64 %s
// RUN: { %kairo --type-check-only --target=i686-unknown-none-elf --freestanding %s 2>&1 || true; } | %FileCheck --check-prefix=I686 %s
// RUN: %kairo --type-check-only --target=i686-unknown-none-code16 --freestanding %s
