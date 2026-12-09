// sys::text's kernels give their scalar forms' results at each x86-64 level
// below v4, under QEMU's CPU model of that level: built for the level
// (direct calls into its copies), and built for the baseline, which
// dispatches to each level's copies by the model's CPUID.

import std::io
import sys::check_text

fn main() -> i32 {
    const bad = check_text::run()
    io::println(f"text kernels: {bad} failures")
    return bad as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-x86_64-user, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.*.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/check_text.k %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 --cpu-dispatch=static -O2 %s -o %t.v1.exe
// RUN: qemu-x86_64 -cpu qemu64 %t.v1.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v2 --cpu-dispatch=static -O2 %s -o %t.v2.exe
// RUN: qemu-x86_64 -cpu Nehalem %t.v2.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 --cpu-dispatch=static -O2 %s -o %t.v3.exe
// RUN: qemu-x86_64 -cpu Haswell %t.v3.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 -O2 %s -o %t.base.exe
// RUN: qemu-x86_64 -cpu qemu64 %t.base.exe | %FileCheck %s
// RUN: qemu-x86_64 -cpu Nehalem %t.base.exe | %FileCheck %s
// RUN: qemu-x86_64 -cpu Haswell %t.base.exe | %FileCheck %s
// CHECK: text kernels: 0 failures
