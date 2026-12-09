// Every sys::simd primitive against a scalar oracle on aarch64 (NEON) under
// QEMU.

import std::io
import sys::check_simd

fn main() -> i32 {
    const bad = check_simd::run()
    io::println(f"simd primitives: {bad} failures")
    return bad as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-aarch64-user, sysroot-aarch64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.*.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/check_simd.k.in %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo -A SC031 --sys-dir %t.sys --target aarch64-linux-musl -O2 %s -o %t.a64.exe
// RUN: qemu-aarch64 %t.a64.exe | %FileCheck %s
// CHECK: simd primitives: 0 failures
