// Every sys::simd primitive against a scalar oracle at x86-64 v4, on a
// machine that has it.

import std::io
import sys::check_simd

fn main() -> i32 {
    const bad = check_simd::run()
    io::println(f"simd primitives: {bad} failures")
    return bad as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, host-x86-64-v4, run-x86_64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.*.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/check_simd.k.in %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v4 -O2 %s -o %t.v4.exe
// RUN: %t.v4.exe | %FileCheck %s
// CHECK: simd primitives: 0 failures
