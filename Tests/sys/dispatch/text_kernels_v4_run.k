// sys::text's kernels at x86-64 v4, on a machine that has it: built for v4,
// and built for the baseline, which dispatches to the v4 copies here.

import std::io
import sys::check_text

fn main() -> i32 {
    const bad = check_text::run()
    io::println(f"text kernels: {bad} failures")
    return bad as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, host-x86-64-v4, run-x86_64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.*.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/check_text.k %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v4 -O2 %s -o %t.v4.exe
// RUN: %t.v4.exe | %FileCheck %s
// RUN: %kairo -A SC031 --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 -O2 %s -o %t.base.exe
// RUN: %t.base.exe | %FileCheck %s
// CHECK: text kernels: 0 failures
