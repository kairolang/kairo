// Every sys::simd primitive against a scalar oracle, built for each x86-64
// level below v4 and run under QEMU's CPU model of that level: each level
// resolves the primitives to its own instructions.

import std::io
import sys::check_simd

fn main() -> i32 {
    const bad = check_simd::run()
    io::println(f"simd primitives: {bad} failures")
    return bad as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-x86_64-user, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.*.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/check_simd.k.in %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 -O2 %s -o %t.v1.exe
// RUN: qemu-x86_64 -cpu qemu64 %t.v1.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v2 -O2 %s -o %t.v2.exe
// RUN: qemu-x86_64 -cpu Nehalem %t.v2.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 -O2 %s -o %t.v3.exe
// RUN: qemu-x86_64 -cpu Haswell %t.v3.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 -O0 %s -o %t.o0.exe
// RUN: qemu-x86_64 -cpu qemu64 %t.o0.exe | %FileCheck %s
// CHECK: simd primitives: 0 failures
