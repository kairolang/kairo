// On i686 without SSE2 f16 is there, computed by library calls, and bf16 is
// not: no calling convention carries it. Under soft float, --kernel-mode on
// x86-64 and -fsoft-float, both are.

fn half(x: f16) -> f16 {
    return x * 1.5f16 + f16::MAX
}

fn brain(x: bf16) -> bf16 {
    return x + 2bf16
}

fn main() -> i32 {
    return 0
}

// X87-NOT: error
// X87: half_float_x87.k:9:13: error [P003E]: 'bf16' needs SSE2
// X87-NOT: 'f16' needs
// SOFT-NOT: error

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo %s --type-check-only --target=i686-unknown-none-elf --mcpu=i586 2>&1 | %FileCheck %s --check-prefix=X87
// RUN: not %kairo %s --type-check-only --target=i686-unknown-none-elf --kernel-mode 2>&1 | %FileCheck %s --check-prefix=X87
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-none-elf --kernel-mode 2>&1 | %FileCheck %s --check-prefix=SOFT --allow-empty
// RUN: %kairo %s --type-check-only --target=i686-unknown-none-elf -fsoft-float 2>&1 | %FileCheck %s --check-prefix=SOFT --allow-empty
