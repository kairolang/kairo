// A program that names no f16 or bf16 builds and runs where x86 has no SSE2:
// --kernel-mode, and an i686 CPU older than the pentium 4. The prelude and the
// bare-metal runtime have code for both types, which the backend has no
// registers for there.

import std::io

fn main() -> i32 {
    var n = 3
    io::println(f"n = {n}")
    return 0
}

// CHECK: n = 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// REQUIRES: sysroot-i686-linux-musl, run-i686-linux-musl
// RUN: rm -rf %t.d %t.k64 %t.k32 %t.p5
// RUN: %kairo %s --target=x86_64-linux-musl --kernel-mode -o %t.k64 --cache-dir %t.d
// RUN: %t.k64 | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --kernel-mode -o %t.k32 --cache-dir %t.d
// RUN: %t.k32 | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --mcpu=pentium -o %t.p5 --cache-dir %t.d
// RUN: %t.p5 | %FileCheck %s
