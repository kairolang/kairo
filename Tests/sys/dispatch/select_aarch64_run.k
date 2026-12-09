// On aarch64 the baseline is the one level a `cpu` line names (neon): the
// call is direct, and its copy is built at that level.

import std::io
import sys::disp

fn main() -> i32 {
    io::println(f"variant {disp::variant()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-aarch64-user, sysroot-aarch64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/disp.k %S/lib/disp_levels.k %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target aarch64-linux-musl %s -o %t.exe
// RUN: qemu-aarch64 %t.exe | %FileCheck %s
// CHECK: variant 10
