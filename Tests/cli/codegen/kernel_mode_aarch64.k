// --kernel-mode on aarch64 keeps the default code model: the kernel code
// model is x86_64's only, and LLVM stops on it for aarch64. An object builds
// for bare metal and for Linux.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.bare.o %t.linux.o
// RUN: %kairo %s --target=aarch64-unknown-none-elf --kernel-mode -c -o %t.bare.o --cache-dir %t.d
// RUN: %kairo %s --target=aarch64-linux-gnu --kernel-mode -c -o %t.linux.o --cache-dir %t.d
// RUN: test -s %t.bare.o && test -s %t.linux.o
// RUN: { %kairo %s --print-clang-args --target=aarch64-unknown-none-elf --kernel-mode || true; } | %FileCheck %s
// CHECK-NOT: -mcmodel=kernel
// CHECK: -mrelocation-model static -disable-red-zone -no-implicit-float
// CHECK-NOT: -mcmodel=kernel
