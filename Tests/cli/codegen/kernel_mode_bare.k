// A bare-metal image links under --kernel-mode: compiler-rt's sources that
// need SSE2 (the f16 and bf16 conversions, and on x86-64 an integer's
// conversion to f32 or f64) are left out of its runtime.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.k64 %t.k32
// RUN: %kairo %s --target=x86_64-unknown-none-elf --kernel-mode -o %t.k64 --cache-dir %t.d
// RUN: %kairo %s --target=i686-unknown-none-elf --kernel-mode -o %t.k32 --cache-dir %t.d
// RUN: test -s %t.k64 && test -s %t.k32
