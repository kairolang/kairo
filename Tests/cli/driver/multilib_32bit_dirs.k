// A 32-bit ABI linked against a system root that keeps 64-bit libraries in
// lib64/ takes the directory of its own class: libx32/ for x32, whose lib32/
// neighbour holds i386, and lib32/ for MIPS n32.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t/usr/lib %t/usr/lib32 %t/usr/lib64 %t/usr/libx32
// RUN: touch %t/usr/lib/crt1.o %t/usr/lib32/crt1.o %t/usr/lib64/crt1.o %t/usr/libx32/crt1.o
// RUN: { %kairo %s --target=x86_64-linux-gnux32 --sysroot=%t --sysroot-exact --print-dirs 2>&1 || true; } | %FileCheck %s --check-prefix=X32
// X32: crt dir: {{.*}}usr/libx32{{$}}
// RUN: { %kairo %s --target=mips64-linux-gnuabin32 --sysroot=%t --sysroot-exact --print-dirs 2>&1 || true; } | %FileCheck %s --check-prefix=N32
// N32: crt dir: {{.*}}usr/lib32{{$}}
// RUN: { %kairo %s --target=mips64-linux-gnuabi64 --sysroot=%t --sysroot-exact --print-dirs 2>&1 || true; } | %FileCheck %s --check-prefix=LP64
// LP64: crt dir: {{.*}}usr/lib64{{$}}
